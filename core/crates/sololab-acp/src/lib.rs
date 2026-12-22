//! Incremental framing for one ACP stdout stream. Transport for local ACP agents.

use serde_json::Value;

#[derive(Debug, PartialEq, Eq)]
pub enum FrameError {
    TooLarge,
    InvalidJson,
    InvalidEnvelope,
    Truncated,
}

/// One decoder per connection. Discard it on error. Never log the raw input.
pub struct Decoder {
    pending: Vec<u8>,
    limit: usize,
}

impl Decoder {
    /// The byte limit includes the optional CR but excludes LF.
    pub fn new(limit: usize) -> Self {
        Self {
            pending: Vec::new(),
            limit,
        }
    }

    /// Emit complete JSON-RPC objects in wire order, even if a later frame fails.
    pub fn feed(&mut self, bytes: &[u8], mut emit: impl FnMut(Value)) -> Result<(), FrameError> {
        for part in bytes.split_inclusive(|byte| *byte == b'\n') {
            let line = part.strip_suffix(b"\n");
            let fragment = line.unwrap_or(part);
            if fragment.len() > self.limit - self.pending.len() {
                return Err(FrameError::TooLarge);
            }
            self.pending.extend_from_slice(fragment);
            if line.is_some() {
                let frame: Value =
                    serde_json::from_slice(&self.pending).map_err(|_| FrameError::InvalidJson)?;
                if frame.get("jsonrpc").and_then(Value::as_str) != Some("2.0") {
                    return Err(FrameError::InvalidEnvelope);
                }
                self.pending.clear();
                emit(frame);
            }
        }
        Ok(())
    }

    /// EOF between frames is clean. EOF inside a frame must not trigger an action.
    pub fn finish(self) -> Result<(), FrameError> {
        if self.pending.is_empty() {
            Ok(())
        } else {
            Err(FrameError::Truncated)
        }
    }
}

mod transport;
pub use transport::Connection;
