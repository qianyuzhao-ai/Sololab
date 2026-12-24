use super::*;
use crate::Engine;
use std::{fs, os::unix::fs::PermissionsExt, thread};

struct Fixture {
    root: PathBuf,
    engine: Engine,
}

impl Fixture {
    fn new() -> Self {
        let root = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        fs::create_dir(&root).unwrap();
        let exe = root.join("pi-acp");
        fs::write(&exe, include_str!("pi_fixture.py")).unwrap();
        fs::set_permissions(&exe, fs::Permissions::from_mode(0o700)).unwrap();
        let engine = Engine::new(Some(exe.to_string_lossy().into_owned()), Provider::Pi);
        Self { root, engine }
    }

    fn turn(&self, text: &str, native: Option<NativeSession>) -> TurnView {
        assert_eq!(
            self.engine.submit(
                "chat".into(),
                Some(self.root.to_string_lossy().into_owned()),
                text.into(),
                vec![],
                native,
                vec![],
                None,
            ),
            None
        );
        let mut environment = None;
        for _ in 0..600 {
            if let Some(mut view) = self.engine.take_update("chat".into()) {
                environment = view.pi_environment.take().or(environment);
                if !view.running {
                    view.pi_environment = environment;
                    return view;
                }
            }
            thread::sleep(Duration::from_millis(10));
        }
        panic!("Pi turn did not finish");
    }

    fn log(&self) -> String {
        fs::read_to_string(self.root.join("trace")).unwrap()
    }
}

impl Drop for Fixture {
    fn drop(&mut self) {
        self.engine.shutdown();
        let _ = fs::remove_dir_all(&self.root);
    }
}

#[test]
fn large_pi_catalog_only_probes_requested_models() {
    let f = Fixture::new();
    fs::write(f.root.join("many"), "").unwrap();
    let catalog = f.engine.discover_catalog().unwrap();
    assert_eq!(catalog.models.len(), 60);
    assert_eq!(catalog.thought_levels[0].name, "high");
    assert!(catalog.current_mode_id.is_none());
    assert_eq!(
        catalog.models.iter().filter(|m| m.effort.is_some()).count(),
        1
    );
    assert_eq!(f.log(), "initialize\nnew\nclose\n");
    let selected = f.engine.discover_model("beta/1".into()).unwrap();
    let effort = selected.effort.unwrap();
    assert_eq!(effort.levels[0].name, "low");
    assert_eq!(effort.levels[0].value, "low");
    assert_eq!(f.log().matches("set_config_option").count(), 1);
    let plain = f.engine.discover_model("alpha/3".into()).unwrap();
    assert!(plain.effort.unwrap().levels.is_empty());
    for id in ["beta/4", "gamma/2", "invalid"] {
        assert!(f.engine.discover_model(id.into()).is_err());
    }
    assert_eq!(f.log().matches("set_config_option").count(), 4);
    assert_eq!(f.log().matches("close").count(), 6);
}

#[test]
fn warm_pi_rolls_stats_and_recovers_from_counter_reset() {
    let f = Fixture::new();
    let first = f.turn("one", None);
    assert_eq!(first.pi_environment.as_deref(), Some("Pi environment"));
    let native = first.native.clone().unwrap();
    let second = f.turn("two", Some(native.clone()));
    for view in [first, second] {
        assert!(matches!(&view.blocks[..], [Output::Text { text }] if text == "ok"));
        let usage = view.turn_usage.unwrap();
        assert_eq!(
            (usage.input, usage.cached_read, usage.output, usage.total),
            (Some(8), Some(4), Some(2), Some(10))
        );
        assert_eq!(usage.cost.unwrap().amount, 0.25);
        assert_eq!(view.context_usage.unwrap().used, 42);
        assert_eq!(view.thought_level.as_deref(), Some("high"));
    }
    assert!(f.engine.has_warm_link("chat".into()));
    assert_eq!(
        f.log(),
        "initialize\nnew\n/session\none\n/session\ntwo\n/session\n"
    );
    let reset = f.turn("/compact", Some(native.clone()));
    assert_eq!(reset.turn_usage.unwrap().total, None);
    assert_eq!(
        f.turn("three", Some(native)).turn_usage.unwrap().total,
        Some(10)
    );
    f.engine.release_session("chat".into());
    for _ in 0..200 {
        if !f.engine.has_warm_link("chat".into()) {
            break;
        }
        thread::sleep(Duration::from_millis(10));
    }
    assert!(f.log().ends_with("close\n"));
}

