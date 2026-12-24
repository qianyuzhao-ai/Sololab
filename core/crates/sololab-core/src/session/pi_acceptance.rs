//! Real adapter and Pi, isolated HOME, no network model provider. The test
//! driver only submits ACP requests. Pi loads and owns all extensions.
use super::*;
use crate::Engine;
use std::{fs, os::unix::fs::PermissionsExt, thread};

fn managed_adapter() -> Program {
    let path = std::env::var_os("SOLOLAB_PI_CANDIDATE")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(std::env::var_os("HOME").unwrap()).join(".local/share/sololab/bin/pi-acp")
        });
    let entry = Program::from_path(Provider::Pi, path).expect("无效的 ACP 入口");
    assert!(entry.path.is_file(), "Pi ACP 入口不可用");
    entry
}

struct IsolatedPi {
    root: PathBuf,
    cwd: PathBuf,
    engine: Engine,
    native: Option<NativeSession>,
    cached: Vec<Output>,
}

impl Drop for IsolatedPi {
    fn drop(&mut self) {
        self.engine.shutdown();
        let _ = fs::remove_dir_all(&self.root);
    }
}

impl IsolatedPi {
    fn new() -> Self {
        let managed = managed_adapter().path;
        let root = std::env::temp_dir()
            .canonicalize()
            .unwrap()
            .join(uuid::Uuid::new_v4().to_string());
        let cwd = root.join("project");
        fs::create_dir_all(&cwd).unwrap();
        let extensions = root.join("agent/extensions");
        fs::create_dir_all(&extensions).unwrap();
        fs::write(
            extensions.join("offline.ts"),
            include_str!("../../tests/fixtures/offline.ts"),
        )
        .unwrap();
        let launcher = root.join("pi-acp");
        fs::write(
            &launcher,
            format!(
                r#"#!/bin/bash
set -eu
base="$(cd "$(dirname "$0")" && pwd)"
exec /usr/bin/env -i HOME="$base" PATH="/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin" \
    PI_SKIP_VERSION_CHECK=1 PI_ACP_ENABLE_EMBEDDED_CONTEXT=true \
    PI_CODING_AGENT_DIR="$base/agent" PI_CODING_AGENT_SESSION_DIR="$base/agent/sessions" \
    '{}' "$@"
"#,
                managed.to_string_lossy().replace('\'', "'\\''")
            ),
        )
        .unwrap();
        fs::set_permissions(&launcher, fs::Permissions::from_mode(0o700)).unwrap();
        let engine = Engine::new(Some(launcher.to_string_lossy().into_owned()), Provider::Pi);
        let fixture = Self {
            root,
            cwd,
            engine,
            native: None,
            cached: vec![],
        };
        let catalog = fixture.engine.discover_catalog().unwrap();
        assert_eq!(
            catalog.models.len(),
            1,
            "unexpected provider in isolated ACP"
        );
        assert_eq!(
            catalog.current_model_id.as_deref(),
            Some("sololab-fixture/replay")
        );
        fixture
    }

    fn install_examples(&self) {
        let source = PathBuf::from(
            std::env::var_os("SOLOLAB_PI_EXAMPLES").expect("use scripts/test-pi-acp.sh"),
        );
        let extensions = self.root.join("agent/extensions");
        for name in ["hello.ts", "protected-paths.ts", "permission-gate.ts"] {
            fs::copy(source.join(name), extensions.join(name)).unwrap();
        }
        self.install_dialogs();
    }

    fn install_dialogs(&self) {
        fs::write(
            self.root.join("agent/extensions/dialogs.ts"),
            include_str!("../../tests/fixtures/dialogs.ts"),
        )
        .unwrap();
    }

    fn turn(&mut self, text: &str) -> TurnView {
        self.answering(text, None)
    }

