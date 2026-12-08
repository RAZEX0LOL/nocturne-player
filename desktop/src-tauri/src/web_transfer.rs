use super::{downloads_folder, error, file_stem_for};
use futures_util::StreamExt;
use reqwest::{header, Client, Response, StatusCode};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};
use tauri::AppHandle;
use tokio::io::AsyncWriteExt;

#[derive(Default, Deserialize, Serialize)]
struct Checkpoint {
    validator: Option<String>,
    total: Option<u64>,
    mime: String,
}

#[derive(Serialize)]
pub struct Progress {
    received: u64,
    total: Option<u64>,
    resumable: bool,
}

fn validator(response: &Response) -> Option<String> {
    let get = |key| response.headers().get(key)?.to_str().ok();
    get(header::ETAG)
        .filter(|tag| tag.starts_with('"') && tag.ends_with('"'))
        .or_else(|| get(header::LAST_MODIFIED))
        .map(str::to_owned)
}

fn checkpoint(folder: &Path) -> Option<Checkpoint> {
    serde_json::from_slice(&fs::read(folder.join("state")).ok()?).ok()
}

fn range_total(value: &str, offset: u64) -> Option<u64> {
    let (interval, total) = value.strip_prefix("bytes ")?.split_once('/')?;
    let (start, end) = interval.split_once('-')?;
    let total: u64 = total.parse().ok()?;
    (start.parse::<u64>().ok()? == offset
        && end.parse::<u64>().ok()?.checked_add(1)? == total
        && total > offset)
        .then_some(total)
}

fn area(folder: &Path, id: &str) -> PathBuf {
    folder.join(".web-partials").join(file_stem_for(id))
}
fn read_progress(path: &Path) -> Option<Progress> {
    let state = checkpoint(path)?;
    Some(Progress {
        received: fs::metadata(path.join("audio.part")).ok()?.len(),
        total: state.total,
        resumable: state.validator.is_some(),
    })
}

#[tauri::command]
pub fn web_transfer_progress(
    app: AppHandle,
    ids: Vec<String>,
) -> Result<HashMap<String, Progress>, String> {
    let folder = downloads_folder(&app, "device-web-tracks")?;
    Ok(ids
        .into_iter()
        .filter_map(|id| Some((id.clone(), read_progress(&area(&folder, &id))?)))
        .collect())
}

pub fn forget(folder: &Path, id: &str) {
    let _ = fs::remove_dir_all(area(folder, id));
}

// Ключ удерживается до фиксации готового файла. Два окна не должны писать один кусок одновременно.
static ACTIVE: OnceLock<Mutex<HashSet<PathBuf>>> = OnceLock::new();
pub struct TransferGuard(PathBuf);
impl TransferGuard {
    pub fn acquire(folder: &Path, id: &str) -> Result<Self, String> {
        let path = area(folder, id);
        if !ACTIVE
            .get_or_init(Default::default)
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .insert(path.clone())
        {
            return Err("download_in_progress".into());
        }
        Ok(Self(path))
    }
}
impl Drop for TransferGuard {
    fn drop(&mut self) {
        ACTIVE
            .get()
            .unwrap()
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .remove(&self.0);
    }
}