#[test]
fn pi_late_stats_do_not_leak_or_resubmit_the_question() {
    let f = Fixture::new();
    let view = f.turn("timeout", None);
    assert!(view.submitted && !f.engine.has_warm_link("chat".into()));
    assert_eq!(view.turn_usage.unwrap().total, None);
    assert!(matches!(&view.blocks[..], [Output::Text { text }] if text == "ok"));
    assert_eq!(f.log().matches("timeout").count(), 1);
}

#[test]
fn pi_revoking_commands_disables_reports_even_with_a_warm_baseline() {
    let f = Fixture::new();
    let first = f.turn("one", None);
    let revoked = f.turn("revoke", first.native);
    assert!(revoked.has_available_commands && revoked.available_commands.is_empty());
    assert_eq!(revoked.turn_usage.unwrap().total, None);
    let next = f.turn("two", revoked.native);
    assert_eq!(next.turn_usage.unwrap().total, None);
    assert_eq!(f.log().matches("/session").count(), 2);
}

#[test]
fn pi_command_update_during_stats_reaches_chat_without_the_report() {
    let f = Fixture::new();
    let view = f.turn("revoke-on-report", None);
    assert!(view.has_available_commands && view.available_commands.is_empty());
    assert!(view.catalog.unwrap().available_commands.is_empty());
    assert!(matches!(&view.blocks[..], [Output::Text { text }] if text == "ok"));
    let next = f.turn("two", view.native);
    assert_eq!(next.turn_usage.unwrap().total, None);
    assert_eq!(f.log().matches("/session").count(), 2);
}

#[test]
fn pi_loads_exact_id_on_second_page_and_never_falls_back_to_new() {
    for repeated in [false, true] {
        let f = Fixture::new();
        if repeated {
            fs::write(f.root.join("repeat"), "").unwrap();
        }
        let native = NativeSession {
            session_id: "s".into(),
            cwd: f.root.to_string_lossy().into_owned(),
        };
        let replay = f.engine.read_history(native);
        if repeated {
            assert!(replay.is_err());
            assert!(!f.log().contains("load"));
        } else {
            assert!(matches!(&replay.unwrap().blocks[..],
                [Output::Prompt { text, .. }, Output::Text { text: reply }] if text == "selected" && reply == "reply"));
            assert!(f.log().contains("list\nlist\nload"));
        }
        assert!(!f.log().contains("new"));
    }
}

#[test]
fn pi_stats_require_load_support_and_an_exact_adapter_version() {
    for marker in ["unverified", "no-load"] {
        let f = Fixture::new();
        fs::write(f.root.join(marker), "").unwrap();
        let view = f.turn("one", None);
        assert!(matches!(&view.blocks[..], [Output::Text { text }] if text == "ok"));
        assert_eq!(view.turn_usage.unwrap().total, None);
        assert!(!f.log().contains("/session"));
    }
}

