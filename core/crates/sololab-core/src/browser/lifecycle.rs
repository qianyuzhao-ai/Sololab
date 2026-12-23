//! Exercise the session owner and real ACP process groups using a disposable adapter.
use super::*;
use crate::{NativeSession, Output, ToolStatus, TurnView};
use std::{
    fs, thread,
    time::{Duration, Instant},
};

fn finished(engine: &Engine, id: &str) -> TurnView {
    for _ in 0..500 {
        if let Some(view) = engine.take_update(id.into())
            && !view.running
        {
            return view;
        }
        thread::sleep(Duration::from_millis(10));
    }
    panic!("turn did not finish")
}

fn mock_installation() -> (PathBuf, Engine) {
    let dir = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
    fs::create_dir_all(dir.join(VERSION)).unwrap();
    let dir = dir.canonicalize().unwrap();
    let mock = dir.join("mock-acp");
    fs::write(&mock, r#"#!/usr/bin/env python3
import json, sys, os, time
os.chdir(os.path.dirname(os.path.realpath(__file__)))
for line in sys.stdin:
    req=json.loads(line)
    method=req['method']
    result={}
    if method=='initialize':
        version='unknown' if os.path.exists('unknown') else '2.16.1'
        result={'protocolVersion':1,'agentCapabilities':{'loadSession':not os.path.exists('no-load')},
                'agentInfo':{'name':'@agentclientprotocol/codex-acp','version':version}}
    elif method in ('session/new','session/load'):
        with open('requests','a') as out: out.write(line)
        if req['params'].get('mcpServers'):
            with open('groups','a') as out: out.write(str(os.getpgrp())+'\n')
        result={'sessionId':'original'}
    elif method=='session/prompt':
        if os.path.exists('orphan'):
            import signal
            if not os.fork():
                signal.signal(signal.SIGTERM,signal.SIG_IGN)
                open('ready','w').close()
                for _ in range(1000):
                    if not os.path.exists('orphan'): break
                    time.sleep(.01)
                os._exit(0)
            while not os.path.exists('ready'): time.sleep(.01)
        if os.path.exists('pause') or os.path.exists('disconnect'):
            req_id=req['id']
            update={'sessionUpdate':'tool_call','toolCallId':'chrome-test',
                    'title':'sololab-browser: new_page','status':'in_progress'}
            print(json.dumps({'jsonrpc':'2.0','method':'session/update',
                 'params':{'sessionId':'original','update':update}}),flush=True)
            if os.path.exists('disconnect'): os._exit(1)
            open('waiting','w').close()
            for _ in range(1000):
                if not os.path.exists('survive-host'): break
                time.sleep(.01)
            continue
        result={'stopReason':'end_turn'}
    elif method=='session/cancel':
        if os.path.exists('stuck'):
            import signal
            signal.signal(signal.SIGTERM,signal.SIG_IGN)
            open('cancel-received','w').close()
            time.sleep(15)
        time.sleep(.2)
        print(json.dumps({'jsonrpc':'2.0','id':req_id,'result':{'stopReason':'cancelled'}}),flush=True)
        continue
    req_id=req['id']
    print(json.dumps({'jsonrpc':'2.0','id':req_id,'result':result}),flush=True)
"#).unwrap();
    fs::set_permissions(&mock, fs::Permissions::from_mode(0o700)).unwrap();
    let engine = Engine::new(Some(mock.to_str().unwrap().into()), Provider::Codex);
    let id = "chat";
    assert!(engine.grant_browser(id.into(), &dir).is_err());
    fs::hard_link(&mock, dir.join(VERSION).join("chrome-devtools-mcp")).unwrap();
    assert!(engine.grant_browser(id.into(), &dir).is_err());
    let bin = dir.join(VERSION).join("node_modules/.bin");
    fs::create_dir_all(&bin).unwrap();
    fs::hard_link(&mock, bin.join("chrome-devtools-mcp")).unwrap();
    let source = dir.join(VERSION).join(MCP_SOURCE);
    fs::create_dir_all(&source).unwrap();
    let helper = source.join("sololab-page-id.mjs");
    fs::write(&helper, "").unwrap();
    assert!(
        engine
            .grant_browser(id.into(), &dir)
            .unwrap_err()
            .contains("页面编号")
    );
    fs::write(
        source.join("McpContext.js"),
        "import { pageIds } from './sololab-page-id.mjs';",
    )
    .unwrap();
    let node = dir.join(VERSION).join("node-path");
    fs::write(&node, "/missing/node").unwrap();
    assert!(engine.grant_browser(id.into(), &dir).is_err());
    fs::write(&node, mock.to_str().unwrap()).unwrap();
    (dir, engine)
}

#[test]
fn browser_lifecycle_across_engines() {
    let _guard = TEST_GRANT.lock().unwrap();
    let (dir, engine) = mock_installation();
    let mock = dir.join("mock-acp");
    let other = Engine::new(Some(mock.to_str().unwrap().into()), Provider::Antigravity);
    let id = "chat";
    let bin = dir.join(VERSION).join("node_modules/.bin");
    let helper = dir
        .join(VERSION)
        .join(MCP_SOURCE)
        .join("sololab-page-id.mjs");
    let marker = dir.join("owner");
    fs::write(&marker, unsafe { libc::getpgrp() }.to_string()).unwrap();
    assert!(engine.grant_browser(id.into(), &dir).is_err());
    assert_eq!(engine.browser_status(), BrowserStatus::Unconfirmed);
    fs::write(&marker, "").unwrap();
    engine.grant_browser(id.into(), &dir).unwrap();
    assert!(other.grant_browser(id.into(), &dir).is_err());
    let send = |key: &str, native: Option<NativeSession>| {
        engine.submit(
            key.into(),
            Some(dir.to_str().unwrap().into()),
            "test".into(),
            vec![],
            native,
            vec![],
            None,
        )
    };
    for rejected in ["unknown", "no-load"] {
        fs::write(dir.join(rejected), "").unwrap();
        assert_eq!(send(id, None), None);
        assert!(!finished(&engine, id).submitted);
        assert!(!dir.join("requests").exists());
        fs::remove_file(dir.join(rejected)).unwrap();
    }
    assert_eq!(send(id, None), None);
    let native = finished(&engine, id).native.unwrap();
    assert!(send(id, None).is_some());
    let before = fs::read(dir.join("requests")).unwrap();
    for missing in [&helper, &bin.join("chrome-devtools-mcp")] {
        let backup = missing.with_extension("hold");
        fs::rename(missing, &backup).unwrap();
        assert_eq!(send(id, Some(native.clone())), None);
        let blocked = finished(&engine, id);
        assert!(!blocked.submitted);
        assert!(blocked.blocks.iter().any(
            |b| matches!(b, crate::Output::Note{text} if text.contains("install-browser-mcp"))
        ));
        assert_eq!(fs::read(dir.join("requests")).unwrap(), before);
        assert!(fs::read(&marker).unwrap().is_empty());
        fs::rename(&backup, missing).unwrap();
    }
    assert_eq!(send(id, Some(native.clone())), None);
    assert!(finished(&engine, id).submitted);
    engine.read_history(native.clone()).unwrap();
    assert_eq!(send("ordinary", None), None);
    assert!(finished(&engine, "ordinary").submitted);
    engine.discover_catalog().unwrap();
    fs::write(dir.join("pause"), "").unwrap();
    assert_eq!(send(id, Some(native.clone())), None);
    for _ in 0..500 {
        if dir.join("waiting").exists() {
            break;
        }
        thread::sleep(Duration::from_millis(10));
    }
    assert!(dir.join("waiting").exists());
    engine.revoke_browser(id.into());
    assert!(matches!(
        engine.browser_status(),
        BrowserStatus::Releasing { .. }
    ));
    assert!(other.grant_browser("other".into(), &dir).is_err());
    let revoked = finished(&engine, id);
    assert!(revoked.blocks.iter().any(|b| matches!(
        b,
        Output::Tool {
            status: ToolStatus::Interrupted,
            ..
        }
    )));
    assert_eq!(engine.browser_status(), BrowserStatus::Available);
    other.grant_browser("other".into(), &dir).unwrap();
    fs::remove_file(dir.join("pause")).unwrap();
    assert_eq!(send(id, Some(native)), None);
    assert!(finished(&engine, id).submitted);
    let requests = fs::read_to_string(dir.join("requests")).unwrap();
    let frames: Vec<Value> = requests
        .lines()
        .map(|s| serde_json::from_str(s).unwrap())
        .collect();
    // Authorized new/load, history, ordinary new, catalog, revoke, then
    // the same native session without Chrome while the other engine owns it.
    assert_eq!(frames.len(), 7);
    for (i, frame) in frames.iter().enumerate() {
        let servers = &frame["params"]["mcpServers"];
        if matches!(i, 0 | 1 | 5) {
            assert_eq!(servers[0]["name"], "sololab-browser");
        } else {
            assert_eq!(servers, &json!([]));
        }
        if matches!(i, 1 | 2 | 5 | 6) {
            assert_eq!(frame["params"]["sessionId"], "original");
        }
    }
    other.close("other".into());
    assert_eq!(engine.browser_status(), BrowserStatus::Available);
    // The adapter exits before a stubborn child. Never hand off on leader exit.
    engine.grant_browser(id.into(), &dir).unwrap();
    fs::write(dir.join("orphan"), "").unwrap();
    let original = NativeSession {
        session_id: "original".into(),
        cwd: dir.to_str().unwrap().into(),
    };
    assert_eq!(send(id, Some(original)), None);
    assert!(finished(&engine, id).submitted);
    assert_eq!(engine.browser_status(), BrowserStatus::Unconfirmed);
    engine.revoke_browser(id.into());
    assert!(other.grant_browser("other".into(), &dir).is_err());
    fs::remove_file(dir.join("orphan")).unwrap();
    for _ in 0..100 {
        if other.grant_browser("other".into(), &dir).is_ok() {
            break;
        }
        thread::sleep(Duration::from_millis(10));
    }
    assert!(matches!(
        other.browser_status(),
        BrowserStatus::Authorized { .. }
    ));
    engine.shutdown();
    other.shutdown();
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn browser_crash_blocks_handoff_until_the_old_group_exits() {
    use std::process::{Command, Stdio};
    const HOST: &str = "SOLOLAB_TEST_BROWSER_HOST";
    if let Some(root) = std::env::var_os(HOST) {
        // Run the production engine in its own disposable host so the parent
        // can interrupt it without invoking Engine::drop or the shutdown hook.
        let dir = PathBuf::from(root);
        let engine = Engine::new(
            Some(dir.join("mock-acp").display().to_string()),
            Provider::Codex,
        );
        engine.grant_browser("old".into(), &dir).unwrap();
        assert_eq!(
            engine.submit(
                "old".into(),
                Some(dir.display().to_string()),
                "test".into(),
                vec![],
                None,
                vec![],
                None
            ),
            None
        );
        thread::sleep(Duration::from_secs(15));
        panic!("test host was not terminated by parent");
    }
    let _guard = TEST_GRANT.lock().unwrap();
    let (dir, engine) = mock_installation();
    let marker = dir.join("owner");
    fs::write(dir.join("pause"), "").unwrap();
    fs::write(dir.join("survive-host"), "").unwrap();
    let mut host = Command::new(std::env::current_exe().unwrap())
        .args(["--exact", thread::current().name().unwrap()])
        .env(HOST, &dir)
        .stdout(Stdio::null())
        .spawn()
        .unwrap();
    for _ in 0..500 {
        if dir.join("waiting").exists() || host.try_wait().unwrap().is_some() {
            break;
        }
        thread::sleep(Duration::from_millis(10));
    }
    assert!(dir.join("waiting").exists());
    let pid = fs::read_to_string(&marker).unwrap().parse().unwrap();
    assert!(
        engine
            .grant_browser("new".into(), &dir)
            .unwrap_err()
            .contains("其他应用实例")
    );
    host.kill().unwrap();
    host.wait().unwrap();
    assert!(!sololab_acp::Connection::group_exited(pid));
    assert!(engine.grant_browser("new".into(), &dir).is_err());
    assert_eq!(engine.browser_status(), BrowserStatus::Unconfirmed);
    fs::remove_file(dir.join("survive-host")).unwrap();
    for _ in 0..300 {
        if sololab_acp::Connection::group_exited(pid) {
            break;
        }
        thread::sleep(Duration::from_millis(10));
    }
    assert!(sololab_acp::Connection::group_exited(pid));
    engine.grant_browser("new".into(), &dir).unwrap();
    engine.revoke_browser("new".into());
    assert_eq!(engine.browser_status(), BrowserStatus::Available);
    assert!(fs::read(&marker).unwrap().is_empty());
    engine.shutdown();
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn browser_repeated_session_load_does_not_leave_process_groups() {
    let _guard = TEST_GRANT.lock().unwrap();
    let (dir, engine) = mock_installation();
    let id = "reload";
    engine.grant_browser(id.into(), &dir).unwrap();
    let mut native = None;
    for _ in 0..20 {
        assert_eq!(
            engine.submit(
                id.into(),
                Some(dir.display().to_string()),
                "test".into(),
                vec![],
                native,
                vec![],
                None
            ),
            None
        );
        let view = finished(&engine, id);
        assert!(view.submitted && view.native.is_some());
        native = view.native;
        assert!(fs::read(dir.join("owner")).unwrap().is_empty());
    }
    let groups = fs::read_to_string(dir.join("groups")).unwrap();
    assert_eq!(groups.lines().count(), 20);
    for pid in groups.lines() {
        assert!(sololab_acp::Connection::group_exited(pid.parse().unwrap()));
    }
    engine.shutdown();
    assert_eq!(engine.browser_status(), BrowserStatus::Available);
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn browser_stop_disconnect_close_and_shutdown_release_the_process_group() {
    let _guard = TEST_GRANT.lock().unwrap();
    let (dir, engine) = mock_installation();
    let id = "recovery";
    let marker = dir.join("owner");
    let send = |native: Option<NativeSession>| {
        assert_eq!(
            engine.submit(
                id.into(),
                Some(dir.display().to_string()),
                "test".into(),
                vec![],
                native,
                vec![],
                None
            ),
            None
        );
    };
    let authorized = BrowserStatus::Authorized {
        id: id.into(),
        provider: Provider::Codex,
    };
    engine.grant_browser(id.into(), &dir).unwrap();
    send(None);
    let native = finished(&engine, id).native.unwrap();
    let interrupted = |view: &TurnView| {
        assert!(view.submitted && view.reply_completed_at.is_none());
        assert_eq!(view.native.as_ref(), Some(&native));
        assert!(view.blocks.iter().any(|b| matches!(b,
                Output::Tool{title, status: ToolStatus::Interrupted,..} if title == TOOL_TITLE)));
    };

    // An adapter can exit without sending either the tool or prompt result.
    fs::write(dir.join("disconnect"), "").unwrap();
    send(Some(native.clone()));
    interrupted(&finished(&engine, id));
    assert_eq!(engine.browser_status(), authorized);
    assert!(fs::read(&marker).unwrap().is_empty());
    fs::remove_file(dir.join("disconnect")).unwrap();

    fs::write(dir.join("pause"), "").unwrap();
    for action in ["stop", "timeout", "close", "shutdown"] {
        if action == "timeout" {
            fs::write(dir.join("stuck"), "").unwrap();
        }
        send(Some(native.clone()));
        let start = Instant::now();
        loop {
            assert!(
                start.elapsed() < Duration::from_secs(5),
                "{action} not started"
            );
            if let Some(view) = engine.take_update(id.into())
                && view.blocks.iter().any(|b| {
                    matches!(
                        b,
                        Output::Tool {
                            status: ToolStatus::InProgress,
                            ..
                        }
                    )
                })
            {
                break;
            }
            thread::sleep(Duration::from_millis(10));
        }
        let pid = fs::read_to_string(&marker).unwrap().parse().unwrap();
        assert!(!sololab_acp::Connection::group_exited(pid));
        match action {
            "close" => {
                engine.close(id.into());
                assert!(matches!(
                    engine.browser_status(),
                    BrowserStatus::Releasing { .. }
                ));
                for _ in 0..500 {
                    if engine.browser_status() == BrowserStatus::Available {
                        break;
                    }
                    thread::sleep(Duration::from_millis(10));
                }
                assert_eq!(engine.browser_status(), BrowserStatus::Available);
                engine.grant_browser(id.into(), &dir).unwrap();
            }
            "shutdown" => {
                engine.shutdown();
                assert_eq!(engine.browser_status(), BrowserStatus::Available);
            }
            _ => {
                engine.cancel(id.into());
                let view = finished(&engine, id);
                interrupted(&view);
                assert_eq!(engine.browser_status(), authorized);
                if action == "timeout" {
                    assert!(dir.join("cancel-received").is_file());
                    assert!(
                        view.blocks
                            .iter()
                            .any(|b| matches!(b, Output::Note{text} if text.contains("停止超时")))
                    );
                    fs::remove_file(dir.join("stuck")).unwrap();
                }
            }
        }
        assert!(
            sololab_acp::Connection::group_exited(pid),
            "group survived {action}"
        );
        assert!(fs::read(&marker).unwrap().is_empty());
    }
    fs::remove_dir_all(dir).unwrap();
}