    fn tracked(&mut self, text: &str) -> TurnView {
        let view = self.turn(text);
        self.cached.push(Output::Prompt {
            text: text.into(),
            files: vec![],
            local_paths: vec![],
            cursor: view.turn_cursor.clone(),
        });
        self.cached.extend_from_slice(&view.blocks);
        view
    }

    fn answering(&mut self, text: &str, mut choice: Option<&str>) -> TurnView {
        let start = Instant::now();
        assert_eq!(
            self.engine.submit(
                "test".into(),
                Some(self.cwd.to_string_lossy().into_owned()),
                text.into(),
                vec![],
                self.native.clone(),
                self.cached.clone(),
                None
            ),
            None
        );
        loop {
            assert!(start.elapsed() < Duration::from_secs(30), "timeout: {text}");
            if let Some(view) = self.engine.take_update("test".into()) {
                if let Some(native) = &view.native {
                    if let Some(old) = &self.native {
                        assert_eq!(old, native);
                    }
                    self.native = Some(native.clone());
                }
                if let Some(environment) = &view.pi_environment {
                    eprintln!(
                        "Pi startup: {}",
                        environment.lines().next().unwrap_or_default()
                    );
                }
                if let Some(decision) = view.decision.as_ref() {
                    let id = choice.take().expect("unexpected permission");
                    assert_eq!(decision.category, DecisionCategory::ExtensionQuestion);
                    eprintln!(
                        "  dialog: {} {:?}",
                        decision.title,
                        decision
                            .options
                            .iter()
                            .map(|o| &o.option_id)
                            .collect::<Vec<_>>()
                    );
                    if text == "/fixture-dialog confirm" {
                        assert_eq!(decision.detail.as_deref(), Some("This is a fixture only."));
                    }
                    assert!(
                        self.engine
                            .answer_option("test".into(), decision.token, id.into())
                    );
                }
                if !view.running {
                    assert!(
                        choice.is_none(),
                        "no permission for {text}: {:?}",
                        view.blocks
                    );
                    eprintln!(
                        "Pi ACP {:.32}: {} blocks, {} notices, {:?}",
                        text,
                        view.blocks.len(),
                        view.pi_notices.len(),
                        start.elapsed()
                    );
                    assert!(view.submitted, "setup error: {:?}", view.blocks);
                    return view;
                }
            }
            thread::sleep(Duration::from_millis(10));
        }
    }

    fn reload(&self) -> Vec<Output> {
        self.engine.release_session("test".into());
        let start = Instant::now();
        while self.engine.has_warm_link("test".into()) {
            assert!(start.elapsed() < Duration::from_secs(5));
            thread::sleep(Duration::from_millis(10));
        }
        self.engine
            .read_history(self.native.clone().unwrap())
            .unwrap()
            .blocks
    }
}

