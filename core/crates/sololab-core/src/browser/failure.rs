//! Classify ACP tool results without retaining page content or local paths.
use serde_json::Value;

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum BrowserFailure {
    FileAccess,
    Connection,
    Timeout,
    PageUnavailable,
    ElementChanged,
    Dialog,
    Operation,
    Interrupted,
}

/// Error output and status may arrive on different ACP frames. Keep only
/// the category and an explicit MCP error flag, never the raw result.
#[derive(Default)]
pub(crate) struct BrowserCall {
    cause: Option<BrowserFailure>,
    is_error: bool,
    landed_on_blank_page: bool,
}

impl BrowserCall {
    pub(crate) fn landed_on_blank_page(&self) -> bool {
        self.landed_on_blank_page && !self.is_error
    }

    pub(crate) fn observe(
        &mut self,
        event: &Value,
        status: Option<crate::ToolStatus>,
        replay: bool,
    ) -> (Option<crate::ToolStatus>, Option<BrowserFailure>) {
        use crate::ToolStatus;
        self.is_error |= event["rawOutput"]["isError"] == true;
        let status = match event["status"].as_str() {
            Some("cancelled" | "canceled") => Some(ToolStatus::Interrupted),
            _ if self.is_error => Some(ToolStatus::Failed),
            _ => status,
        };
        if !replay
            && !self.is_error
            && (BrowserFailure::value_reports_blank_page(&event["rawOutput"])
                || BrowserFailure::value_reports_blank_page(&event["content"]))
        {
            self.landed_on_blank_page = true;
        }
        if !replay
            && !matches!(
                status,
                Some(ToolStatus::Completed | ToolStatus::Interrupted)
            )
        {
            self.cause = [
                self.cause,
                BrowserFailure::from_value(&event["rawOutput"]),
                BrowserFailure::from_value(&event["content"]),
            ]
            .into_iter()
            .flatten()
            .reduce(BrowserFailure::prefer_specific);
        }
        (status, self.cause)
    }
}

impl BrowserFailure {
    // A generic connection message can wrap the specific file access error.
    fn prefer_specific(self, other: Self) -> Self {
        if other == Self::FileAccess {
            other
        } else {
            self
        }
    }

    fn from_value(value: &Value) -> Option<Self> {
        match value {
            Value::String(s) => Self::from_text(s),
            Value::Array(items) => items
                .iter()
                .filter_map(Self::from_value)
                .reduce(Self::prefer_specific),
            Value::Object(fields) => fields
                .iter()
                .filter(|(key, value)| {
                    !matches!(key.as_str(), "uri" | "name" | "mimeType")
                        && !(key.as_str() == "data" && value.is_string())
                })
                .filter_map(|(_, v)| Self::from_value(v))
                .reduce(Self::prefer_specific),
            _ => None,
        }
    }

    fn from_text(s: &str) -> Option<Self> {
        let text = s[..s.floor_char_boundary(4096.min(s.len()))].to_ascii_lowercase();
        let has = |parts: &[&str]| parts.iter().any(|part| text.contains(part));
        if text.contains("devtoolsactiveport")
            && has(&[
                "eperm",
                "eacces",
                "blocked reading",
                "permission denied",
                "denied by file permissions",
            ])
        {
            Some(Self::FileAccess)
        } else if has(&[
            "could not connect to chrome",
            "not connected to a browser",
            "browser disconnected",
            "connection closed",
            "devtoolsactiveport",
        ]) {
            Some(Self::Connection)
        } else if has(&["a dialog is open", "dialog is already open"]) {
            Some(Self::Dialog)
        } else if text.contains("net::err_aborted") {
            // Chrome may have closed, or the navigation itself was cancelled.
            Some(Self::Interrupted)
        } else if has(&[
            "no snapshot found",
            "element uid",
            "element with uid",
            "node is detached",
            "take a new snapshot",
        ]) {
            Some(Self::ElementChanged)
        } else if has(&[
            "no page found",
            "no page selected",
            "selected page has been closed",
            "target closed",
            "session closed",
            "no target with given id",
            "unknown page",
            "invalid page id",
            "invalid pageid",
            "missing chrome target id",
            "ambiguous chrome page id",
        ]) || (text.contains("page ")
            && (text.contains(" is closed") || text.contains(" not found")))
        {
            Some(Self::PageUnavailable)
        } else if has(&[
            "navigation timeout",
            "timed out",
            "timeouterror",
            "timeout of ",
            "timeout exceeded",
        ]) {
            Some(Self::Timeout)
        } else {
            None
        }
    }

