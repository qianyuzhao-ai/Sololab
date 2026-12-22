use serde_json::Value;
use sololab_acp::{Decoder, FrameError};

const SAMPLE: &[u8] = include_bytes!("../../../../docs/V1/fixtures/cli-output.synthetic.jsonl");

#[test]
fn replay_shared_fixture_across_utf8_and_frame_boundaries() {
    let expected: Vec<Value> = std::str::from_utf8(SAMPLE)
        .unwrap()
        .lines()
        .map(|line| serde_json::from_str(line).unwrap())
        .collect();
    assert!(
        expected
            .iter()
            .any(|f| f["method"] == "session/request_permission" && f["id"] == 7)
    );
    for size in [1, 17, SAMPLE.len()] {
        let mut decoder = Decoder::new(4096);
        let mut received = Vec::new();
        for chunk in SAMPLE.chunks(size) {
            decoder.feed(chunk, |f| received.push(f)).unwrap();
        }
        decoder.finish().unwrap();
        assert_eq!(received, expected);
    }
}

#[test]
fn preserves_string_and_numeric_ids_and_accepts_crlf() {
    let mut ids = Vec::new();
    let mut decoder = Decoder::new(128);
    decoder.feed(b"{\"jsonrpc\":\"2.0\",\"id\":\"7\",\"result\":{}}\r\n{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{}}\n",
        |frame| ids.push(frame["id"].clone())).unwrap();
    assert_eq!(ids, [Value::from("7"), Value::from(7)]);
}

#[test]
fn bounds_partial_lines_and_never_dispatches_truncated_input() {
    let mut decoder = Decoder::new(4);
    decoder.feed(b"1234", |_| unreachable!()).unwrap();
    assert_eq!(
        decoder.feed(b"5", |_| unreachable!()),
        Err(FrameError::TooLarge)
    );
    let mut decoder = Decoder::new(128);
    decoder
        .feed(
            br#"{"jsonrpc":"2.0","method":"partial"}"#,
            |_| unreachable!(),
        )
        .unwrap();
    assert_eq!(decoder.finish(), Err(FrameError::Truncated));
}

#[test]
fn stops_at_first_bad_frame_without_losing_prior_frames() {
    let mut count = 0;
    let frame = b"{\"jsonrpc\":\"2.0\",\"method\":\"session/update\"}\n";
    let bytes = [frame.as_slice(), b"bad\n", frame].concat();
    assert_eq!(
        Decoder::new(frame.len() - 1).feed(&bytes, |_| count += 1),
        Err(FrameError::InvalidJson)
    );
    assert_eq!(count, 1);
    assert_eq!(
        Decoder::new(128).feed(b"{}\n", |_| unreachable!()),
        Err(FrameError::InvalidEnvelope)
    );
}
