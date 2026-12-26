// Bounded execution on the host. Only ordinary, separately authorized tools
// are sent to the app. A successful dispatch is never automatically replayed.
use super::{
    error,
    host::{dispatch, Peer},
    json, valid, Value,
};
use std::collections::HashMap;

pub fn schema() -> Value {
    let label = json!({"type":"string","minLength":1,"maxLength":128});
    json!({"type":"array","minItems":1,"maxItems":8,"items":{
        "type":"object","additionalProperties":false,
        "required":["when","action","nodeId","expect"],
        "properties":{"when":label,"expect":label,"nodeId":label,
        "action":{"type":"string","enum":["ui.click","ui.input","ui.scroll","ui.back"]},
        "text":label,"direction":{"type":"string","enum":["up","down"]}}
    }})
}

pub fn valid_steps(steps: &Value) -> bool {
    let Some(list) = steps.as_array() else {
        return false;
    };
    (1..=8).contains(&list.len())
        && list.iter().all(|step| {
            let Some(obj) = step.as_object() else {
                return false;
            };
            let Some(action) = step["action"].as_str() else {
                return false;
            };
            if !matches!(action, "ui.click" | "ui.back" | "ui.input" | "ui.scroll")
                || !["nodeId", "when", "expect"].iter().all(|k| {
                    step[k]
                        .as_str()
                        .is_some_and(|s| (1..=128).contains(&s.chars().count()))
                })
                || step["when"] == step["expect"]
            {
                return false;
            }
            let mut args = obj.clone();
            for k in ["action", "when", "expect"] {
                args.remove(k);
            }
            if args.contains_key("target") || args.contains_key("snapshotId") {
                return false;
            }
            args.insert("target".into(), json!("session"));
            args.insert("snapshotId".into(), json!("fresh"));
            valid(action, &Value::Object(args))
        })
}

fn count(tree: &Value, label: &Value) -> usize {
    tree["nodes"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|n| n["label"] == *label)
        .count()
}

// Choose a shortest path from a uniquely visible precondition. Re-evaluate
// after each transition. Equal-cost alternatives require a caller decision.
fn choose(
    steps: &[Value],
    goal: &str,
    tree: &Value,
    used: &[usize],
) -> Result<Option<usize>, &'static str> {
    match count(tree, &json!(goal)) {
        1 => return Ok(None),
        0 => (),
        _ => return Err("ambiguousNode"),
    }
    let mut distance = HashMap::from([(goal, 0usize)]);
    for _ in 0..steps.len() {
        for (i, step) in steps.iter().enumerate() {
            if used.contains(&i) {
                continue;
            }
            if let Some(d) = distance.get(step["expect"].as_str().unwrap()).copied() {
                let cost = distance
                    .entry(step["when"].as_str().unwrap())
                    .or_insert(usize::MAX);
                *cost = (*cost).min(d + 1);
            }
        }
    }
    let mut candidates = Vec::new();
    for (i, step) in steps.iter().enumerate() {
        if used.contains(&i) {
            continue;
        }
        if let Some(d) = distance.get(step["expect"].as_str().unwrap()) {
            match count(tree, &step["when"]) {
                0 => (),
                1 => candidates.push((*d, i)),
                _ => return Err("ambiguousNode"),
            }
        }
    }
    candidates.sort_unstable();
    match candidates.as_slice() {
        [] => Err("noRoute"),
        [(d, _), (other, _), ..] if d == other => Err("ambiguousPlan"),
        [(_, i), ..] => Ok(Some(*i)),
    }
}

pub async fn run(peer: &Peer, method: &str, args: &Value, generation: u64) -> Value {
    let approval = dispatch(peer, method, &json!({}), Some(generation)).await;
    if approval["allowed"] != true {
        return error(approval["error"].as_str().unwrap_or("denied"));
    }
    let steps = args["steps"].as_array().unwrap();
    let mut used = Vec::<usize>::new();
    let mut refreshed = false;
    let mut tree = dispatch(peer, "ui.tree", &json!({}), Some(generation)).await;
    loop {
        if tree.get("error").is_some() {
            return error(tree["error"].as_str().unwrap_or("invalidSnapshot"));
        }
        let index = if let Some(goal) = args["goal"].as_str() {
            match choose(steps, goal, &tree, &used) {
                Ok(i) => i,
                Err(code) => return json!({"error":code,"completed":used}),
            }
        } else {
            (used.len() < steps.len()).then_some(used.len())
        };
        let Some(i) = index else {
            return json!({"verified":true,"completed":used,"refreshed":refreshed,
                          "snapshotId":tree["snapshotId"],"sessionId":tree["sessionId"]});
        };
        let step = &steps[i];
        if count(&tree, &step["when"]) != 1 || count(&tree, &step["expect"]) != 0 {
            return json!({"error":"preconditionFailed","step":i,"completed":used});
        }
        let action = step["action"].as_str().unwrap();
        if !tree["nodes"].as_array().is_some_and(|nodes| {
            nodes.iter().any(|n| {
                n["nodeId"] == step["nodeId"] && n["action"] == action && n["enabled"] == true
            })
        }) {
            return json!({"error":"notActionable","step":i,"completed":used});
        }
        let mut cmd =
            json!({"snapshotId":tree["snapshotId"], "nodeId":step["nodeId"], "plan":method});
        for key in ["text", "direction"] {
            if let Some(value) = step.get(key) {
                cmd[key] = value.clone();
            }
        }
        let receipt = dispatch(peer, action, &cmd, Some(generation)).await;
        if receipt["error"] == "staleSnapshot" && !refreshed {
            refreshed = true;
            tree = dispatch(peer, "ui.tree", &json!({}), Some(generation)).await;
            continue;
        }
        if receipt["receipt"] != "dispatched" {
            return json!({"error":receipt["error"].as_str().unwrap_or("outcomeUnknown"),"step":i,"completed":used});
        }
        tree = dispatch(
            peer,
            "ui.wait",
            &json!({"label":step["expect"],"timeoutMs":1800}),
            Some(generation),
        )
        .await;
        if tree["verified"] != true {
            return json!({"error":tree["error"].as_str().unwrap_or("notObserved"),
                "step":i,"completed":used,"dispatched":true});
        }
        used.push(i);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn paths_are_bounded_and_guarded() {
        let step = json!({"when":"A","action":"ui.click","nodeId":"one","expect":"B"});
        let end = json!({"when":"B","action":"ui.back","nodeId":"two","expect":"C"});
        assert!(valid_steps(&json!([step, end])));
        let tree = json!({"nodes":[{"label":"A"}]});
        assert_eq!(choose(&[end, step.clone()], "C", &tree, &[]), Ok(Some(1)));
        assert_eq!(
            choose(&[step.clone(), step.clone()], "B", &tree, &[]),
            Err("ambiguousPlan")
        );
        assert_eq!(
            choose(std::slice::from_ref(&step), "B", &tree, &[0]),
            Err("noRoute")
        );
        assert!(!valid_steps(&json!(vec![step; 9])));
        assert!(!valid_steps(
            &json!([{"when":"A","action":"ui.batch","nodeId":"one","expect":"B"}])
        ));
    }
}
