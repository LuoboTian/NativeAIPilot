use super::*;
use futures_util::{SinkExt, StreamExt};
use std::{
    collections::HashMap,
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};
use tokio::{
    io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader},
    net::{TcpListener, TcpStream, UnixListener},
    sync::{mpsc, oneshot, watch},
    time::timeout,
};
use tokio_tungstenite::{
    accept_async_with_config,
    tungstenite::{protocol::WebSocketConfig, Message},
    WebSocketStream,
};

type Socket = WebSocketStream<TcpStream>;
type Job = (Value, oneshot::Sender<Value>);
pub(crate) struct Peer {
    events: watch::Receiver<(bool, u64)>,
    info: Value,
    jobs: mpsc::Sender<Job>,
    revoke: Mutex<Option<oneshot::Sender<()>>>,
    writer: tokio::sync::Mutex<()>,
}
#[derive(Default)]
struct Registry {
    tickets: HashMap<String, (String, Instant)>,
    peers: HashMap<String, Arc<Peer>>,
}
type Host = Arc<Mutex<Registry>>;

fn id() -> String {
    uuid::Uuid::new_v4().to_string()
}

async fn read(ws: &mut Socket) -> Option<Value> {
    loop {
        match ws.next().await?.ok()? {
            Message::Text(text) => return serde_json::from_str(&text).ok(),
            Message::Ping(_) | Message::Pong(_) => continue,
            _ => return None,
        }
    }
}

async fn handshake(stream: TcpStream, host: &Host) -> Option<(Socket, Value)> {
    let config = WebSocketConfig::default()
        .max_message_size(Some(262144))
        .max_frame_size(Some(262144));
    let mut ws = accept_async_with_config(stream, Some(config)).await.ok()?;
    let hello = read(&mut ws).await?;
    if hello["version"] != 1 {
        return None;
    }
    let (alias, expires) = host
        .lock()
        .unwrap()
        .tickets
        .remove(hello["ticket"].as_str()?)?;
    if Instant::now() >= expires {
        return None;
    }
    let session = id();
    let info = json!({"sessionId":session,"alias":alias,"version":1,
                      "bundle": hello["bundle"].as_str()?, "instance":hello["instance"].as_str()?});
    ws.send(Message::text(
        json!({"version":1,"sessionId":session}).to_string(),
    ))
    .await
    .ok()?;
    Some((ws, info))
}

fn event(frame: &Value, sid: &str, events: &watch::Sender<(bool, u64)>) -> bool {
    if frame["sessionId"] != sid || frame["version"] != 1 || frame["event"] != "ui.changed" {
        return false;
    }
    let Some(seq) = frame["sequence"].as_u64() else {
        return false;
    };
    let (active, last) = *events.borrow();
    if !active || seq <= last {
        return false;
    }
    events.send_replace((true, seq));
    true
}

async fn serve(stream: TcpStream, host: Host) {
    let Ok(Some((mut ws, info))) = timeout(Duration::from_secs(5), handshake(stream, &host)).await
    else {
        return;
    };
    let sid = info["sessionId"].as_str().unwrap().to_owned();
    let (events, changes) = watch::channel((false, 0));
    let (jobs, mut rx) = mpsc::channel::<Job>(8);
    let (revoke, mut cancelled) = oneshot::channel();
    host.lock().unwrap().peers.insert(
        sid.clone(),
        Arc::new(Peer {
            events: changes,
            info,
            jobs,
            revoke: Mutex::new(Some(revoke)),
            writer: Default::default(),
        }),
    );
    let worker = async {
        loop {
            tokio::select! {
                msg = read(&mut ws) => {
                    if !msg.is_some_and(|v| event(&v, &sid, &events)) { break; }
                },
                job = rx.recv() => {
                    let Some((command, result)) = job else { break };
                    if result.is_closed() { continue }
                    let exchange = async {
                        ws.send(Message::text(command.to_string())).await.ok()?;
                        loop {
                            let reply = read(&mut ws).await?;
                            if reply.get("event").is_none() { break Some(reply) }
                            if !event(&reply,&sid,&events) { break None }
                        }
                    };
                    let Ok(Some(reply)) = timeout(Duration::from_secs(3),exchange).await else { break };
                    if reply["version"] != 1 || reply["sessionId"] != sid ||
                        reply["requestId"] != command["requestId"] { break }
                    if command["method"] == "ui.watch" {
                        events.send_replace((reply["watching"] == true,reply["sequence"].as_u64().unwrap_or(0)));
                    }
                    let _ = result.send(reply);
                }
            }
        }
    };
    tokio::select! { biased; _ = &mut cancelled => {}, _ = worker => {} }
    host.lock().unwrap().peers.remove(&sid);
}

fn matches_node(node: &Value, args: &Value) -> bool {
    ["role", "label", "nodeId", "selected", "enabled"]
        .iter()
        .all(|k| args.get(k).is_none_or(|v| node[*k] == *v))
}