#[test]
#[ignore = "requires the managed pi-acp; uses only an isolated offline fixture"]
fn isolated_pi_commands() {
    let mut pi = IsolatedPi::new();
    pi.install_dialogs();
    let view = pi.turn("anchor");
    assert!(
        matches!(view.blocks.last(), Some(Output::Text { text }) if text == "fixture answer"),
        "{:?}",
        view.blocks
    );
    assert!(
        !view
            .available_commands
            .iter()
            .any(|cmd| cmd.name == "queue")
    );
    assert!(
        view.available_commands
            .iter()
            .any(|cmd| cmd.name == "name" && cmd.input_hint == "<name>")
    );
    let mut saved = pi.reload();
    for command in [
        "/session",
        "/name sololab-example",
        "/steering",
        "/follow-up",
        "/changelog",
        "/export",
        "/autocompact off",
        "/compact retain the anchor",
        "/queue",
    ] {
        if command.starts_with("/compact") {
            // Force a genuine compaction without a model service or any private data.
            for index in 0..3 {
                let filler = format!("filler {index} {}", "x".repeat(42_000));
                let filler_view = pi.turn(&filler);
                assert!(matches!(
                    filler_view.blocks.last(),
                    Some(Output::Text { .. })
                ));
            }
            saved = pi.reload();
            assert_eq!(
                saved
                    .iter()
                    .filter(|b| matches!(b, Output::Prompt { .. }))
                    .count(),
                4
            );
            // An extension question immediately before compaction leaves a
            // receipt in Sololab only. It must not break suffix alignment.
            let question = "/fixture-dialog select";
            let answer = pi.answering(question, Some("choice-2"));
            assert!(
                answer
                    .turn_cursor
                    .as_ref()
                    .is_some_and(|c| c.pi_local_command)
            );
            saved.push(Output::Prompt {
                text: question.into(),
                files: vec![],
                local_paths: vec![],
                cursor: answer.turn_cursor,
            });
            saved.extend(answer.blocks);
        }
        let view = pi.turn(command);
        assert!(
            !matches!(view.blocks.last(), Some(Output::Note { .. })),
            "{:?}",
            view.blocks
        );
        if command == "/export" {
            assert!(
                matches!(view.blocks.last(), Some(Output::Media{payload}) if payload.kind == MediaKind::ResourceLink)
            );
        }
        if command.starts_with("/compact") {
            assert!(
                matches!(view.blocks.first(), Some(Output::Text{text}) if text.starts_with("Compaction completed."))
            );
        }
        let remote = pi.reload();
        let prompts: Vec<_> = remote
            .iter()
            .filter_map(|b| match b {
                Output::Prompt { text, .. } => Some(text.as_str()),
                _ => None,
            })
            .collect();
        eprintln!(
            "  replay: {:?}",
            prompts
                .iter()
                .map(|text| text.chars().take(16).collect::<String>())
                .collect::<Vec<_>>()
        );
        // 0.0.36 does not advertise /queue: it reaches the model verbatim.
        assert_eq!(prompts.contains(&command), command == "/queue");
        if command.starts_with("/compact") {
            assert!(view.pi_compacted && view.turn_usage.as_ref().unwrap().total.is_none());
            assert!(!prompts.contains(&"anchor"));
            let last = saved
                .iter_mut()
                .rev()
                .find(|b| matches!(b, Output::Prompt { .. }))
                .unwrap();
            if let Output::Prompt { cursor, .. } = last {
                cursor.get_or_insert_default().pi_compacted = true;
            }
        }
        let merged = history::reconcile_for_provider(Provider::Pi, saved.clone(), remote).unwrap();
        assert!(matches!(merged.first(), Some(Output::Prompt { text,.. }) if text == "anchor"));
        if command != "/queue" {
            assert_eq!(merged, saved);
        }
    }
}