// Opt-in only. Runs two short model prompts through the managed ACP adapter.
// Remove only sessions created here, and only via the advertised ACP delete method.
#[test]
#[ignore = "requires a configured managed pi-acp and consumes API tokens"]
fn managed_pi_roundtrip() {
    let exe =
        PathBuf::from(std::env::var_os("HOME").unwrap()).join(".local/share/sololab/bin/pi-acp");
    let root = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
    fs::create_dir(&root).unwrap();
    let root = root.canonicalize().unwrap();
    let engine = Engine::new(Some(exe.to_string_lossy().into_owned()), Provider::Pi);
    let program = engine.program.as_ref().unwrap();
    let mut sessions = Vec::new();
    let mut saved = Vec::new();
    let steering = "Continue without tools. Reply only alpha.";
    let check = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let probe = engine.probe_endpoint();
        assert_eq!(probe.agent_name.as_deref(), Some("pi-acp"));
        assert_eq!(probe.agent_version.as_deref(), Some("0.0.36"));
        assert_eq!(probe.health, EndpointHealth::Ready);
        eprintln!("pi-acp 0.0.36 · {}", probe.capabilities.join(" · "));
        assert!(probe.capabilities.iter().any(|cap| cap == "内嵌上下文"));
        for label in ["alpha", "beta"] {
            let source = if label == "alpha" {
                "example.swift"
            } else {
                "notes.md"
            };
            let path = root.join(source);
            fs::write(
                &path,
                if label == "alpha" {
                    "let example = 42\n"
                } else {
                    "# Example\n"
                },
            )
            .unwrap();
            let files = vec![path.to_string_lossy().into_owned()];
            let input = format!("Do not use tools. Respond with just the word {label}.");
            let mut target = None;
            for text in [&input[..], "/name Sololab-ACP-test"] {
                let start = Instant::now();
                assert_eq!(
                    engine.submit(
                        label.into(),
                        Some(root.to_string_lossy().into_owned()),
                        text.into(),
                        if text == input { files.clone() } else { vec![] },
                        target.clone(),
                        vec![],
                        None
                    ),
                    None
                );
                let mut environment = false;
                let mut steered = false;
                let view = loop {
                    assert!(start.elapsed() < Duration::from_secs(60), "turn timeout");
                    if let Some(view) = engine.take_update(label.into()) {
                        if target.is_none()
                            && let Some(native) = &view.native
                        {
                            assert!(history::same_dir(&native.cwd, root.to_str().unwrap()));
                            target = Some(native.clone());
                            sessions.push(native.clone());
                        }
                        environment |= view.pi_environment.is_some();
                        if !steered
                            && view.running
                            && view.submitted
                            && text == input
                            && label == "alpha"
                        {
                            steered = engine.steer(label.into(), steering.into(), vec![]);
                        }
                        assert!(view.uninjected_steers.is_empty());
                        assert!(view.decision.is_none(), "unexpected permission request");
                        if !view.running {
                            break view;
                        }
                    }
                    thread::sleep(Duration::from_millis(10));
                };
                eprintln!(
                    "{}: {:?}, environment={}, usage={:?}",
                    if text == input { "model" } else { "warm /name" },
                    start.elapsed(),
                    environment,
                    view.turn_usage.as_ref().and_then(|u| u.total)
                );
                assert!(view.submitted && engine.has_warm_link(label.into()));
                if text == input {
                    assert!(
                        view.turn_cursor
                            .as_ref()
                            .and_then(|c| c.pi_replay_digest.as_ref())
                            .is_some()
                    );
                    if label == "alpha" {
                        assert!(steered);
                        assert_eq!(
                            view.blocks
                                .iter()
                                .filter(
                                    |b| matches!(b, Output::Prompt {text, ..} if text == steering)
                                )
                                .count(),
                            1
                        );
                    }
                    saved.push(Output::Prompt {
                        text: text.into(),
                        files: vec![source.into()],
                        local_paths: files.clone(),
                        cursor: view.turn_cursor.clone(),
                    });
                    fs::remove_file(&path).unwrap();
                    assert!(
                        matches!(&view.blocks.last(), Some(Output::Text {text}) if text.trim().to_lowercase().contains(label))
                    );
                    assert!(view.turn_usage.unwrap().total.is_some_and(|n| n > 0));
                    assert!(view.available_commands.iter().any(|cmd| cmd.name == "name"));
                }
            }
            engine.release_session(label.into());
            for _ in 0..300 {
                if !engine.has_warm_link(label.into()) {
                    break;
                }
                thread::sleep(Duration::from_millis(10));
            }
            assert!(!engine.has_warm_link(label.into()));
        }
        assert_ne!(sessions[0].session_id, sessions[1].session_id);
        let mut client = engine.runtime.block_on(async {
            let mut link = Link::spawn(program, &root).unwrap();
            link.handshake().await.unwrap();
            link
        });
        let entries = engine
            .runtime
            .block_on(client.entries(root.to_str()))
            .unwrap();
        engine.runtime.block_on(client.close());
        for ((target, label), local) in sessions.iter().zip(["alpha", "beta"]).zip(saved) {
            assert!(
                entries
                    .iter()
                    .any(|e| e.native.session_id == target.session_id
                        && e.title == "Sololab-ACP-test")
            );
            let replay = engine.read_history(target.clone()).unwrap();
            if label == "alpha" {
                assert_eq!(
                    replay
                        .blocks
                        .iter()
                        .filter(|b| matches!(b, Output::Prompt {text, ..} if text == steering))
                        .count(),
                    1
                );
            }
            let merged =
                history::reconcile_history(vec![local.clone()], replay.blocks.clone()).unwrap();
            assert_eq!(merged.first(), Some(&local));
            assert!(
                matches!(replay.blocks.first(), Some(Output::Prompt { text, .. }) if text.contains(label))
            );
        }
    }));
    engine.shutdown();
    engine.runtime.block_on(async {
        let mut client = Link::spawn(program, &root).unwrap();
        client
            .send(
                "initialize",
                json!({"protocolVersion":1,"clientCapabilities":{}}),
            )
            .unwrap();
        let init = client.response().await.unwrap();
        if init["agentCapabilities"]["sessionCapabilities"]["delete"].is_object() {
            for target in sessions {
                client
                    .send("session/delete", json!({"sessionId":target.session_id}))
                    .unwrap();
                client.response().await.unwrap();
            }
        }
        client.close().await;
    });
    let _ = fs::remove_dir_all(root);
    if let Err(error) = check {
        std::panic::resume_unwind(error);
    }
}

