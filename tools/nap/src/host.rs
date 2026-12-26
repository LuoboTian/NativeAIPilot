use super::*;
use futures_util::{SinkExt, StreamExt};
use std::{
    collections::{HashMap, VecDeque},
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
// An execution keeps the same generation even across a quick pause + resume.
type Job = (Value, oneshot::Sender<Value>, u64);

#[derive(Default)]
struct Gate {
    paused: bool,
    generation: u64,
    fresh: VecDeque<String>,
}
impl Gate {
    fn set_paused(&mut self, paused: bool) {
        if paused != self.paused {
            self.paused = paused;
            self.generation += 1;
            self.fresh.clear();
        }
    }

    fn check(&self, generation: u64, method: &str, args: &Value) -> Result<(), &'static str> {
        if self.paused {
            return Err("paused");
        }
        if generation != self.generation {
            return Err("interrupted");
        }
        if self.generation != 0
            && is_write(method)
            && !matches!(method, "agent.run" | "ui.batch")
            && !self.fresh.iter().any(|id| args["snapshotId"] == *id)
        {
            return Err("refreshRequired");
        }
        Ok(())
    }

    fn remember(&mut self, generation: u64, method: &str, reply: &Value) {
        if self.paused
            || self.generation == 0
            || generation != self.generation
            || !matches!(method, "ui.tree" | "ui.delta" | "ui.wait")
            || reply.get("error").is_some()
        {
            return;
        }
        if let Some(id) = reply["snapshotId"].as_str() {
            if self.fresh.len() == 16 {
                self.fresh.pop_front();
            }
            self.fresh.push_back(id.to_owned());
        }
    }
}