#[test]
#[ignore = "requires the managed pi-acp and the pinned upstream examples"]
fn isolated_pi_extensions() {
    let mut pi = IsolatedPi::new();
    pi.install_examples();
    let hello = pi.turn("tool:hello");
    assert!(
        hello.blocks.iter().any(
            |b| matches!(b, Output::Tool { status: ToolStatus::Completed, detail, .. }
        if detail.contains("Hello, Sololab!"))
        ),
        "{:?}",
        hello.blocks
    );
    let allowed = pi.answering("tool:allow", Some("choice-0"));
    assert!(allowed.blocks.iter().any(|b| matches!(
        b,
        Output::DecisionRecord {
            outcome: DecisionOutcomeState::Selected,
            ..
        }
    )));
    assert_eq!(
        fs::read_to_string(pi.cwd.join("allowed-marker")).unwrap(),
        "sudo"
    );
    fs::write(pi.cwd.join("denied-marker"), "unchanged").unwrap();
    pi.answering("tool:deny", Some("choice-1"));
    assert_eq!(
        fs::read_to_string(pi.cwd.join("denied-marker")).unwrap(),
        "unchanged"
    );
    fs::write(pi.cwd.join(".env.example"), "unchanged").unwrap();
    let blocked = pi.turn("tool:protect");
    assert!(
        blocked
            .pi_notices
            .iter()
            .any(|notice| notice.contains("Blocked write"))
    );
    assert_eq!(
        fs::read_to_string(pi.cwd.join(".env.example")).unwrap(),
        "unchanged"
    );
    let source = pi.cwd.join("example.swift");
    let before = "// demo\nlet n = 1\n";
    let after = "// demo\nlet n = 2\n";
    fs::write(&source, before).unwrap();
    let edit = pi.turn("tool:edit");
    assert!(edit.blocks.iter().any(|b| matches!(b, Output::Tool { status: ToolStatus::Completed, diffs, locations, .. }
        if diffs.len() == 1 && diffs[0].old_text.as_deref() == Some(before)
            && diffs[0].new_text == after && locations.contains(&format!("{}:2", source.display()))
    )), "{:?}", edit.blocks);
    assert_eq!(fs::read_to_string(source).unwrap(), after);
    let mut saved = pi.reload();
    for (arg, id, expected) in [
        ("select", Some("choice-2"), "beta 2"),
        ("confirm", Some("no"), "false"),
        ("confirm", Some("yes"), "true"),
        ("input", None, "undefined"),
        ("editor", None, "undefined"),
        ("custom", None, "undefined"),
    ] {
        let view = pi.answering(&format!("/fixture-dialog {arg}"), id);
        eprintln!("  notices: {:?}", view.pi_notices);
        assert!(
            view.turn_cursor
                .as_ref()
                .is_some_and(|cursor| cursor.pi_local_command)
        );
        saved.push(Output::Prompt {
            text: format!("/fixture-dialog {arg}"),
            files: vec![],
            local_paths: vec![],
            cursor: view.turn_cursor.clone(),
        });
        saved.extend_from_slice(&view.blocks);
        assert!(
            view.pi_notices
                .iter()
                .any(|s| s.contains(&format!("{arg} returned {expected}"))),
            "{:?}",
            view.blocks
        );
    }
    let next = pi.turn("still responsive");
    assert!(matches!(next.blocks.last(), Some(Output::Text{text}) if text == "fixture answer"));
    let replay = pi.reload();
    let merged =
        history::reconcile_for_provider(Provider::Pi, saved.clone(), replay.clone()).unwrap();
    assert!(merged.starts_with(&saved));
    assert!(matches!(merged.last(), Some(Output::Text { text }) if text == "fixture answer"));
    eprintln!(
        "replayed {:?}",
        replay
            .iter()
            .filter_map(|b| if let Output::Prompt { text, .. } = b {
                Some(text)
            } else {
                None
            })
            .collect::<Vec<_>>()
    );
}