#[test]
#[ignore = "requires a configured managed pi-acp; does not submit a prompt"]
fn managed_pi_catalog() {
    let engine = Engine::new(None, Provider::Pi);
    let start = Instant::now();
    let catalog = engine.discover_catalog().expect("Pi ACP catalog");
    let elapsed = start.elapsed();
    engine.shutdown();
    let providers = catalog
        .models
        .iter()
        .filter_map(|model| model.id.split_once('/').map(|(provider, _)| provider))
        .collect::<HashSet<_>>();
    eprintln!(
        "Pi ACP: {} models, {} providers, {} active levels, {:?}",
        catalog.models.len(),
        providers.len(),
        catalog.thought_levels.len(),
        elapsed
    );
    assert!(!catalog.models.is_empty());
    assert_eq!(
        catalog.models.iter().filter(|m| m.effort.is_some()).count(),
        1
    );
    assert!(
        catalog
            .thought_levels
            .iter()
            .all(|item| !item.name.starts_with("Thinking: "))
    );
    assert!(catalog.modes.is_empty() && catalog.current_mode_id.is_none());
}

#[test]
fn pi_commands_are_project_scoped_and_handle_late_load() {
    let f = Fixture::new();
    fs::write(f.root.join("commands"), "fresh").unwrap();
    let cwd = f.root.to_string_lossy().into_owned();
    let commands = f.engine.discover_pi_commands(Some(cwd.clone())).unwrap();
    assert_eq!(commands[1].input_hint, "<name>");
    assert_eq!(commands[3].source.as_deref(), Some("prompt"));
    assert_eq!(commands.last().unwrap().name, "fresh");
    assert!(!f.log().contains("/session"));
    fs::write(f.root.join("commands"), "loaded").unwrap();
    let snapshot = f
        .engine
        .read_history(NativeSession {
            cwd,
            session_id: "s".into(),
        })
        .unwrap();
    let commands = snapshot.catalog.unwrap().available_commands;
    assert_eq!(commands.last().unwrap().name, "loaded");
    assert!(!commands.iter().any(|command| command.name == "fresh"));
}

#[test]
fn pi_notices_and_retries_do_not_break_markdown_or_complete_the_turn() {
    let f = Fixture::new();
    let first = f.turn("retry", None);
    assert_eq!(first.pi_notices.len(), 3);
    assert!(first.pi_notices[0].contains("rate limited"));
    assert!(first.pi_notices[1].contains("Extension says hello"));
    assert!(first.reply_completed_at.is_some());
    assert!(
        matches!(&first.blocks[..], [Output::Thought { text: thought }, Output::Text { text }]
        if thought == "late thought" && text == "**before**")
    );
    let second = f.turn("failed-retry", first.native);
    assert!(second.reply_completed_at.is_none());
    assert!(
        matches!(second.blocks.last(), Some(Output::Note { text }) if text.contains("Final failure"))
    );
}

