mod host;
mod plan;
mod verify;
use serde_json::{json, Value};
use std::{
    env, fs,
    io::{self, BufRead, Write},
    os::unix::{
        fs::{DirBuilderExt, FileTypeExt, PermissionsExt},
        net::UnixStream,
    },
    path::PathBuf,
};

fn error(code: &str) -> Value {
    json!({"error":code})
}

fn is_write(method: &str) -> bool {
    matches!(
        method,
        "ui.batch" | "agent.run" | "ui.click" | "ui.input" | "ui.scroll" | "ui.back"
    )
}

fn schema(method: &str) -> Option<Value> {
    let mut props = json!({"target":{"type":"string","minLength":1,"description":"Session ID from target.list"}});
    let mut required = json!(["target"]);
    let description = match method {
        "target.list" => {
            props = json!({});
            required = json!([]);
            "List paired app sessions"
        }
        "capabilities.list" => "List currently authorized methods and window count",
        "modules.list" => {
            "List authorized module IDs, versions, dependencies and fields without reading values"
        }
        "state.read" => "Read allowlisted app state",
        "state.verify" => {
            props["expect"] = verify::schema();
            props["timeoutMs"] = json!({"type":"integer","minimum":1,"maximum":10000});
            props["stableMs"] = json!({"type":"integer","minimum":0,"maximum":5000});
            required = json!(["target", "expect"]);
            "Wait for exact typed fields in one authorized state.read sample. Returns no observed values."
        }
        "state.snapshot" => "Capture allowlisted state and retain its ID in this session",
        "state.diff" | "modules.trace" => {
            for key in ["beforeId", "afterId"] {
                props[key] = json!({"type":"string","minLength":1});
            }
            required = json!(["target", "beforeId", "afterId"]);
            if method == "modules.trace" {
                "Compare two state snapshots in the same session. Read ordered module events, query-local flow IDs and evidence gaps. Correlation alone cannot establish causation."
            } else {
                "Compare top-level fields of two state snapshots in the same session"
            }
        }
        "runtime.inspect" => {
            "List authorized Swift and Objective-C objects with readable leaf paths and types"
        }
        "runtime.read" => {
            for key in ["objectId", "property"] {
                props[key] = json!({"type":"string","minLength":1});
            }
            required = json!(["target", "objectId", "property"]);
            props["property"]["description"] =
                json!("Exact path from runtime.inspect, e.g. items.0.quantity");
            "Read one authorized Swift or Objective-C leaf at its current value"
        }
        "ui.batch" | "agent.run" => {
            props["steps"] = plan::schema();
            required.as_array_mut()?.push(json!("steps"));
            if method == "agent.run" {
                props["goal"] = json!({"type":"string","minLength":1,"maxLength":128});
                required.as_array_mut()?.push(json!("goal"));
                "Reach a unique visible goal label via explicit guarded steps. Never retry uncertain outcomes."
            } else {
                "Run approved steps in order, observing a fresh tree and verifying a unique new label after each action."
            }
        }
        "ui.watch" => {
            props["enabled"] = json!({"type":"boolean"});
            required = json!(["target", "enabled"]);
            "Enable or disable page change notifications for one USB session"
        }
        "ui.next" => {
            props["after"] = json!({"type":"integer","minimum":0});
            props["timeoutMs"] = json!({"type":"integer","minimum":1,"maximum":10000});
            required = json!(["target", "after"]);
            "Wait for a pushed change sequence after the last observed sequence"
        }
        "ui.delta" => {
            props["baseId"] = json!({"type":"string","minLength":1});
            props["image"] = json!({"type":"boolean"});
            "Obtain ordered UI changes and optionally a redacted full or patch PNG. Omit baseId to reset."
        }
        "ui.tree" => "Get a fresh semantic snapshot",
        "ui.screenshot" => {
            props["snapshotId"] = json!({"type":"string","minLength":1});
            required = json!(["target", "snapshotId"]);
            "Get a redacted PNG for an authorized, current UI snapshot"
        }
        "ui.click" | "ui.input" | "ui.scroll" | "ui.back" => {
            for key in ["snapshotId", "nodeId"] {
                props[key] = json!({"type":"string","minLength":1});
            }
            required = json!(["target", "snapshotId", "nodeId"]);
            match method {
                "ui.input" => {
                    props["text"] = json!({"type":"string","minLength":1,"maxLength":128});
                    required.as_array_mut()?.push(json!("text"));
                    "Replace an authorized test field with non-sensitive, single-line text. Never replay."
                }
                "ui.scroll" => {
                    props["direction"] = json!({"type":"string","enum":["up","down"]});
                    required.as_array_mut()?.push(json!("direction"));
                    "Scroll a container by one page. Never replay."
                }
                "ui.back" => "Activate a designated back control. Never replay.",
                _ => "Dispatch a single authorized action. Never retry an unknown outcome.",
            }
        }
        "ui.wait" => {
            for key in ["role", "label", "nodeId"] {
                props[key] = json!({"type":"string","minLength":1});
            }
            for key in ["enabled", "selected"] {
                props[key] = json!({"type":"boolean"});
            }
            props["timeoutMs"] = json!({"type":"integer","minimum":1,"maximum":10000});
            "Wait for exactly one matching node. Specify at least one selector."
        }
        _ => return None,
    };
    Some(
        json!({"name":method,"description":description,"inputSchema":{"type":"object","properties":props,"required":required,"additionalProperties":false}}),
    )
}
fn valid(method: &str, args: &Value) -> bool {
    let (Some(tool), Some(obj)) = (schema(method), args.as_object()) else {
        return false;
    };
    let spec = &tool["inputSchema"];
    spec["required"]
        .as_array()
        .unwrap()
        .iter()
        .all(|k| obj.contains_key(k.as_str().unwrap()))
        && obj
            .iter()
            .all(|(k, v)| match spec["properties"][k]["type"].as_str() {
                Some("string") => v.as_str().is_some_and(|s| !s.is_empty()),
                Some("array") => plan::valid_steps(v),
                Some("object") if k == "expect" => verify::valid_expect(v),
                Some("integer") if k == "stableMs" => v.as_u64().is_some_and(|ms| ms <= 5000),
                Some("integer") if k == "after" => v.is_u64(),
                Some("integer") => v.as_u64().is_some_and(|n| (1..=10000).contains(&n)),
                Some("boolean") => v.is_boolean(),
                _ => false,
            })
        && (method != "state.verify"
            || args["stableMs"].as_u64().unwrap_or(0) < args["timeoutMs"].as_u64().unwrap_or(3000))
        && (method != "agent.run"
            || args["goal"]
                .as_str()
                .is_some_and(|s| s.chars().count() <= 128))
        && (method != "ui.input"
            || args["text"]
                .as_str()
                .is_some_and(|s| s.chars().count() <= 128 && !s.chars().any(char::is_control)))
        && (method != "ui.scroll" || matches!(args["direction"].as_str(), Some("up" | "down")))
        && (method != "ui.wait" || obj.keys().any(|k| k != "target" && k != "timeoutMs"))
}