#[test]
#[ignore = "requires managed pi-acp and isolated fixtures"]
fn isolated_pi_branch() {
    fn prompts(blocks: &[Output]) -> Vec<&str> {
        blocks
            .iter()
            .filter_map(|b| match b {
                Output::Prompt { text, .. } => Some(text.as_str()),
                _ => None,
            })
            .collect()
    }
    for action in ["fork", "tree", "new", "switch"] {
        let mut pi = IsolatedPi::new();
        pi.install_examples();
        pi.tracked("anchor");
        let mark = pi.tracked("/fixture-branch mark");
        assert!(
            !mark.pi_branch_changed && mark.pi_notices.iter().any(|n| n.contains("fixture marked"))
        );
        pi.tracked("original branch");
        let view = pi.tracked(&format!("/fixture-branch {action}"));
        assert!(
            view.pi_branch_changed,
            "{action}: {:?}, {:?}",
            view.blocks, view.pi_notices
        );
        assert!(view.turn_usage.is_none());
        assert!(!pi.engine.has_warm_link("test".into()));
        if action == "switch" {
            assert!(
                view.pi_notices
                    .iter()
                    .any(|n| n.contains("fixture switched"))
            );
        }
        let original = pi.native.as_ref().unwrap();
        let old = pi.reload();
        let entries = pi.engine.list_history().unwrap();
        assert!(entries.iter().any(|e| &e.native == original));
        assert!(entries.iter().all(|e| Path::new(&e.native.cwd) == pi.cwd));
        eprintln!(
            "{action}: original prompts {:?}, listed {} sessions",
            prompts(&old),
            entries.len()
        );
        if action == "tree" {
            assert_eq!(entries.len(), 1);
            assert_eq!(prompts(&old), ["anchor", "tree branch"]);
            assert!(matches!(
                history::reconcile_for_provider(Provider::Pi, pi.cached.clone(), old),
                Err(HistoryError::PiBranchChanged)
            ));
        } else {
            assert_eq!(entries.len(), 2);
            assert_eq!(prompts(&old), ["anchor", "original branch"]);
            let branch = entries.into_iter().find(|e| &e.native != original).unwrap();
            let other = pi.engine.read_history(branch.native).unwrap();
            let expected = match action {
                "fork" => vec!["anchor", "forked branch"],
                "switch" => vec!["anchor", "switch branch"],
                _ => vec!["new branch"],
            };
            assert_eq!(prompts(&other.blocks), expected);
            // Explicitly resume only the original session after the user
            // has chosen that recovery path.
            pi.cached = old;
            let continued = pi.tracked("continue original");
            assert!(!continued.pi_branch_changed);
            assert_eq!(
                prompts(&pi.reload()),
                ["anchor", "original branch", "continue original"]
            );
        }
    }
}

#[test]
#[ignore = "requires managed pi-acp and isolated fixtures"]
fn isolated_pi_expansion() {
    let mut pi = IsolatedPi::new();
    let agent = pi.root.join("agent");
    fs::create_dir_all(agent.join("prompts")).unwrap();
    fs::write(agent.join("prompts/explain.md"), "Explain this: $ARGUMENTS").unwrap();
    fs::create_dir_all(agent.join("skills/example")).unwrap();
    fs::write(
        agent.join("skills/example/SKILL.md"),
        "---\nname: example\ndescription: Controlled test\n---\nOnly a simple example.",
    )
    .unwrap();
    let first = pi.tracked("anchor");
    assert!(
        first
            .available_commands
            .iter()
            .any(|c| c.name == "explain" && c.source.as_deref() == Some("prompt"))
    );
    assert!(
        first
            .available_commands
            .iter()
            .any(|c| c.name == "skill:example")
    );
    for command in ["/explain hello", "/skill:example abc"] {
        let reply = pi.tracked(command);
        assert!(!reply.pi_branch_changed);
        assert!(
            reply
                .turn_cursor
                .as_ref()
                .is_some_and(|c| c.pi_replay_digest.is_some())
        );
        assert!(pi.engine.has_warm_link("test".into()));
    }
    let replay = pi.reload();
    assert!(matches!(&replay[2], Output::Prompt { text, .. } if text == "Explain this: hello"));
    assert!(
        matches!(&replay[4], Output::Prompt { text, .. } if text.contains("Only a simple example."))
    );
    let merged = history::reconcile_for_provider(Provider::Pi, pi.cached.clone(), replay).unwrap();
    assert_eq!(merged, pi.cached);
}

