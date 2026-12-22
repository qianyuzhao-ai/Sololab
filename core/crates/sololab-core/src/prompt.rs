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

pub async fn prepare(text: String, files: Vec<String>) -> Result<Vec<Value>, String> {
    let mut prompt = vec![json!({"type":"text","text":text})];
    let mut remaining = 256 * 1024;
    for path in files {
        let uri = Url::from_file_path(&path).map_err(|_| "附件路径无效")?;
        let mut file = fs::OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_NONBLOCK)
            .open(path)
            .await
            .map_err(|e| format!("无法打开附件：{e}"))?;
        if !file.metadata().await.is_ok_and(|m| m.is_file()) {
            return Err("请选择普通文本文件。".into());
        }
        let mut data = String::new();
        if (&mut file)
            .take(remaining + 1)
            .read_to_string(&mut data)
            .await
            .is_err()
            || data.len() as u64 > remaining
            || data.contains('\0')
        {
            return Err("请选择总计不超过 256 KiB 的 UTF-8 文本附件。".into());
        }
        remaining -= data.len() as u64;
        prompt.push(json!({"type":"resource","resource":{"uri":uri.as_str(),"mimeType":"text/plain","text":data}}));
    }
    Ok(prompt)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[tokio::test]
    async fn invalid_attachments_never_reach_the_agent() {
        let path = env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        let file = path.to_string_lossy().into_owned();
        fs::write(&path, [0xff]).await.unwrap();
        assert!(prepare("read".into(), vec![file.clone()]).await.is_err());
        fs::write(&path, vec![b'a'; 140 * 1024]).await.unwrap();
        assert!(
            prepare("read".into(), vec![file.clone(), file])
                .await
                .is_err()
        );
        fs::remove_file(path).await.unwrap();
    }
}
