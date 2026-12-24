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

    fn turn(&mut self, text: &str) -> TurnView {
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
                assert!(view.decision.is_none(), "unexpected permission");
                if !view.running {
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
