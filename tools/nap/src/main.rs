mod host;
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
        "state.read" => "Read allowlisted app state",
        "ui.tree" => "Get a fresh semantic snapshot",
        "ui.click" => {
            for key in ["snapshotId", "nodeId"] {
                props[key] = json!({"type":"string","minLength":1});
            }
            required = json!(["target", "snapshotId", "nodeId"]);
            "Dispatch a single authorized action. Never retry an unknown outcome."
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
                Some("integer") => v.as_u64().is_some_and(|n| (1..=10000).contains(&n)),
                Some("boolean") => v.is_boolean(),
                _ => false,
            })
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
        error(if method == "ui.click" {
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
            json!({"tools":(["target.list","capabilities.list","ui.tree","ui.click","ui.wait","state.read"].into_iter().filter_map(schema).collect::<Vec<_>>())})
        }
        Some("tools/call") => {
            let method = params["name"].as_str().unwrap_or("");
            let args = params.get("arguments").cloned().unwrap_or(json!({}));
            if !valid(method, &args) {
                response["error"] = json!({"code":-32602,"message":"Invalid tool or arguments"});
                return Some(response);
            }
            let data = call(method, args);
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
