use super::*;
use crate::{PromptCursor, UninjectedSteer};
use std::collections::BTreeMap;

struct Pending {
    item: UninjectedSteer,
    cursor: Option<PromptCursor>,
}

pub(super) struct Steering<'a> {
    state: &'a Shared,
    requests: BTreeMap<u64, Pending>,
}

impl<'a> Steering<'a> {
    pub fn new(state: &'a Shared, enabled: bool) -> Self {
        set_can_steer(state, enabled);
        Self {
            state,
            requests: BTreeMap::new(),
        }
    }

    pub async fn send(&mut self, link: &mut Link, text: String, files: Vec<String>) -> Result<()> {
        let item = UninjectedSteer {
            text,
            files,
            retry_when_idle: false,
        };
        let prepared = prompt::prepare(item.text.clone(), item.files.clone())
            .await
            .and_then(|blocks| link.validate_prompt(&blocks).map(|_| blocks));
        let mut blocks = match prepared {
            Ok(blocks) => blocks,
            Err(text) => {
                update(self.state, |v| {
                    v.blocks.push(Output::Note { text });
                    v.uninjected_steers.push(item);
                });
                return Ok(());
            }
        };
        let cursor = pi::prepare_cursor(link.provider, &mut blocks);
        let result = link.send(
            "_session/steering",
            json!({
                "sessionId":link.session,
                "prompt":blocks,
                "_meta":{"steering":{"idleBehavior":"promptRequired"}}
            }),
        );
        self.requests.insert(link.request, Pending { item, cursor });
        result
    }

    pub fn handle(&mut self, frame: &Value, turn: &mut Turn) -> bool {
        let Some(mut pending) = frame["id"]
            .as_u64()
            .and_then(|id| self.requests.remove(&id))
        else {
            return false;
        };
        let outcome = frame["result"]["outcome"]
            .as_str()
            .filter(|_| frame["error"].is_null());
        if outcome != Some("injected") {
            pending.item.retry_when_idle = outcome == Some("promptRequired");
            update(self.state, |v| v.uninjected_steers.push(pending.item));
            return true;
        }
        let text = pending.item.text.trim().to_owned();
        let local_paths = pending.item.files;
        let files = local_paths
            .iter()
            .map(|path| {
                Path::new(path)
                    .file_name()
                    .map(|name| name.to_string_lossy().into_owned())
                    .unwrap_or_else(|| path.clone())
            })
            .collect();
        update(self.state, |v| {
            if let Some(Output::Prompt {
                text: echo,
                files: names,
                local_paths: paths,
                cursor,
            }) = v.blocks.last_mut()
                && echo.trim() == text
                && paths.is_empty()
                && turn.provider != Some(Provider::Pi)
            {
                *names = files;
                *paths = local_paths;
                if pending.cursor.is_some() {
                    *cursor = pending.cursor;
                }
            } else {
                v.blocks.push(Output::Prompt {
                    text,
                    files,
                    local_paths,
                    cursor: pending.cursor,
                });
            }
            turn.turn_start = v.blocks.len();
            turn.last_user_msg_id = None;
            turn.last_agent_msg_id = None;
        });
        true
    }

    // The prompt may finish before its concurrent steering RPC. Do not turn a
    // late "injected" into a second submission, or let it enter a stats reply.
    pub async fn settle(&mut self, link: &mut Link, turn: &mut Turn) {
        set_can_steer(self.state, false);
        if self.requests.is_empty() || turn.cancel_deadline.is_some() {
            return;
        }
        let drain = async {
            while !self.requests.is_empty() {
                let frame = link.io.receive().await?;
                if frame.get("method").is_some() {
                    if frame.get("id").is_some() {
                        link.reject_request(&frame)?;
                    } else if frame["method"] == "session/update"
                        && frame["params"]["sessionId"] == link.session
                    {
                        link.record_commands(&frame["params"]);
                        turn.apply(self.state, &frame["params"]["update"]);
                    }
                } else {
                    self.handle(&frame, turn);
                }
            }
            Ok::<_, String>(())
        };
        if !matches!(timeout(Duration::from_secs(2), drain).await, Ok(Ok(()))) {
            link.discard_after_turn = true;
        }
    }
}

impl Drop for Steering<'_> {
    fn drop(&mut self) {
        set_can_steer(self.state, false);
        if !self.requests.is_empty() {
            update(self.state, |v| {
                v.uninjected_steers.extend(
                    std::mem::take(&mut self.requests)
                        .into_values()
                        .map(|p| p.item),
                );
            });
        }
    }
}
