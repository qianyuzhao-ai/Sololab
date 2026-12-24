// Pi ACP-specific translation. Never read adapter state or re-open files to match replay.
use super::*;
use crate::{Engine, PromptCursor};
use base64::prelude::{BASE64_STANDARD, Engine as _};
use sha2::{Digest, Sha256};

/// Independently approved by the ACP contract and isolated replay tests.
pub(super) const VERIFIED_VERSION: &str = "0.0.36";

/// Private to the live link. Never persist the report, its session file or
/// the native Pi identifier, which is not the ACP session ID.
pub(super) struct Report {
    pub session: Option<String>,
    pub messages: Option<u64>,
    pub tokens: Option<crate::usage::PiTokens>,
}

impl Report {
    pub fn parse(text: &str) -> Self {
        let field = |name: &str| text.lines().find_map(|line| line.strip_prefix(name));
        Self {
            session: field("Session: ")
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_owned),
            messages: field("Messages: ").and_then(|s| s.trim().parse().ok()),
            tokens: crate::usage::PiTokens::parse(text),
        }
    }

    pub fn same_history(&self, before: &Self) -> bool {
        self.session.is_some()
            && self.session == before.session
            && self.messages.is_some()
            && self.messages == before.messages
            && self.tokens.is_some()
            && self.tokens == before.tokens
    }
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct PiAttachmentReview {
    pub text: String,
    pub text_files: Vec<String>,
    pub image_paths: Vec<String>,
}

#[uniffi::export]
impl Engine {
    // No session/new or prompt is sent here. The real session rechecks its own
    // negotiated capabilities before transmitting anything.
    pub fn review_pi_attachments(
        &self,
        text: String,
        files: Vec<String>,
    ) -> std::result::Result<Option<PiAttachmentReview>, HistoryError> {
        let program = self.program.as_ref().map_err(|err| err.clone())?;
        if program.provider != Provider::Pi {
            return Err("此附件预览仅适用于 Pi。".into());
        }
        self.runtime.block_on(async {
            let blocks = prompt::prepare(text.clone(), files.clone()).await?;
            let (resources, images) = self
                .catalog
                .read(program, async |client| {
                    Ok((client.resources, client.images))
                })
                .await?;
            validate_files(&blocks, images)?;
            if resources {
                return Ok(None);
            }
            let mut review = PiAttachmentReview {
                text: text.trim().to_owned(),
                text_files: Vec::new(),
                image_paths: Vec::new(),
            };
            for (path, block) in files
                .iter()
                .zip(blocks.iter().filter(|b| b["type"] != "text"))
            {
                if block["type"] == "image" {
                    review.image_paths.push(path.clone());
                } else {
                    let name = file_name(block);
                    let content = block["resource"]["text"]
                        .as_str()
                        .ok_or("附件缺少文本内容。")?;
                    if !review.text.is_empty() {
                        review.text.push_str("\n\n");
                    }
                    review
                        .text
                        .push_str(&format!("【附件：{name}】\n{content}\n【附件结束】"));
                    review.text_files.push(name);
                }
            }
            Ok((!review.text_files.is_empty()).then_some(review))
        })
    }
}

fn file_name(block: &Value) -> String {
    block["uri"]
        .as_str()
        .or_else(|| block["resource"]["uri"].as_str())
        .and_then(|uri| url::Url::parse(uri).ok())
        .and_then(|url| url.to_file_path().ok())
        .and_then(|path| path.file_name().map(|s| s.to_string_lossy().into_owned()))
        .unwrap_or_else(|| "附件".into())
}

pub(super) fn validate_files(blocks: &[Value], images: bool) -> Result<()> {
    for block in blocks {
        match block["type"].as_str() {
            Some("image") if !images => {
                return Err(format!(
                    "当前 Pi 适配器不支持图片「{}」，已保留草稿。",
                    file_name(block)
                ));
            }
            // pi-acp would silently turn a link into a local pathname.
            Some("resource_link") => {
                return Err(format!(
                    "无法发送「{}」。Pi 仅接受图片（合计最多 5 MiB）和 UTF-8 文本（合计最多 256 KiB），已保留草稿。",
                    file_name(block)
                ));
            }
            _ => {}
        }
    }
    Ok(())
}

pub(crate) fn replay_digest(text: &str) -> String {
    // The adapter stores messages as text, and Pi normalizes CRLF at the RPC boundary.
    let normalized = text.trim().replace("\r\n", "\n");
    BASE64_STANDARD.encode(Sha256::digest(normalized.as_bytes()))
}

