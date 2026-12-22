use base64::prelude::{BASE64_STANDARD, Engine as _};
use serde_json::{Value, json};
use std::{env, os::unix::fs::PermissionsExt, path::PathBuf};
use tokio::{fs, io::AsyncReadExt};
use url::Url;

pub fn find_binary(binary: &str) -> Option<PathBuf> {
    let path = env::var_os("PATH").unwrap_or_default();
    let mut dirs: Vec<_> = env::split_paths(&path).collect();
    if let Some(home) = env::var_os("HOME") {
        let home = PathBuf::from(home);
        dirs.push(home.join(".local/bin"));
        dirs.push(home.join(".npm-global/bin"));
        dirs.push(home.join(".local/share/sololab/bin"));
    }
    dirs.extend([
        PathBuf::from("/opt/homebrew/bin"),
        PathBuf::from("/usr/local/bin"),
    ]);
    dirs.into_iter()
        .filter(|dir| dir.is_absolute())
        .map(|dir| dir.join(binary))
        .find(|p| {
            p.metadata()
                .is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
        })
}

// Leave room for base64 expansion, embedded text and JSON within the 8 MiB ACP frame.
const IMAGE_BUDGET: u64 = 5 * 1024 * 1024;
const TEXT_BUDGET: u64 = 256 * 1024;