fn path() -> PathBuf {
    env::var_os("NAP_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(env::var_os("HOME").unwrap()).join(".nap"))
        .join("host.sock")
}
fn call(method: &str, args: Value) -> Value {
    fn send(q: Value) -> io::Result<Value> {
        let mut s = UnixStream::connect(path())?;
        s.set_read_timeout(Some(std::time::Duration::from_secs(12)))?;
        writeln!(s, "{q}")?;
        Ok(serde_json::from_reader(s)?)
    }
    send(json!({"method":method,"args":args})).unwrap_or_else(|_| {
        error(if is_write(method) {
            "outcomeUnknown"
        } else {
            "hostUnavailable"
        })
    })
}

fn rpc(req: Value) -> Option<Value> {
    let id = req.get("id")?;
    let params = &req["params"];
    let mut response = json!({"jsonrpc":"2.0","id":id});
    let result = match req["method"].as_str() {
        Some("initialize") => {
            let versions = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"];
            let v = params["protocolVersion"]
                .as_str()
                .filter(|v| versions.contains(v))
                .unwrap_or("2025-06-18");
            json!({"protocolVersion":v,"capabilities":{"tools":{}},"serverInfo":{"name":"nap","version":env!("CARGO_PKG_VERSION")}})
        }
        Some("ping") => json!({}),
        Some("tools/list") => {
            json!({"tools":(["target.list","capabilities.list","modules.list","modules.trace","ui.tree","ui.click","ui.wait","ui.input","ui.scroll","ui.back","ui.screenshot","ui.watch","ui.next","ui.delta","ui.batch","agent.run","state.read","state.verify","state.snapshot","state.diff","runtime.inspect","runtime.read"].into_iter().filter_map(schema).collect::<Vec<_>>())})
        }
        Some("tools/call") => {
            let method = params["name"].as_str().unwrap_or("");
            let args = params.get("arguments").cloned().unwrap_or(json!({}));
            if !valid(method, &args) {
                response["error"] = json!({"code":-32602,"message":"Invalid tool or arguments"});
                return Some(response);
            }
            let mut data = call(method, args);
            if matches!(method, "ui.screenshot" | "ui.delta") && data.get("error").is_none() {
                if let Some(png) = data.as_object_mut().and_then(|o| o.remove("png")) {
                    response["result"] = json!({"isError":false,"content":[
                        {"type":"text","text":data.to_string()},
                        {"type":"image","mimeType":"image/png","data":png}
                    ]});
                    return Some(response);
                }
            }
            json!({"isError":data.get("error").is_some(),"content":[{"type":"text","text":data.to_string()}]})
        }
        _ => {
            response["error"] = json!({"code":-32601,"message":"Method not found"});
            return Some(response);
        }
    };
    response["result"] = result;
    Some(response)
}

fn main() -> io::Result<()> {
    let mut cli = env::args().skip(1);
    let method = cli.next().unwrap_or_default();
    match method.as_str() {
        "host" => {
            let socket = path();
            let dir = socket.parent().unwrap();
            if !dir.exists() {
                fs::DirBuilder::new().mode(0o700).create(dir)?;
            }
            let meta = dir.symlink_metadata()?;
            if !meta.is_dir() || meta.permissions().mode() & 0o077 != 0 {
                return Err(io::Error::other("NAP_HOME must be private (0700)"));
            }
            let lock = fs::File::create(dir.join("host.lock"))?;
            lock.try_lock()?;
            if let Ok(existing) = socket.symlink_metadata() {
                if !existing.file_type().is_socket() {
                    return Err(io::Error::other("Refusing to overwrite non-socket path"));
                }
                fs::remove_file(&socket)?;
            }
            tokio::runtime::Runtime::new()?.block_on(host::run(socket))?;
        }
        "mcp" => {
            for line in io::stdin().lock().lines() {
                match serde_json::from_str(&line?) {
                    Ok(req) => {
                        if let Some(response) = rpc(req) {
                            println!("{response}")
                        }
                    }
                    Err(_) => println!(
                        "{}",
                        json!({"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"Parse error"}})
                    ),
                }
            }
        }
        _ => {
            let args = serde_json::from_str(&cli.next().unwrap_or_else(|| "{}".into()))
                .unwrap_or(Value::Null);
            let reply = if args.is_object() && cli.next().is_none() {
                call(&method, args)
            } else {
                error("invalidArguments")
            };
            println!("{reply}");
            if reply.get("error").is_some() {
                std::process::exit(1)
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bounded_ui_arguments() {
        let mut args = json!({"target":"s","snapshotId":"p","nodeId":"v","text":"ok"});
        assert!(valid("ui.input", &args));
        for bad in ["a\nb".to_string(), "A".repeat(129)] {
            args["text"] = json!(bad);
            assert!(!valid("ui.input", &args));
        }
        assert!(!valid("ui.screenshot", &args));
        assert!(!valid(
            "ui.scroll",
            &json!({"target":"s","snapshotId":"p","nodeId":"v","direction":"left"})
        ));
    }

    #[test]
    fn observation_tools_validate_required_fields_and_reject_extra_arguments() {
        let listed = rpc(json!({"id":1,"method":"tools/list"})).unwrap();
        for (method, args) in [
            ("modules.list", json!({"target":"s"})),
            (
                "modules.trace",
                json!({"target":"s","beforeId":"a","afterId":"b"}),
            ),
            ("runtime.inspect", json!({"target":"s"})),
            (
                "runtime.read",
                json!({"target":"s","objectId":"counter","property":"count"}),
            ),
            ("state.snapshot", json!({"target":"s"})),
            (
                "state.diff",
                json!({"target":"s","beforeId":"a","afterId":"b"}),
            ),
        ] {
            assert!(listed["result"]["tools"]
                .as_array()
                .unwrap()
                .contains(&schema(method).unwrap()));
            assert!(valid(method, &args));
            for field in args.as_object().unwrap().keys() {
                let mut bad = args.clone();
                bad.as_object_mut().unwrap().remove(field);
                assert!(!valid(method, &bad));
                for value in [json!(1), json!(""), Value::Null] {
                    bad[field] = value;
                    assert!(!valid(method, &bad));
                }
            }
            let mut bad = args;
            bad["sessionId"] = json!("override");
            assert!(!valid(method, &bad));
        }
    }
}