pub(super) fn prepare_cursor(provider: Provider, blocks: &mut Vec<Value>) -> Option<PromptCursor> {
    if provider != Provider::Pi || blocks.is_empty() {
        return None;
    }
    // pi-acp session/load drops image-only user messages. Include the visible
    // filenames as a text anchor while still sending the images as image blocks.
    if blocks.iter().all(|block| block["type"] == "image") {
        let names = blocks.iter().map(file_name).collect::<Vec<_>>().join("、");
        blocks.insert(0, json!({"type":"text", "text":format!("[图片] {names}")}));
    } else if !blocks.iter().any(|block| block["type"] == "resource") {
        return None;
    }
    // Exact pi-acp 0.0.36 serialization. Save only the digest alongside the
    // prompt, so modifying a source file later cannot change history matching.
    let mut replay = String::new();
    for block in blocks {
        match block["type"].as_str() {
            Some("text") => replay.push_str(block["text"].as_str()?),
            Some("resource") => {
                let r = &block["resource"];
                replay.push_str(&format!(
                    "\n[Embedded Context] {} ({})\n{}",
                    r["uri"].as_str()?,
                    r["mimeType"].as_str()?,
                    r["text"].as_str()?
                ));
            }
            _ => {}
        }
    }
    Some(PromptCursor {
        pi_replay_digest: Some(replay_digest(&replay)),
        ..Default::default()
    })
}

impl Link {
    pub(super) fn pi_startup_info(&mut self, session: &Value) {
        let Some(info) = session["_meta"]["piAcp"]["startupInfo"].as_str() else {
            return;
        };
        self.pi_startup_echo = Some(info.to_owned());
        self.pi_prompt_names = info
            .lines()
            .skip_while(|line| line.trim() != "## Prompts")
            .skip(1)
            .take_while(|line| !line.starts_with("## "))
            .filter_map(|line| line.strip_prefix("- /").map(|name| name.trim().to_owned()))
            .collect();
        self.label_pi_prompts();
    }

    pub(super) fn label_pi_prompts(&mut self) {
        for command in &mut self.pending_commands {
            if self.pi_prompt_names.contains(&command.name) {
                command.source = Some("prompt".into());
            }
        }
    }

    pub(super) fn publish_pi_commands(&self, state: &Shared) {
        update(state, |view| {
            view.available_commands.clone_from(&self.pending_commands);
            view.has_available_commands = true;
            view.catalog
                .get_or_insert_with(SessionCatalog::default)
                .available_commands
                .clone_from(&self.pending_commands);
        });
    }
}

#[uniffi::export]
impl Engine {
    /// Only for an unsent composer. A disposable, cwd-scoped ACP probe can
    /// discover trusted commands without borrowing another project's catalog.
    pub fn discover_pi_commands(
        &self,
        cwd: Option<String>,
    ) -> std::result::Result<Vec<SlashCommandItem>, HistoryError> {
        let program = self.program.as_ref().map_err(|err| err.clone())?;
        if program.provider != Provider::Pi {
            return Err("仅 Pi 支持此命令目录。".into());
        }
        let cwd = program.cwd(&cwd.map(PathBuf::from).unwrap_or_else(std::env::temp_dir))?;
        self.runtime.block_on(async {
            let mut link = Link::spawn(program, &cwd)?;
            let request = async {
                link.handshake().await?;
                let session = link.new_probe(&cwd).await?;
                if let Some(commands) = session.get("availableCommands") {
                    link.pending_commands = parse_slash_commands(commands);
                    link.label_pi_prompts();
                } else {
                    link.advertises_command("session", None).await?;
                }
                Ok::<_, String>(std::mem::take(&mut link.pending_commands))
            };
            let result = timeout(Duration::from_secs(10), request).await;
            link.close().await;
            Ok(result.map_err(|_| "Pi 未及时返回项目命令。")??)
        })
    }
}

pub(super) const AUTO_COMPACT_FINISHED: &str =
    "Automatic compaction finished; context was summarized to continue the session.";

