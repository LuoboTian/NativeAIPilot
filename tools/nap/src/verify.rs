// Keep the device protocol at state.read. Expected values stay on the Mac.
use super::{
    error,
    host::{dispatch, Peer},
    json, Value,
};
use tokio::time::{sleep, timeout_at, Duration, Instant};

pub fn schema() -> Value {
    json!({"type":"object","minProperties":1,"maxProperties":32,
        "propertyNames":{"pattern":"^[a-zA-Z0-9_-]+([.][a-zA-Z0-9_-]+)*$","maxLength":128},
        "additionalProperties":{"anyOf":[{"type":"boolean"},{"type":"null"},
            {"type":"integer","minimum":0,"maximum":2147483647},
            {"type":"string","pattern":"^[A-Za-z][A-Za-z0-9_-]{0,63}$"}]}})
}

pub fn valid_expect(expect: &Value) -> bool {
    let Some(fields) = expect.as_object() else {
        return false;
    };
    let name = |s: &str| {
        !s.is_empty()
            && s.bytes()
                .all(|c| c.is_ascii_alphanumeric() || c == b'_' || c == b'-')
    };
    (1..=32).contains(&fields.len())
        && fields.iter().all(|(k, v)| {
            k.len() <= 128
                && k.split('.').all(name)
                && (v.is_boolean()
                    || v.is_null()
                    || v.as_u64().is_some_and(|n| n <= i32::MAX as u64)
                    || v.as_str().is_some_and(|s| {
                        s.len() <= 64 && name(s) && s.as_bytes()[0].is_ascii_alphabetic()
                    }))
        })
}

fn failures(expect: &Value, state: &Value) -> Vec<Value> {
    expect
        .as_object()
        .unwrap()
        .iter()
        .filter_map(|(name, want)| {
            let reason = match state.get(name) {
                None => "missing",
                Some(got) if got == want => return None,
                Some(got)
                    if (got.is_boolean() && want.is_boolean())
                        || (got.is_string() && want.is_string())
                        || (got.is_u64() && want.is_u64()) =>
                {
                    "mismatch"
                }
                _ => "wrongType",
            };
            Some(json!({"field":name,"reason":reason}))
        })
        .collect()
}

pub async fn run(peer: &Peer, args: &Value) -> Value {
    let start = Instant::now();
    let deadline = start + Duration::from_millis(args["timeoutMs"].as_u64().unwrap_or(3000));
    let stable = Duration::from_millis(args["stableMs"].as_u64().unwrap_or(0));
    let mut first_match = None;
    let mut samples = 0;
    loop {
        let Ok(reply) = timeout_at(deadline, dispatch(peer, "state.read", &json!({}), None)).await
        else {
            return error("readTimeout");
        };
        if let Some(code) = reply.get("error") {
            // Forward protocol status only, never arbitrary app detail.
            return error(match code.as_str() {
                Some(
                    c @ ("denied" | "offline" | "busy" | "inactive" | "ambiguousWindow"
                    | "invalidState" | "unsupported"),
                ) => c,
                _ => "readFailed",
            });
        }
        let Some(state) = reply.get("state").filter(|s| s.is_object()) else {
            return error("invalidState");
        };
        samples += 1;
        let failed = failures(&args["expect"], state);
        let now = Instant::now();
        if failed.is_empty() {
            if now.duration_since(*first_match.get_or_insert(now)) >= stable {
                return json!({"verified":true,"samples":samples,"elapsedMs":start.elapsed().as_millis()});
            }
        } else {
            first_match = None;
        }
        let mut delay = Duration::from_millis(50);
        if let Some(first) = first_match {
            delay = delay.min((first + stable).saturating_duration_since(now));
        }
        if now + delay >= deadline {
            let code = if failed.is_empty() {
                "notStable"
            } else {
                "stateMismatch"
            };
            return json!({"error":code,"verified":false,"samples":samples,"failed":failed,
                          "elapsedMs":start.elapsed().as_millis()});
        }
        sleep(delay).await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn exact_flat_types_and_redaction() {
        let expected = json!({"a.b":0,"b":true,"c":null,"d":"ready","e":1,"f":null});
        let diff = failures(
            &expected,
            &json!({"a.b":0,"b":1,"d":"private_text","e":1.0,"f":null}),
        );
        assert_eq!(
            diff,
            json!([{"field":"b","reason":"wrongType"},{"field":"c","reason":"missing"},
                              {"field":"d","reason":"mismatch"},{"field":"e","reason":"wrongType"}])
            .as_array()
            .unwrap()
            .clone()
        );
    }
    #[test]
    fn rejects_unsafe_shapes() {
        for bad in [
            json!({}),
            json!({"a.b.":0}),
            json!({"a":-1}),
            json!({"a":[true]}),
            json!({"a":"two words"}),
        ] {
            assert!(!valid_expect(&bad));
        }
        assert!(valid_expect(
            &json!({"count":1,"ready":true,"sample.phase":"pending"})
        ));
        assert!(!crate::valid(
            "state.verify",
            &json!({"expect":{"ok":true},"target":"a","stableMs":200,"timeoutMs":100})
        ));
    }
}