pub async fn prepare(text: String, files: Vec<String>) -> Result<Vec<Value>, String> {
    let mut prompt = Vec::new();
    if !text.trim().is_empty() {
        prompt.push(json!({"type":"text","text":text}));
    }
    let mut images_left = IMAGE_BUDGET;
    let mut text_left = TEXT_BUDGET;
    for path in files {
        let path = PathBuf::from(path);
        let uri = Url::from_file_path(&path).map_err(|_| "附件路径无效。")?;
        let name = path.file_name().ok_or("附件路径无效。")?.to_string_lossy();
        // .ts also denotes MPEG transport streams. Preserve UTF-8 TypeScript source files.
        let mime = match mime_guess::from_path(&path).first_raw() {
            Some("video/vnd.dlna.mpeg-tts") => None,
            other => other,
        };
        let file = fs::OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_NONBLOCK)
            .open(&path)
            .await
            .map_err(|e| format!("无法打开附件「{name}」：{e}"))?;
        let meta = file
            .metadata()
            .await
            .map_err(|e| format!("无法读取「{name}」：{e}"))?;
        if !meta.is_file() {
            return Err(format!("「{name}」不是普通文件，请选择单个文件。"));
        }
        let size = meta.len();
        let is_image = mime.is_some_and(|m| m.starts_with("image/"));
        if is_image && size == 0 {
            return Err(format!("无法附加「{name}」。图片不能为空。"));
        }

        // Files over the remaining inline budget use the same local link as videos.
        let limit = if is_image { images_left } else { text_left };
        let binary = mime.is_some_and(|m| {
            m.starts_with("video/") || m.starts_with("audio/") || m == "application/pdf"
        });
        if !binary && size <= limit {
            let mut data = Vec::new();
            file.take(limit + 1)
                .read_to_end(&mut data)
                .await
                .map_err(|e| format!("无法读取附件「{name}」：{e}"))?;
            if data.len() as u64 != size {
                return Err(format!("附件「{name}」已变更，请重新发送。"));
            }
            if is_image {
                images_left -= size;
                prompt.push(json!({"type":"image","uri":uri.as_str(),"mimeType":mime,
                    "data":BASE64_STANDARD.encode(data)}));
                continue;
            }
            if !data.contains(&0)
                && let Ok(text) = String::from_utf8(data)
            {
                text_left -= size;
                prompt.push(json!({"type":"resource","resource":{"uri":uri.as_str(),
                    "mimeType":mime.unwrap_or("text/plain"),"text":text}}));
                continue;
            }
        }
        prompt.push(
            json!({"type":"resource_link","uri":uri.as_str(),"name":name,
            "mimeType":mime.unwrap_or("application/octet-stream"),"size":size}),
        );
    }
    Ok(prompt)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn mixed_attachments_keep_order_and_use_bounded_content() {
        let root = env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        fs::create_dir(&root).await.unwrap();
        let paths = ["截图.PNG", "clip 1.mov", "notes.txt", "file.bin", "big.txt"]
            .map(|name| root.join(name).to_str().unwrap().to_owned());
        fs::write(&paths[0], b"\x89PNG\r\n\x1a\n").await.unwrap();
        fs::File::create(&paths[1])
            .await
            .unwrap()
            .set_len(1024 * 1024 * 1024)
            .await
            .unwrap();
        fs::write(&paths[2], "hello").await.unwrap();
        fs::write(&paths[3], [0xff]).await.unwrap();
        fs::write(&paths[4], vec![b'a'; TEXT_BUDGET as usize])
            .await
            .unwrap();
        let blocks = prepare("read".into(), paths.to_vec()).await.unwrap();
        assert_eq!(blocks[0]["text"], "read");
        assert_eq!(blocks[1]["type"], "image");
        assert_eq!(blocks[1]["mimeType"], "image/png");
        assert_eq!(blocks[1]["data"], "iVBORw0KGgo=");
        assert_eq!(blocks[2]["type"], "resource_link");
        assert_eq!(blocks[2]["mimeType"], "video/quicktime");
        assert_eq!(blocks[2]["size"], 1024 * 1024 * 1024);
        assert!(blocks[2]["uri"].as_str().unwrap().ends_with("clip%201.mov"));
        assert_eq!(blocks[3]["resource"]["text"], "hello");
        assert_eq!(blocks[4]["type"], "resource_link");
        assert_eq!(blocks[5]["type"], "resource_link");
        let only = prepare(String::new(), vec![paths[0].clone()])
            .await
            .unwrap();
        assert_eq!(only, blocks[1..2]);
        fs::remove_dir_all(root).await.unwrap();
    }

    #[tokio::test]
    async fn images_over_the_remaining_budget_are_linked_without_consuming_it() {
        let root = env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        fs::create_dir(&root).await.unwrap();
        let paths = ["large photo.jpg", "exact.png", "extra.webp"]
            .map(|name| root.join(name).to_str().unwrap().to_owned());
        for (path, size) in paths.iter().zip([IMAGE_BUDGET + 1, IMAGE_BUDGET, 1]) {
            fs::File::create(path)
                .await
                .unwrap()
                .set_len(size)
                .await
                .unwrap();
        }
        let blocks = prepare(String::new(), paths.to_vec()).await.unwrap();
        assert_eq!(blocks.len(), 3);
        assert_eq!(
            blocks[0],
            json!({
                "type": "resource_link",
                "uri": Url::from_file_path(&paths[0]).unwrap().as_str(),
                "name": "large photo.jpg",
                "mimeType": "image/jpeg",
                "size": IMAGE_BUDGET + 1
            })
        );
        assert_eq!(blocks[1]["type"], "image");
        assert_eq!(blocks[2]["type"], "resource_link");
        assert_eq!(blocks[2]["name"], "extra.webp");
        assert!(blocks[2].get("data").is_none());
        fs::remove_dir_all(root).await.unwrap();
    }

    #[tokio::test]
    async fn invalid_attachments_never_reach_the_agent() {
        let root = env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        fs::create_dir(&root).await.unwrap();
        let file = root.join("large.jpg").to_str().unwrap().to_owned();
        assert!(prepare("read".into(), vec![file.clone()]).await.is_err());
        assert!(
            prepare("read".into(), vec![root.to_str().unwrap().into()])
                .await
                .is_err()
        );
        fs::write(&file, []).await.unwrap();
        assert!(
            prepare("read".into(), vec![file])
                .await
                .unwrap_err()
                .contains("图片不能为空")
        );
        fs::remove_dir_all(root).await.unwrap();
    }
}