#[test]
fn pi_answer_is_bound_to_worker_raw_id_and_option_not_label() {
    let f = Fixture::new();
    let request = |action: &str| {
        assert!(
            f.engine
                .submit(
                    "same-chat".into(),
                    Some(f.root.to_string_lossy().into_owned()),
                    action.into(),
                    vec![],
                    None,
                    vec![],
                    None
                )
                .is_none()
        );
        for _ in 0..500 {
            if let Some(decision) = f
                .engine
                .take_update("same-chat".into())
                .and_then(|v| v.decision)
            {
                return decision;
            }
            thread::sleep(Duration::from_millis(10));
        }
        panic!("no question");
    };
    let first = request("ask");
    f.engine.close("same-chat".into());
    let answers = || {
        fs::read_to_string(f.root.join("answers"))
            .unwrap_or_default()
            .lines()
            .map(|line| serde_json::from_str::<Value>(line).unwrap())
            .collect::<Vec<_>>()
    };
    for _ in 0..500 {
        if !answers().is_empty() {
            break;
        }
        thread::sleep(Duration::from_millis(10));
    }
    assert_eq!(answers(), vec![json!({"id":7, "outcome":"cancelled"})]);
    let next = request("string");
    assert_ne!(first.token, next.token);
    assert!(
        !f.engine
            .answer_option("same-chat".into(), first.token, "choice-0".into())
    );
    assert!(
        !f.engine
            .answer_option("same-chat".into(), next.token, "Two".into())
    );
    assert!(
        f.engine
            .answer_option("same-chat".into(), next.token, "choice-2".into())
    );
    assert!(
        !f.engine
            .answer_option("same-chat".into(), next.token, "choice-1".into())
    );
    for _ in 0..500 {
        if answers().len() == 2 {
            break;
        }
        thread::sleep(Duration::from_millis(10));
    }
    assert_eq!(
        answers()[1],
        json!({"id":"7", "outcome":"selected", "optionId":"choice-2"})
    );
}

#[test]
fn pi_title_changes_check_the_cold_replay_even_without_stats() {
    for (action, switched) in [("title-only", false), ("title-and-switch", true)] {
        for verified in [true, false] {
            let f = Fixture::new();
            if !verified {
                fs::write(f.root.join("unverified"), "").unwrap();
            }
            let native = NativeSession {
                session_id: "s".into(),
                cwd: f
                    .root
                    .canonicalize()
                    .unwrap()
                    .to_string_lossy()
                    .into_owned(),
            };
            let view = f.turn(action, Some(native.clone()));
            assert_eq!(view.native, Some(native));
            assert_eq!(view.pi_branch_changed, switched);
            assert_eq!(
                view.session_title.as_deref(),
                (!switched).then_some("updated title")
            );
            assert_eq!(f.engine.has_warm_link("chat".into()), !switched);
            assert_eq!(f.log().matches("load\n").count(), 2);
            assert_eq!(f.log().contains("/session"), verified);
        }
    }
}

#[test]
fn pi_session_changes_retire_the_link_and_do_not_relabel_the_original() {
    let f = Fixture::new();
    fs::write(f.root.join("commands"), "fork").unwrap();
    let first = f.turn("ordinary", None);
    assert!(!first.pi_branch_changed);
    let native = first.native.unwrap();
    let fork = f.turn("/fork", Some(native.clone()));
    assert!(fork.pi_branch_changed);
    assert!(fork.turn_usage.is_none() && fork.context_usage.is_none());
    assert_eq!(fork.native, Some(native.clone()));
    assert!(!f.engine.has_warm_link("chat".into()));
    let _ = f.engine.discover_catalog().unwrap();
    let entries = f.engine.list_history().unwrap();
    let other = entries
        .iter()
        .find(|e| e.native.session_id == "forked")
        .unwrap();
    let replay = f.engine.read_history(other.native.clone()).unwrap();
    assert!(
        matches!(replay.blocks.first(), Some(Output::Prompt {text, ..}) if text == "new branch")
    );
    assert!(entries.iter().any(|e| e.native == native));
}

#[test]
fn pi_entry_checks_apply_to_the_installer_and_engine() {
    assert!(Program::from_path(Provider::Pi, PathBuf::from("pi-acp")).is_err());
    let fake = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
    assert!(Program::from_path(Provider::Pi, fake.join("pi")).is_err());
    assert!(Program::from_path(Provider::Pi, fake.join("pi-acp")).is_ok());
}