pub(crate) struct Peer {
    events: watch::Receiver<(bool, u64)>,
    info: Value,
    jobs: mpsc::Sender<Job>,
    gate: Arc<Mutex<Gate>>,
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
    let gate = Arc::new(Mutex::new(Gate::default()));
    host.lock().unwrap().peers.insert(
        sid.clone(),
        Arc::new(Peer {
            events: changes,
            info,
            jobs,
            gate: gate.clone(),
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
                    let Some((command, result, generation)) = job else { break };
                    if result.is_closed() { continue }
                    // Recheck queued actions at the last dispatch boundary. Already sent
                    // commands keep their original receipt and are never replayed.
                    let method=command["method"].as_str().unwrap();
                    if is_write(method) {
                        if let Err(code)=gate.lock().unwrap().check(generation,method,&command) {
                            let _=result.send(error(code));
                            continue
                        }
                    }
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
                    gate.lock().unwrap().remember(generation,method,&reply);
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
    let write = is_write(method);
    let (peer, generation) = {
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
            "pause" | "resume" => {
                if args.as_object().is_none_or(|a| a.len() != 1) || target.is_empty() {
                    return error("invalidArguments");
                }
                let Some(peer) = db.peers.get(target) else {
                    return error("offline");
                };
                let paused = method == "pause";
                peer.gate.lock().unwrap().set_paused(paused);
                return json!({"paused":paused});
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
                | "modules.list"
                | "modules.trace"
                | "state.verify"
                | "state.snapshot"
                | "state.diff"
                | "runtime.inspect"
                | "runtime.read"
        ) && peer.info["sessionId"] != target
        {
            return error("sessionRequired");
        }
        // Pair lookup and generation capture are serialized with pause/resume.
        let generation = write.then(|| peer.gate.lock().unwrap().generation);
        (Arc::clone(peer), generation)
    };
    if method == "state.verify" {
        return verify::run(&peer, args).await;
    }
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
    let _guard = if write {
        let Ok(lock) = peer.writer.try_lock() else {
            return error("busy");
        };
        Some(lock)
    } else {
        None
    };
    if matches!(method, "ui.batch" | "agent.run") {
        return timeout(
            Duration::from_secs(9),
            plan::run(&peer, method, args, generation.unwrap()),
        )
        .await
        .unwrap_or_else(|_| error("outcomeUnknown"));
    }
    dispatch(&peer, method, args, generation).await
}

pub(crate) async fn dispatch(
    peer: &Peer,
    method: &str,
    args: &Value,
    execution: Option<u64>,
) -> Value {
    let sid = &peer.info["sessionId"];
    let generation = execution.unwrap_or_else(|| peer.gate.lock().unwrap().generation);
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
        if execution.is_some() {
            if let Err(code) = peer.gate.lock().unwrap().check(generation, method, args) {
                return error(code);
            }
        }
        match peer.jobs.try_send((cmd.clone(), tx, generation)) {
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

    fn paused_session() -> (Host, String, mpsc::Receiver<Job>) {
        let db = Host::default();
        let sid = id();
        let (jobs, rx) = mpsc::channel::<Job>(1);
        let peer = Arc::new(Peer {
            events: watch::channel((false, 0)).1,
            info: json!({"sessionId":sid,"alias":"demo"}),
            jobs,
            gate: Default::default(),
            revoke: Mutex::new(None),
            writer: Default::default(),
        });
        peer.gate.lock().unwrap().set_paused(true);
        db.lock().unwrap().peers.insert(sid.clone(), peer);
        (db, sid, rx)
    }

    #[tokio::test]
    async fn module_inventory_is_read_only_and_requires_an_exact_session() {
        let (db, sid, mut rx) = paused_session();
        let list = |args: Value| route(db.clone(), 0, json!({"method":"modules.list","args":args}));
        assert_eq!(
            list(json!({"target":"demo"})).await,
            error("sessionRequired")
        );
        assert_eq!(
            list(json!({"target":sid,"module":"a"})).await,
            error("invalidArguments")
        );
        assert!(rx.try_recv().is_err());
        let inventory =
            json!({"modules":[{"id":"a","version":"1.0.0","dependencies":[],"fields":["count"]}]});
        let (reply, _) = tokio::join!(list(json!({"target":sid})), async {
            let (cmd, tx, _) = timeout(Duration::from_secs(1), rx.recv())
                .await
                .unwrap()
                .unwrap();
            assert_eq!(cmd["method"], "modules.list");
            assert_eq!(cmd["sessionId"], sid);
            assert_eq!(cmd.as_object().unwrap().len(), 4);
            tx.send(inventory.clone()).unwrap();
        });
        assert_eq!(reply, inventory);
    }

    #[tokio::test]
    async fn module_trace_is_read_only_session_bound_and_forwards_device_evidence() {
        let (db, sid, mut rx) = paused_session();
        let trace =
            |args: Value| route(db.clone(), 0, json!({"method":"modules.trace","args":args}));
        let args = json!({"target":sid,"beforeId":"a","afterId":"b"});
        let mut alias = args.clone();
        alias["target"] = json!("demo");
        assert_eq!(trace(alias).await, error("sessionRequired"));
        let mut extra = args.clone();
        extra["flow"] = json!(1);
        assert_eq!(trace(extra).await, error("invalidArguments"));
        assert!(rx.try_recv().is_err());
        for evidence in [
            json!({"changed":["cache.hits"],"events":[{"flow":2},{"flow":1}]}),
            error("staleSnapshot"),
            error("denied"),
            error("unsupported"),
        ] {
            let (reply, _) = tokio::join!(trace(args.clone()), async {
                let (cmd, tx, _) = timeout(Duration::from_secs(1), rx.recv())
                    .await
                    .unwrap()
                    .unwrap();
                assert_eq!(cmd["method"], "modules.trace");
                assert_eq!(cmd["sessionId"], sid);
                assert_eq!(cmd["beforeId"], "a");
                assert_eq!(cmd["afterId"], "b");
                assert_eq!(cmd.as_object().unwrap().len(), 6);
                tx.send(evidence.clone()).unwrap();
            });
            assert_eq!(reply, evidence);
        }
    }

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
    #[test]
    fn pause_invalidates_queued_writes_and_late_snapshots() {
        let mut gate = Gate::default();
        let args = json!({"snapshotId":"s"});
        gate.set_paused(true);
        assert_eq!(gate.check(0, "ui.click", &args), Err("paused"));
        gate.set_paused(false);
        gate.remember(0, "ui.tree", &args);
        gate.remember(1, "ui.wait", &args);
        gate.remember(2, "state.snapshot", &args);
        assert_eq!(gate.check(0, "ui.batch", &args), Err("interrupted"));
        for method in ["ui.click", "ui.input", "ui.scroll", "ui.back"] {
            assert_eq!(gate.check(2, method, &args), Err("refreshRequired"));
        }
        gate.remember(2, "ui.delta", &args);
        assert!(gate.check(2, "ui.back", &args).is_ok());
        assert_eq!(gate.check(0, "ui.back", &args), Err("interrupted"));
    }

    #[tokio::test]
    async fn state_verification_resets_and_does_not_forward_inputs_or_details() {
        let (jobs, mut rx) = mpsc::channel::<Job>(1);
        let peer = Peer {
            events: watch::channel((false, 0)).1,
            info: json!({"sessionId":"test"}),
            jobs,
            gate: Default::default(),
            revoke: Mutex::new(None),
            writer: Default::default(),
        };
        let worker = tokio::spawn(async move {
            let mut n = 0;
            while let Some((cmd, tx, _)) = rx.recv().await {
                assert_eq!(cmd["method"], "state.read");
                assert_eq!(cmd.as_object().unwrap().len(), 4);
                n += 1;
                tx.send(json!({"state":{"ready":n!=2,"raw":"private"}}))
                    .unwrap();
            }
        });
        let reply = verify::run(&peer, &json!({"expect":{"ready":true},"stableMs":80})).await;
        assert_eq!(reply["verified"], true);
        assert!(reply["samples"].as_u64().unwrap() >= 4);
        assert!(!reply.to_string().contains("private"));
        drop(peer);
        worker.await.unwrap();
    }

    #[tokio::test]
    async fn state_verification_sanitizes_errors() {
        let (jobs, mut rx) = mpsc::channel::<Job>(1);
        let peer = Peer {
            events: watch::channel((false, 0)).1,
            info: json!({"sessionId":"test"}),
            jobs,
            gate: Default::default(),
            revoke: Mutex::new(None),
            writer: Default::default(),
        };
        for (code, want) in [
            ("denied", "denied"),
            ("offline", "offline"),
            ("private", "readFailed"),
        ] {
            let args = json!({"expect":{"ok":true}});
            let (reply, _) = tokio::join!(verify::run(&peer, &args), async {
                let (_, tx, _) = rx.recv().await.unwrap();
                tx.send(json!({"error":code,"detail":"private"})).unwrap();
            });
            assert_eq!(reply, error(want));
        }
    }

    #[tokio::test]
    async fn plan_refreshes_stale_once_and_never_replays_unknown() {
        for unknown in [false, true] {
            let (jobs, mut rx) = mpsc::channel::<Job>(1);
            let peer = Peer {
                events: watch::channel((false, 0)).1,
                info: json!({"sessionId":"test"}),
                jobs,
                gate: Default::default(),
                revoke: Mutex::new(None),
                writer: Default::default(),
            };
            let worker = tokio::spawn(async move {
                let mut clicks = 0;
                let mut reads = 0;
                while let Some((cmd, tx, _)) = rx.recv().await {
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
            let result = plan::run(&peer, "agent.run", &args, 0).await;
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
