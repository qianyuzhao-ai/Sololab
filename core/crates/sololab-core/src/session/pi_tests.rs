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
        for _ in 0..600 {
            if let Some(view) = self.engine.take_update("chat".into())
                && !view.running
            {
                return view;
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
fn warm_pi_rolls_stats_and_recovers_from_counter_reset() {
    let f = Fixture::new();
    let first = f.turn("one", None);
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