pub async fn fetch(
    folder: &Path,
    url: &str,
    id: &str,
) -> Result<(tempfile::TempPath, String, u64), String> {
    let dir = area(folder, id);
    tokio::fs::create_dir_all(&dir)
        .await
        .map_err(|_| "download_storage")?;
    let partial = dir.join("audio.part");
    let mut previous = checkpoint(&dir).unwrap_or_default();
    let mut offset = tokio::fs::metadata(&partial)
        .await
        .map(|m| m.len())
        .unwrap_or_default();
    let client = Client::new();
    for _ in 0..2 {
        let mut request = client.get(url).header(header::ACCEPT_ENCODING, "identity");
        let resume = previous.validator.as_ref().filter(|_| offset > 0);
        if let Some(tag) = resume {
            request = request
                .header(header::RANGE, format!("bytes={offset}-"))
                .header(header::IF_RANGE, tag);
        }
        let response = request
            .send()
            .await
            .map_err(|e| error("загрузка", e.without_url()))?;
        let status = response.status();
        if matches!(status.as_u16(), 401 | 403 | 404 | 410) {
            return Err("web_link_expired".into());
        }
        let tag = validator(&response);
        let mut mime = response
            .headers()
            .get(header::CONTENT_TYPE)
            .and_then(|v| v.to_str().ok())
            .unwrap_or("")
            .to_ascii_lowercase();
        if mime.starts_with("text/") || mime.contains("json") {
            return Err("web_not_audio".into());
        }
        let total = if status == StatusCode::OK {
            offset = 0;
            response.content_length()
        } else if status == StatusCode::PARTIAL_CONTENT
            || status == StatusCode::RANGE_NOT_SATISFIABLE
        {
            let got = response
                .headers()
                .get(header::CONTENT_RANGE)
                .and_then(|v| v.to_str().ok())
                .and_then(|s| range_total(s, offset));
            let valid = status == StatusCode::PARTIAL_CONTENT
                && resume.is_some()
                && got.is_some()
                && previous.validator == tag
                && previous.total.map_or(true, |t| Some(t) == got)
                && response
                    .content_length()
                    .map_or(true, |n| n.checked_add(offset) == got);
            if !valid {
                previous = Checkpoint::default();
                offset = 0;
                continue;
            }
            if mime.is_empty() {
                mime = previous.mime.clone();
            }
            got
        } else {
            return Err(format!("сервер ответил {status}"));
        };
        // При ответе 200 сначала обнуляем старые байты. Даже при аварии их нельзя принять за новую версию.
        let mut file = tokio::fs::OpenOptions::new()
            .create(true)
            .write(true)
            .truncate(offset == 0)
            .append(offset > 0)
            .open(&partial)
            .await
            .map_err(|_| "download_storage")?;
        let meta = serde_json::to_vec(&Checkpoint {
            validator: tag,
            total,
            mime: mime.clone(),
        })
        .map_err(|_| "download_storage")?;
        let staging = dir.join("state.tmp");
        tokio::fs::write(&staging, meta)
            .await
            .map_err(|_| "download_storage")?;
        tokio::fs::rename(staging, dir.join("state"))
            .await
            .map_err(|_| "download_storage")?;
        let mut body = response.bytes_stream();
        let mut size = offset;
        while let Some(chunk) = body.next().await {
            let bytes = chunk.map_err(|e| error("загрузка", e.without_url()))?;
            size = size
                .checked_add(bytes.len() as u64)
                .ok_or("web_range_invalid")?;
            if total.is_some_and(|n| size > n) {
                return Err("web_range_invalid".into());
            }
            file.write_all(&bytes)
                .await
                .map_err(|_| "download_storage")?;
        }
        file.flush().await.map_err(|_| "download_storage")?;
        drop(file);
        if size == 0 || total.is_some_and(|n| size != n) {
            return Err("web_incomplete".into());
        }
        return Ok((
            tempfile::TempPath::try_from_path(partial).map_err(|_| "download_storage")?,
            mime,
            size,
        ));
    }
    Err("web_range_invalid".into())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{BufRead, BufReader, Write};
    use std::net::TcpListener;

    // Обрыв после сохранённых байтов и HTTP If-Range проверяются через настоящий reqwest / TCP.
    fn serve(listener: TcpListener, expected: &[(&str, bool)]) {
        for &(reply, resume) in expected {
            let (mut socket, _) = listener.accept().unwrap();
            let headers = BufReader::new(&socket)
                .lines()
                .map(Result::unwrap)
                .take_while(|line| !line.is_empty())
                .collect::<Vec<_>>()
                .join("\n")
                .to_lowercase();
            assert_eq!(headers.contains("range: bytes=3-"), resume);
            assert_eq!(headers.contains("if-range: \"v1\""), resume);
            socket.write_all(reply.as_bytes()).unwrap();
        }
    }

    #[test]
    fn range_resume_and_replaced_entity() {
        let start = "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Type: audio/wav\r\nETag: \"v1\"\r\nContent-Length: 6\r\n\r\nabc";
        let resume = "HTTP/1.1 206 Partial Content\r\nConnection: close\r\nContent-Type: audio/wav\r\nETag: \"v1\"\r\nContent-Range: bytes 3-5/6\r\nContent-Length: 3\r\n\r\ndef";
        let changed = "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Type: audio/wav\r\nETag: \"v2\"\r\nContent-Length: 6\r\n\r\nNEWwav";
        for (next, bytes) in [(resume, "abcdef"), (changed, "NEWwav")] {
            let server = TcpListener::bind("127.0.0.1:0").unwrap();
            let url = format!("http://{}/tone.wav", server.local_addr().unwrap());
            let task = std::thread::spawn(move || serve(server, &[(start, false), (next, true)]));
            let folder = tempfile::tempdir().unwrap();
            tauri::async_runtime::block_on(async {
                assert!(fetch(folder.path(), &url, "local:web:test").await.is_err());
                let progress = read_progress(&area(folder.path(), "local:web:test")).unwrap();
                assert_eq!(
                    (progress.received, progress.total, progress.resumable),
                    (3, Some(6), true)
                );
                let (partial, _, size) =
                    fetch(folder.path(), &url, "local:web:test").await.unwrap();
                assert_eq!(size, 6);
                assert_eq!(fs::read_to_string(partial).unwrap(), bytes);
            });
            task.join().unwrap();
        }
    }
}