/// 0.0.36 emits retries as standalone text chunks and extension messages as
/// structured notifications. Never infer a turn outcome from either of them.
pub(super) fn notice(event: &Value, text: &str) -> Option<String> {
    if let Some(level) = event["_meta"]["piAcp"]["notify"]["level"].as_str() {
        let title = match level {
            "error" => "扩展错误",
            "warning" => "扩展提醒",
            _ => "扩展通知",
        };
        return Some(format!("{title} · {}", text.trim()));
    }
    if matches!(
        text,
        "Pi input UI request is not supported in ACP yet; cancelling it."
            | "Pi editor UI request is not supported in ACP yet; cancelling it."
            | "Pi custom UI request is not supported in ACP yet; cancelling it."
    ) {
        return Some(format!(
            "当前 Pi ACP 适配器不支持终端弹窗，已取消。请改用带参数的斜杠命令，例如 /review uncommitted。\n{text}"
        ));
    }
    if text == AUTO_COMPACT_FINISHED {
        return Some("Pi 已自动压缩上下文，早期消息保留在本地。".into());
    }
    if text == "Context nearing limit, running automatic compaction..." {
        return Some("Pi 正在自动压缩上下文…".into());
    }
    if text == "Retry finished, resuming." {
        return Some("Pi 重试成功，正在继续生成。".into());
    }
    if let Some(reason) = text.strip_prefix("Retrying...") {
        return Some(format!("Pi 正在重试…{reason}"));
    }
    if let Some(details) = text.strip_prefix("Retrying (attempt ")
        && let Some((attempt, tail)) = details.split_once(", waiting ")
        && let Some((seconds, reason)) = tail.split_once("s)...")
        && let Some((index, total)) = attempt.split_once('/')
        && [index, total, seconds]
            .iter()
            .all(|s| s.parse::<u32>().is_ok())
    {
        return Some(format!(
            "Pi 正在重试 {attempt}，等待 {seconds} 秒。{reason}"
        ));
    }
    None
}

impl Link {
    fn pi_branch_changed(&mut self, state: &Shared) {
        self.discard_after_turn = true;
        self.pi_baseline = None;
        self.previous_cost = None;
        update(state, |view| {
            view.pi_branch_changed = true;
            view.context_usage = None;
            view.session_title = None;
            // These counters may belong to two different native Pi sessions.
            view.turn_usage = None;
        });
    }

    /// A Pi extension can replace the underlying session without changing the
    /// ACP session ID. Never bind a new ID based on a report or assistant text.
    pub(super) async fn verify_pi_turn(
        &mut self,
        program: &Program,
        state: &Shared,
        before: Option<&Report>,
        local: Vec<Output>,
        advertised: bool,
        command: Option<&str>,
    ) {
        let reports = before.zip(self.pi_baseline.as_ref());
        if reports.is_some_and(|(old, new)| {
            old.session
                .as_ref()
                .zip(new.session.as_ref())
                .is_some_and(|(a, b)| a != b)
        }) {
            self.pi_branch_changed(state);
            return;
        }
        let same_session =
            reports.is_some_and(|(old, new)| old.session.is_some() && old.session == new.session);
        let native = {
            let guard = state.lock().unwrap();
            let view = &guard.view;
            let title_changed =
                !local.is_empty() && view.session_title.is_some() && command != Some("name");
            let local_dialog = view
                .turn_cursor
                .as_ref()
                .is_some_and(|c| c.pi_local_command);
            if view.pi_compacted || !(title_changed || (advertised && !local_dialog)) {
                return;
            }
            let Some(native) = guard.bound.clone() else {
                return;
            };
            native
        };
        // navigateTree keeps the same ID and its counters include abandoned
        // branches. Verify possible changes with a separate read-only ACP load.
        let replay = timeout(Duration::from_secs(8), read(program, &native, false)).await;
        let Ok(Ok(replay)) = replay else {
            // A cold send will reconcile again before it can submit anything.
            self.discard_after_turn = true;
            self.pi_baseline = None;
            return;
        };
        let count_prompts = |blocks: &[Output]| {
            blocks
                .iter()
                .filter(|b| matches!(b, Output::Prompt { .. }))
                .count()
        };
        let prior_count = count_prompts(&local);
        match history::reconcile_for_provider(Provider::Pi, local, replay.blocks) {
            Err(HistoryError::PiBranchChanged) => self.pi_branch_changed(state),
            Err(_) => {
                self.discard_after_turn = true;
                self.pi_baseline = None;
            }
            Ok(merged)
                if advertised && same_session && count_prompts(&merged) == prior_count + 1 =>
            {
                // Templates, skills and extensions can expand the submitted
                // command. Only bind the one new user message when the entire
                // prefix reconciled and the fresh assistant reply also agrees.
                let Some(index) = merged
                    .iter()
                    .rposition(|b| matches!(b, Output::Prompt { .. }))
                else {
                    return;
                };
                let Output::Prompt { text, .. } = &merged[index] else {
                    return;
                };
                let answer = |blocks: &[Output]| {
                    blocks
                        .iter()
                        .filter_map(|b| match b {
                            Output::Text { text } => Some(text.as_str()),
                            _ => None,
                        })
                        .collect::<String>()
                };
                let replayed = answer(&merged[index + 1..]);
                update(state, |view| {
                    if !replayed.is_empty()
                        && replayed == answer(&view.blocks)
                        && !view
                            .blocks
                            .iter()
                            .any(|b| matches!(b, Output::Prompt { .. }))
                    {
                        view.turn_cursor.get_or_insert_default().pi_replay_digest =
                            Some(replay_digest(text));
                    }
                });
            }
            Ok(_) => {}
        }
    }
}
