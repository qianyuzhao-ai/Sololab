//! Real adapter and Pi, isolated HOME, no network model provider. The test
//! driver only submits ACP requests. Pi loads and owns all extensions.
use super::*;
use crate::Engine;
use std::{fs, os::unix::fs::PermissionsExt, thread};

struct IsolatedPi {
    root: PathBuf,
    cwd: PathBuf,
    engine: Engine,
    native: Option<NativeSession>,
}

impl Drop for IsolatedPi {
    fn drop(&mut self) {
        self.engine.shutdown();
        let _ = fs::remove_dir_all(&self.root);
    }
}

impl IsolatedPi {
    fn new() -> Self {
        let managed = PathBuf::from(std::env::var_os("HOME").unwrap())
            .join(".local/share/sololab/bin/pi-acp");
        assert!(managed.is_file());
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
        fs::write(
            extensions.join("dialogs.ts"),
            include_str!("../../tests/fixtures/dialogs.ts"),
        )
        .unwrap();
    }

    fn turn(&mut self, text: &str) -> TurnView {
        self.answering(text, None)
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
                vec![],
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
