// Pi ACP-specific translation. Never read adapter state or re-open files to match replay.
use super::*;
use crate::{Engine, PromptCursor};
use base64::prelude::{BASE64_STANDARD, Engine as _};
use sha2::{Digest, Sha256};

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