async fn route(host: Host, port: u16, query: Value) -> Value {
    let method = query["method"].as_str().unwrap_or("");
    let args = &query["args"];
    let target = args["target"].as_str().unwrap_or("");
    let peer = {
        let mut db = host.lock().unwrap();
        match method {
            "pair" => {
                let Some(alias) = args["alias"].as_str().filter(|s| {
                    !s.is_empty() && s.len() <= 64 && uuid::Uuid::parse_str(s).is_err()
                }) else {
                    return error("invalidAlias");
                };
                let ticket = id();
                db.tickets.retain(|_, v| v.1 > Instant::now());
                db.tickets.insert(
                    ticket.clone(),
                    (alias.into(), Instant::now() + Duration::from_secs(60)),
                );
                return json!({"port":port,"ticket":ticket,"version":1});
            }
            "target.list" => {
                return json!({"targets":db.peers.values().map(|p| &p.info).collect::<Vec<_>>()})
            }
            "revoke" => {
                let Some(peer) = db.peers.remove(target) else {
                    return error("offline");
                };
                if let Some(signal) = peer.revoke.lock().unwrap().take() {
                    let _ = signal.send(());
                }
                return json!({"revoked":target});
            }
            _ => {}
        }
        if !valid(method, args) {
            return error("invalidArguments");
        }
        let matches = db
            .peers
            .values()
            .filter(|p| p.info["alias"] == target || p.info["sessionId"] == target)
            .collect::<Vec<_>>();
        if matches.len() > 1 {
            return json!({"error":"ambiguousTarget","candidates":matches.iter().map(|p| &p.info).collect::<Vec<_>>()});
        }
        let Some(peer) = matches.first() else {
            return error("offline");
        };
        if matches!(
            method,
            "ui.click"
                | "ui.watch"
                | "ui.next"
                | "ui.delta"
                | "agent.run"
                | "ui.batch"
                | "ui.back"
                | "ui.input"
                | "ui.scroll"
                | "ui.screenshot"
                | "state.snapshot"
                | "state.diff"
                | "runtime.inspect"
                | "runtime.read"
        ) && peer.info["sessionId"] != target
        {
            return error("sessionRequired");
        }
        Arc::clone(peer)
    };
    if method == "ui.next" {
        let mut rx = peer.events.clone();
        let after = args["after"].as_u64().unwrap();
        let ms = args["timeoutMs"].as_u64().unwrap_or(1500);
        return timeout(Duration::from_millis(ms), async {
            loop {
                let (active, seq) = *rx.borrow_and_update();
                if !active {
                    return error("notWatching");
                }
                if seq > after {
                    return json!({"event":"ui.changed","sequence":seq,"sessionId":target});
                }
                if rx.changed().await.is_err() {
                    return error("offline");
                }
            }
        })
        .await
        .unwrap_or_else(|_| error("notObserved"));
    }
    let write = is_write(method);
    let _guard = if write {
        let Ok(lock) = peer.writer.try_lock() else {
            return error("busy");
        };
        Some(lock)
    } else {
        None
    };
    if matches!(method, "ui.batch" | "agent.run") {
        return timeout(Duration::from_secs(9), plan::run(&peer, method, args))
            .await
            .unwrap_or_else(|_| error("outcomeUnknown"));
    }
    dispatch(&peer, method, args).await
}