    fn value_reports_blank_page(value: &Value) -> bool {
        match value {
            Value::String(s) => {
                let text = s[..s.floor_char_boundary(2048.min(s.len()))].to_ascii_lowercase();
                text.contains("url: about:blank")
                    || text.contains("\"url\":\"about:blank\"")
                    || text.contains("\"url\": \"about:blank\"")
                    || text.contains("[selected] about:blank")
            }
            Value::Array(items) => items.iter().any(Self::value_reports_blank_page),
            Value::Object(fields) => fields.iter().any(|(key, val)| {
                (key.eq_ignore_ascii_case("url") && val.as_str() == Some("about:blank"))
                    || (!matches!(key.as_str(), "uri" | "name" | "mimeType" | "data")
                        && Self::value_reports_blank_page(val))
            }),
            _ => false,
        }
    }

    pub(crate) fn detail(self) -> &'static str {
        match self {
            Self::FileAccess => "macOS 拒绝读取 Chrome 的 DevToolsActivePort。",
            Self::Connection => "未能连接到 Chrome。",
            Self::Timeout => "等待 Chrome 操作完成时超时。",
            Self::PageUnavailable => "目标标签页已关闭、跨轮编号失效或不可用。",
            Self::ElementChanged => "网页元素或快照已失效。",
            Self::Dialog => "网页有待处理的弹窗。",
            Self::Operation => "Chrome 操作失败。",
            Self::Interrupted => "Chrome 操作已中断。",
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{Output, ToolStatus, session::replay_frames};
    use serde_json::json;

    fn frames(updates: impl IntoIterator<Item = Value>) -> Vec<String> {
        updates
            .into_iter()
            .map(|update| {
                json!({"method":"session/update","params":{"sessionId":"s","update":update}})
                    .to_string()
            })
            .collect()
    }

    #[test]
    fn browser_failure_uses_only_current_result_and_known_error_categories() {
        use BrowserFailure::*;
        for (message, expected) in [
            (
                "Could not connect to Chrome in /private/secret",
                Some(Connection),
            ),
            ("Navigation timeout of 1000 ms exceeded", Some(Timeout)),
            ("net::ERR_ABORTED at secret", Some(Interrupted)),
            (
                "The selected page has been closed. Call list_pages",
                Some(PageUnavailable),
            ),
            ("No page found", Some(PageUnavailable)),
            ("Element uid 42 not found on page 2.", Some(ElementChanged)),
            ("No snapshot found for page 2.", Some(ElementChanged)),
            ("A dialog is open (confirm: secret).", Some(Dialog)),
            ("Unrecognized problem with secret", None),
        ] {
            let frames = frames([
                json!({"toolCallId":"a","sessionUpdate":"tool_call","title":"sololab-browser: click",
                       "rawInput":{"url":"https://secret/DevToolsActivePort","query":"EPERM"}}),
                json!({"toolCallId":"a","sessionUpdate":"tool_call_update","status":"failed"}),
                json!({"toolCallId":"a","sessionUpdate":"tool_call_update",
                       "content":[{"type":"content","content":{"type":"text","text":message}}]}),
            ]);
            let live = replay_frames("s", &frames, false);
            assert!(matches!(&live.blocks[..], [Output::Tool{
                browser_failure, status:ToolStatus::Failed, raw_input_json:None, raw_output_json:None, ..
            }] if *browser_failure == expected));
            assert!(!format!("{:?}", live.blocks).contains("secret"));
            let replay = replay_frames("s", &frames, true);
            assert!(matches!(&replay.blocks[..], [Output::Tool{
                browser_failure:None, status:ToolStatus::Failed, detail, ..
            }] if detail.is_empty()));
        }
    }

    #[test]
    fn browser_mcp_error_overrides_success_but_page_text_does_not() {
        let frames = frames([
            json!({"sessionUpdate":"tool_call","toolCallId":"a","rawInput":{"ServerName":"sololab-browser"}}),
            json!({"sessionUpdate":"tool_call_update","toolCallId":"a","rawOutput":{"isError":true,"message":"Could not connect to Chrome"}}),
            json!({"sessionUpdate":"tool_call","toolCallId":"b","title":"mcp__sololab-browser__take_snapshot"}),
            json!({"sessionUpdate":"tool_call_update","toolCallId":"b","rawOutput":{"text":"EPERM DevToolsActivePort"}}),
            json!({"sessionUpdate":"tool_call_update","toolCallId":"a","rawOutput":{"error":"EACCES /private/secret/DevToolsActivePort"}}),
            json!({"sessionUpdate":"tool_call_update","toolCallId":"a","status":"completed"}),
            json!({"sessionUpdate":"tool_call_update","toolCallId":"b","status":"completed"}),
        ]);
        let live = replay_frames("s", &frames, false);
        assert!(matches!(
            &live.blocks[..],
            [
                Output::Tool {
                    browser_failure: Some(BrowserFailure::FileAccess),
                    status: ToolStatus::Failed,
                    ..
                },
                Output::Tool {
                    browser_failure: None,
                    status: ToolStatus::Completed,
                    ..
                }
            ]
        ));
        assert!(!format!("{:?}", live.blocks).contains("secret"));
    }
}