#[test]
#[ignore = "requires the managed pi-acp and isolated examples"]
fn isolated_pi_concurrent_projects() {
    let pi = IsolatedPi::new();
    pi.install_examples();
    let second = pi.root.join("second");
    fs::create_dir(&second).unwrap();
    let send = |id: &str, project: &Path, text: &str, native: Option<NativeSession>| {
        assert_eq!(
            pi.engine.submit(
                id.into(),
                Some(project.to_string_lossy().into_owned()),
                text.into(),
                vec![],
                native,
                vec![],
                None
            ),
            None
        );
    };
    let wait = |id: &str, question: bool| {
        let start = Instant::now();
        loop {
            assert!(start.elapsed() < Duration::from_secs(20), "timeout: {id}");
            if let Some(view) = pi.engine.take_update(id.into()) {
                if !view.running {
                    assert!(!question && view.submitted, "{id}: {:?}", view.blocks);
                    return view;
                }
                if question && view.decision.is_some() {
                    return view;
                }
            }
            thread::sleep(Duration::from_millis(10));
        }
    };

    send("a", &pi.cwd, "first", None);
    send("b", &second, "tool:hello", None);
    let a = wait("a", false);
    let b = wait("b", false);
    assert_eq!(a.turn_usage.unwrap().total, Some(10));
    assert_eq!(b.turn_usage.unwrap().total, Some(20));
    let a = a.native.unwrap();
    let b = b.native.unwrap();
    assert_ne!(a.session_id, b.session_id);
    assert_eq!(Path::new(&a.cwd), pi.cwd);
    assert_eq!(Path::new(&b.cwd), second);
    for cancel in [false, true] {
        send("a", &pi.cwd, "/fixture-dialog select", Some(a.clone()));
        send("b", &second, "/fixture-dialog select", Some(b.clone()));
        let left = wait("a", true).decision.unwrap();
        let right = wait("b", true).decision.unwrap();
        assert_ne!(left.token, right.token);
        assert!(
            !pi.engine
                .answer_option("b".into(), left.token, "choice-1".into())
        );
        if cancel {
            pi.engine.cancel("a".into());
            let stopped = wait("a", false);
            assert!(stopped.blocks.iter().any(|b| matches!(
                b,
                Output::DecisionRecord {
                    outcome: DecisionOutcomeState::Cancelled,
                    ..
                }
            )));
        }
        assert!(
            pi.engine
                .answer_option("b".into(), right.token, "choice-2".into())
        );
        let right = wait("b", false);
        assert!(
            right
                .pi_notices
                .iter()
                .any(|n| n.contains("returned beta 2"))
        );
        assert_eq!(right.native.as_ref(), Some(&b));
        assert!(pi.engine.has_warm_link("b".into()));
        if !cancel {
            assert!(
                pi.engine
                    .answer_option("a".into(), left.token, "choice-0".into())
            );
            let left = wait("a", false);
            assert!(left.pi_notices.iter().any(|n| n.contains("returned alpha")));
            assert_eq!(left.native.as_ref(), Some(&a));
        }
    }
    send("b", &second, "still here", Some(b.clone()));
    let last = wait("b", false);
    assert_eq!(last.turn_usage.unwrap().total, Some(10));
    assert_eq!(last.native, Some(b));
    assert_eq!(pi.engine.list_history().unwrap().len(), 2);
}

fn check_managed_contract(init: &Value, expected: &str) -> Result<()> {
    let agent = &init["agentInfo"];
    let caps = &init["agentCapabilities"];
    let prompt = &caps["promptCapabilities"];
    let session = &caps["sessionCapabilities"];
    let auth = init["authMethods"].as_array().is_some_and(|methods| {
        methods.iter().any(|method| {
            method["type"] == "terminal"
                && method["id"] == "pi_terminal_login"
                && method["args"] == json!(["--terminal-login"])
        })
    });
    let checks = [
        ("protocolVersion", init["protocolVersion"] == 1),
        ("agentInfo.name", agent["name"] == "pi-acp"),
        ("agentInfo.version", agent["version"] == expected),
        ("loadSession", caps["loadSession"] == true),
        ("session/list", session["list"].is_object()),
        ("session/close", session["close"].is_object()),
        ("session/delete", session["delete"].is_object()),
        ("image", prompt["image"] == true),
        ("embeddedContext", prompt["embeddedContext"] == true),
        ("audio", prompt["audio"] == false),
        ("steering", init["_meta"]["steering"]["supported"] == true),
        ("terminal login", auth),
        ("MCP HTTP", caps["mcpCapabilities"]["http"] == false),
        ("MCP SSE", caps["mcpCapabilities"]["sse"] == false),
        ("Chrome", !crate::browser::compatible(Provider::Pi, agent)),
    ];
    let changed = checks
        .iter()
        .filter_map(|(name, ok)| (!ok).then_some(*name))
        .collect::<Vec<_>>();
    if !changed.is_empty() {
        return Err(format!(
            "Pi ACP 握手能力与预期不一致，请复核 {}",
            changed.join("、")
        ));
    }
    if expected != pi::VERIFIED_VERSION {
        return Err(format!(
            "pi-acp {expected} 尚未通过版本验收。请复验隔离会话后更新内核支持的版本。"
        ));
    }
    Ok(())
}