pub(crate) async fn dispatch(peer: &Peer, method: &str, args: &Value) -> Value {
    let sid = &peer.info["sessionId"];
    let write = is_write(method);
    let wait = method == "ui.wait";
    let deadline = Instant::now()
        + Duration::from_millis(if wait {
            args["timeoutMs"].as_u64().unwrap_or(3000)
        } else {
            4000
        });
    loop {
        let mut cmd = json!({"method":method,"sessionId":sid,"version":1,"requestId":id()});
        // Wait selectors are evaluated here. Only forward validated method arguments.
        if !wait {
            for (key, value) in args.as_object().unwrap() {
                if key != "target" {
                    cmd[key] = value.clone();
                }
            }
        }
        let (tx, rx) = oneshot::channel();
        match peer.jobs.try_send((cmd.clone(), tx)) {
            Ok(()) => (),
            Err(mpsc::error::TrySendError::Closed(_)) => return error("offline"),
            Err(mpsc::error::TrySendError::Full(_)) => return error("busy"),
        }
        let Ok(Ok(mut reply)) =
            timeout(deadline.saturating_duration_since(Instant::now()), rx).await
        else {
            cmd.as_object_mut().unwrap().remove("text");
            cmd["error"] = json!(if write {
                "outcomeUnknown"
            } else if wait {
                "notObserved"
            } else {
                "offline"
            });
            return cmd;
        };
        if !wait || reply.get("error").is_some() {
            return reply;
        }
        let Some(nodes) = reply["nodes"].as_array() else {
            return error("invalidSnapshot");
        };
        match nodes.iter().filter(|n| matches_node(n, args)).count() {
            1 => {
                reply["verified"] = json!(true);
                return reply;
            }
            0 => (),
            _ => {
                reply["error"] = json!("ambiguousNode");
                return reply;
            }
        }
        if Instant::now() + Duration::from_millis(100) >= deadline {
            reply["error"] = json!("notObserved");
            return reply;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
}

pub async fn run(path: std::path::PathBuf) -> std::io::Result<()> {
    let ipc = UnixListener::bind(path)?;
    let tcp = TcpListener::bind("127.0.0.1:0").await?;
    let port = tcp.local_addr()?.port();
    let host = Host::default();
    loop {
        tokio::select! {
            incoming=tcp.accept()=>{tokio::spawn(serve(incoming?.0,host.clone()));}
            incoming=ipc.accept()=>{
                let mut stream=incoming?.0;
                let host=host.clone();
                tokio::spawn(async move {
                    let mut line=String::new();
                    let mut reader=BufReader::new((&mut stream).take(32768));
                    if let Ok(Ok(_))=timeout(Duration::from_secs(3),reader.read_line(&mut line)).await {
                        let value=match serde_json::from_str(&line) {
                            Ok(q)=>route(host,port,q).await,
                            Err(_)=>error("invalidRequest")
                        };
                        let _=stream.write_all(format!("{value}\n").as_bytes()).await;
                    }
                });
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio_tungstenite::connect_async;

    #[tokio::test]
    async fn pairing_contention_and_lost_reply() {
        let db = Host::default();
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let registry = db.clone();
        let server = tokio::spawn(async move {
            while let Ok((s, _)) = listener.accept().await {
                tokio::spawn(serve(s, registry.clone()));
            }
        });
        let pair = route(
            db.clone(),
            port,
            json!({"method":"pair","args":{"alias":"A"}}),
        )
        .await;
        let connect = |version: u8| {
            let hello = json!({"ticket":pair["ticket"],"version":version,"bundle":"demo","instance":"demo"});
            async move {
                let (mut ws, _) = connect_async(format!("ws://127.0.0.1:{port}/"))
                    .await
                    .unwrap();
                ws.send(Message::text(hello.to_string())).await.unwrap();
                ws
            }
        };
        let mut wrong = connect(2).await;
        assert!(wrong.next().await.is_none_or(|r| r.is_err()));
        let mut app = connect(1).await;
        let sid = match app.next().await.unwrap().unwrap() {
            Message::Text(s) => serde_json::from_str::<Value>(&s).unwrap()["sessionId"].clone(),
            _ => panic!("missing session"),
        };
        let mut replay = connect(1).await;
        assert!(replay.next().await.is_none_or(|r| r.is_err()));
        let click =
            json!({"method":"ui.click","args":{"target":sid,"snapshotId":"old","nodeId":"edit"}});
        let first = tokio::spawn(route(db.clone(), port, click.clone()));
        let cmd = timeout(Duration::from_secs(1), app.next())
            .await
            .unwrap()
            .unwrap()
            .unwrap();
        assert_eq!(route(db.clone(), port, click).await["error"], "busy");
        assert!(timeout(Duration::from_millis(100), app.next())
            .await
            .is_err());
        drop(app);
        let reply = first.await.unwrap();
        assert_eq!(reply["error"], "outcomeUnknown");
        assert_eq!(
            reply["requestId"],
            serde_json::from_str::<Value>(cmd.to_text().unwrap()).unwrap()["requestId"]
        );
        assert!(db.lock().unwrap().peers.is_empty());
        server.abort();
    }
    #[tokio::test]
    async fn plan_refreshes_stale_once_and_never_replays_unknown() {
        for unknown in [false, true] {
            let (jobs, mut rx) = mpsc::channel::<Job>(1);
            let peer = Peer {
                events: watch::channel((false, 0)).1,
                info: json!({"sessionId":"test"}),
                jobs,
                revoke: Mutex::new(None),
                writer: Default::default(),
            };
            let worker = tokio::spawn(async move {
                let mut clicks = 0;
                let mut reads = 0;
                while let Some((cmd, tx)) = rx.recv().await {
                    let value = match cmd["method"].as_str().unwrap() {
                        "agent.run" => json!({"allowed": true}),
                        "ui.tree" => {
                            reads += 1;
                            json!({"snapshotId":reads.to_string(),"nodes":[
                                {"label":"A"},{"nodeId":"x","enabled":true,"action":"ui.click"}
                            ]})
                        }
                        "ui.click" => {
                            clicks += 1;
                            assert_eq!(cmd["snapshotId"], reads.to_string());
                            if unknown {
                                drop(tx);
                                continue;
                            }
                            if clicks == 1 {
                                error("staleSnapshot")
                            } else {
                                json!({"receipt":"dispatched"})
                            }
                        }
                        "ui.wait" => json!({"nodes":[{"label":"B"}]}),
                        _ => panic!("Unexpected command"),
                    };
                    tx.send(value).unwrap();
                }
                (reads, clicks)
            });
            let args = json!({"goal":"B","steps":[{"when":"A","expect":"B","action":"ui.click","nodeId":"x"}]});
            let result = plan::run(&peer, "agent.run", &args).await;
            drop(peer);
            let calls = worker.await.unwrap();
            if unknown {
                assert_eq!(result["error"], "outcomeUnknown");
                assert_eq!(calls, (1, 1));
            } else {
                assert_eq!(result["refreshed"], true);
                assert_eq!(result["verified"], true);
                assert_eq!(calls, (2, 2));
            }
        }
    }
}