#[tokio::test]
#[ignore = "real Pi ACP initialize only, also run before installing a candidate"]
async fn managed_pi_capability_matrix() {
    let expected = std::env::var("SOLOLAB_PI_EXPECTED_VERSION")
        .unwrap_or_else(|_| pi::VERIFIED_VERSION.into());
    let program = managed_adapter();
    let mut link = Link::spawn(&program, &std::env::temp_dir()).unwrap();
    let response = timeout(Duration::from_secs(10), link.handshake_inner(false)).await;
    let negotiated = link.pi_session_stats
        && link.can_list
        && link.can_close_session
        && link.can_steer
        && link.images
        && link.resources
        && !link.browser_supported;
    link.close().await;
    let init = response
        .expect("ACP initialize 超时")
        .expect("ACP 握手失败");
    if let Err(reason) = check_managed_contract(&init, &expected) {
        panic!("{reason}");
    }
    assert!(negotiated, "内核协商结果与握手不一致");
    eprintln!("pi-acp {expected} ACP v1 capability matrix passed");
}

#[test]
fn pi_contract_rejects_unknown_versions_and_missing_or_changed_capabilities() {
    let approved = json!({
        "protocolVersion": 1, "agentInfo": {"name": "pi-acp", "version": pi::VERIFIED_VERSION},
        "authMethods":[{"type":"terminal","id":"pi_terminal_login","args":["--terminal-login"]}],
        "_meta":{"steering":{"supported":true}},
        "agentCapabilities": {
            "loadSession": true,
            "sessionCapabilities":{"list":{},"close":{},"delete":{}},
            "mcpCapabilities": {"http":false,"sse":false},
            "promptCapabilities":{"embeddedContext":true,"image":true,"audio":false}
        }
    });
    check_managed_contract(&approved, pi::VERIFIED_VERSION).unwrap();
    let mut unknown = approved.clone();
    unknown["agentInfo"]["version"] = json!("0.0.0-untested");
    assert!(check_managed_contract(&unknown, "0.0.0-untested").is_err());
    for field in [
        "/agentInfo/name",
        "/agentInfo/version",
        "/protocolVersion",
        "/authMethods/0/args",
        "/agentCapabilities/loadSession",
        "/agentCapabilities/sessionCapabilities/list",
        "/agentCapabilities/sessionCapabilities/close",
        "/agentCapabilities/sessionCapabilities/delete",
        "/agentCapabilities/promptCapabilities/image",
        "/agentCapabilities/promptCapabilities/audio",
        "/agentCapabilities/promptCapabilities/embeddedContext",
        "/_meta/steering/supported",
        "/agentCapabilities/mcpCapabilities/http",
        "/agentCapabilities/mcpCapabilities/sse",
    ] {
        let mut changed = approved.clone();
        let value = changed.pointer_mut(field).unwrap();
        *value = value.as_bool().map_or(Value::Null, |b| json!(!b));
        assert!(
            check_managed_contract(&changed, pi::VERIFIED_VERSION).is_err(),
            "{field}"
        );
    }
}
