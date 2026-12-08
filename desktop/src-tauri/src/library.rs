//! Своя музыка и загрузки — то, что играет без сервера (shared/spec/offline.md).
//!
//! Своя музыка лежит в открытой папке ~/Music/Nocturne, чтобы её можно было пополнять и из
//! проводника. Загрузки с сервера — в данных приложения, каждая рядом со своими метаданными,
//! чтобы библиотека собиралась после перезапуска без обращения к серверу.

#[path = "playlist_package.rs"]
pub mod playlist_package;
#[path = "web_transfer.rs"]
pub mod web_transfer;

use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::{self, BufRead, BufReader};
use std::path::{Path, PathBuf};

use futures_util::StreamExt;
use lofty::prelude::*;
use lofty::probe::Probe;
use serde::Serialize;
use serde_json::Value;
use tauri::{AppHandle, Manager};
use tokio::io::AsyncWriteExt;

const AUDIO_EXTENSIONS: &[&str] = &["mp3", "m4a", "m4b", "aac", "alac", "flac", "wav", "aif", "aiff", "ogg", "opus"];

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LocalTrack {
    /// «local:» и хеш пути внутри папки — как на телефоне.
    id: String,
    path: String,
    title: String,
    artist: Option<String>,
    album: Option<String>,
    album_artist: Option<String>,
    disc: Option<u32>,
    track: Option<u32>,
    duration: Option<f64>,
    cover: Option<String>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LocalLibrary {
    folder: String,
    tracks: Vec<LocalTrack>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Download {
    id: String,
    path: String,
    song: Value,
    /// Обложка, скачанная вместе с треком: без неё офлайн-библиотека выглядит пустыми квадратами.
    cover: Option<String>,
    automatic: bool,
    size: u64,
    measured_duration: Option<f64>,
}

fn error(context: &str, error: impl std::fmt::Display) -> String {
    format!("{context}: {error}")
}

pub fn music_folder(app: &AppHandle) -> Result<PathBuf, String> {
    let base = app.path().audio_dir();
    // Минимальный профиль Linux может обходиться без XDG_MUSIC_DIR.
    #[cfg(target_os = "linux")]
    let (base, fallback) = match base {
        Ok(path) => (Ok(path), false),
        Err(_) => (app.path().home_dir().map(|home| home.join("Music")), true),
    };
    let folder = base.map_err(|e| error("папка музыки", e))?.join("Nocturne");
    fs::create_dir_all(&folder).map_err(|e| error("папка музыки", e))?;
    #[cfg(target_os = "linux")]
    if fallback {
        // При отсутствии $AUDIO разрешаем плееру читать только созданную папку библиотеки.
        app.asset_protocol_scope().allow_directory(&folder, true).map_err(|e| error("доступ к папке музыки", e))?;
    }
    Ok(folder)
}

fn downloads_folder(app: &AppHandle, account: &str) -> Result<PathBuf, String> {
    let folder = app.path().app_local_data_dir().map_err(|e| error("загрузки", e))?.join("downloads").join(stable_hash(account));
    fs::create_dir_all(&folder).map_err(|e| error("загрузки", e))?;
    Ok(folder)
}

fn covers_folder(app: &AppHandle) -> Result<PathBuf, String> {
    let folder = app.path().app_cache_dir().map_err(|e| error("обложки", e))?.join("covers");
    fs::create_dir_all(&folder).map_err(|e| error("обложки", e))?;
    Ok(folder)
}

/// FNV-1a: стабилен между запусками и версиями компилятора, в отличие от стандартного хешера.
fn stable_hash(text: &str) -> String {
    let mut hash: u64 = 0xcbf29ce484222325;
    for byte in text.as_bytes() {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x100000001b3);
    }
    format!("{hash:016x}")
}

fn is_audio(path: &Path) -> bool {
    path.extension()
        .and_then(|ext| ext.to_str())
        .is_some_and(|ext| AUDIO_EXTENSIONS.contains(&ext.to_ascii_lowercase().as_str()))
}

fn audio_files(root: &Path) -> Vec<PathBuf> {
    let mut found = Vec::new();
    let mut stack = vec![root.to_path_buf()];
    while let Some(dir) = stack.pop() {
        let Ok(entries) = fs::read_dir(&dir) else { continue };
        for entry in entries.flatten() {
            let path = entry.path();
            let Ok(kind) = entry.file_type() else { continue };
            if kind.is_dir() {
                stack.push(path);
            } else if kind.is_file() && is_audio(&path) {
                found.push(path);
            }
        }
    }
    found.sort();
    found
}

/// «03 - Название» → (3, «Название»): ведущее число в имени файла — номер трека.
fn split_track_number(name: &str) -> (Option<u32>, String) {
    let digits: String = name.chars().take_while(|c| c.is_ascii_digit()).collect();
    if (1..=3).contains(&digits.len()) {
        let rest = name[digits.len()..].trim_start_matches(|c: char| c.is_whitespace() || c == '.' || c == '-' || c == '_');
        if !rest.is_empty() {
            return (digits.parse().ok(), rest.to_string());
        }
    }
    (None, name.to_string())
}

fn read_track(root: &Path, path: &Path, covers: &Path) -> LocalTrack {
    let relative = path.strip_prefix(root).unwrap_or(path).to_string_lossy().replace('\\', "/");
    let hash = stable_hash(&relative);
    let stem = path.file_stem().map(|s| s.to_string_lossy().to_string()).unwrap_or_default();
    let (number_from_name, title_from_name) = split_track_number(&stem);

    let mut track = LocalTrack {
        id: format!("local:{hash}"),
        path: path.to_string_lossy().to_string(),
        title: title_from_name,
        artist: None,
        album: None,
        album_artist: None,
        disc: None,
        track: number_from_name,
        duration: None,
        cover: None,
    };

    let Ok(tagged) = Probe::open(path).and_then(|probe| probe.read()) else { return track };
    let seconds = tagged.properties().duration().as_secs_f64();
    if seconds > 0.0 {
        track.duration = Some(seconds);
    }
    let Some(tag) = tagged.primary_tag().or_else(|| tagged.first_tag()) else { return track };
    let clean = |value: Option<std::borrow::Cow<'_, str>>| value.map(|v| v.trim().to_string()).filter(|v| !v.is_empty());
    if let Some(title) = clean(tag.title()) {
        track.title = title;
    }
    track.artist = clean(tag.artist()).or(track.artist);
    track.album = clean(tag.album());
    track.album_artist = tag.get_string(&ItemKey::AlbumArtist).map(str::trim).filter(|text| !text.is_empty()).map(str::to_string);
    track.disc = tag.disk();
    track.track = tag.track().or(track.track);

    // Обложку достаём один раз и держим в кеше: читать её из файла на каждый показ дорого.
    if let Some(picture) = tag.pictures().first() {
        let cover = covers.join(format!("{hash}.img"));
        if cover.exists() || fs::write(&cover, picture.data()).is_ok() {
            track.cover = Some(cover.to_string_lossy().to_string());
        }
    }
    track
}

#[tauri::command]
pub async fn local_library(app: AppHandle) -> Result<LocalLibrary, String> {
    let root = music_folder(&app)?;
    let covers = covers_folder(&app)?;
    let legacy = app.path().app_local_data_dir().map_err(|e| error("загрузки", e))?.join("downloads");
    tauri::async_runtime::spawn_blocking(move || {
        let mut tracks: Vec<LocalTrack> = audio_files(&root).iter().map(|path| read_track(&root, path, &covers)).collect();
        // Старые файлы доступны как локальные: неизвестному серверу их приписывать нельзя.
        if legacy.exists() {
            for download in collect_downloads(&legacy).unwrap_or_default() {
                let title = download.song.get("title").and_then(Value::as_str).unwrap_or("Music").to_string();
                tracks.push(LocalTrack { id: format!("local:legacy:{}", stable_hash(&download.path)), path: download.path, title,
                    artist: download.song.get("artist").and_then(Value::as_str).map(str::to_string),
                    album: download.song.get("album").and_then(Value::as_str).map(str::to_string),
                    album_artist: download.song.get("albumArtist").and_then(Value::as_str).map(str::to_string),
                    disc: download.song.get("discNumber").and_then(Value::as_u64).map(|n| n as u32),
                    track: download.song.get("track").and_then(Value::as_u64).map(|n| n as u32),
                    duration: download.measured_duration.or_else(|| download.song.get("duration").and_then(Value::as_f64)), cover: download.cover });
            }
        }
        LocalLibrary { folder: root.to_string_lossy().to_string(), tracks }
    })
    .await
    .map_err(|e| error("сканирование", e))
}

#[derive(Default, Serialize)]
pub struct ImportResult {
    added: usize,
    skipped: usize,
    failed: Vec<String>,
}

fn same_recording(source: &Path, target: &Path) -> io::Result<bool> {
    if fs::metadata(source)?.len() != fs::metadata(target)?.len() { return Ok(false); }
    let mut a = BufReader::new(fs::File::open(source)?);
    let mut b = BufReader::new(fs::File::open(target)?);
    loop {
        let left = a.fill_buf()?;
        let right = b.fill_buf()?;
        let count = left.len().min(right.len());
        if count == 0 { return Ok(left.is_empty() && right.is_empty()); }
        if left[..count] != right[..count] { return Ok(false); }
        a.consume(count);
        b.consume(count);
    }
}

fn copy_recording(source: &Path, target: &Path, root: &Path) -> io::Result<Option<PathBuf>> {
    let parent = target.parent().ok_or(io::ErrorKind::InvalidInput)?;
    // Папка назначения могла быть заменена пользователем на ссылку.
    for ancestor in parent.ancestors().take_while(|p| *p != root) {
        if fs::symlink_metadata(ancestor).is_ok_and(|item| item.is_symlink()) {
            return Err(io::Error::from(io::ErrorKind::InvalidInput));
        }
    }
    fs::create_dir_all(parent)?;
    let stem = target.file_stem().ok_or(io::ErrorKind::InvalidInput)?.to_string_lossy();
    let ext = target.extension().ok_or(io::ErrorKind::InvalidInput)?.to_string_lossy();
    let mut index = 1;
    let mut staged = None;
    loop {
        let candidate = if index == 1 { target.to_path_buf() } else { parent.join(format!("{stem} {index}.{ext}")) };
        match fs::symlink_metadata(&candidate) {
            Ok(item) if item.is_file() && same_recording(source, &candidate)? => return Ok(None),
            Ok(_) => { index += 1; continue; }
            Err(err) if err.kind() == io::ErrorKind::NotFound => {}
            Err(err) => return Err(err),
        }
        let file = match staged.take() {
            Some(file) => file,
            None => {
                let mut file = tempfile::NamedTempFile::new_in(parent)?;
                io::copy(&mut fs::File::open(source)?, &mut file)?;
                file
            }
        };
        match file.persist_noclobber(&candidate) {
            Ok(_) => return Ok(Some(candidate)),
            Err(err) if err.error.kind() == io::ErrorKind::AlreadyExists => staged = Some(err.file),
            Err(err) => return Err(err.error),
        }
    }
}

fn import_music(root: &Path, paths: Vec<String>) -> ImportResult {
    let mut result = ImportResult::default();
    let mut by_size: HashMap<u64, Vec<PathBuf>> = HashMap::new();
    for existing in audio_files(root) {
        if let Ok(meta) = fs::metadata(&existing) { by_size.entry(meta.len()).or_default().push(existing); }
    }
    let mut pending: Vec<_> = paths.into_iter().map(PathBuf::from).filter_map(|path| {
        let name = path.file_name()?.to_owned();
        Some((path, root.join(name)))
    }).collect();
    while let Some((source, target)) = pending.pop() {
        let mut read = || -> io::Result<()> {
            let kind = fs::symlink_metadata(&source)?.file_type();
            if kind.is_symlink() { return Ok(()); }
            if source.canonicalize()?.starts_with(root) {
                if kind.is_file() && is_audio(&source) { result.skipped += 1; }
            } else if kind.is_dir() {
                for entry in fs::read_dir(&source)? {
                    let entry = entry?;
                    pending.push((entry.path(), target.join(entry.file_name())));
                }
            } else if kind.is_file() && is_audio(&source) {
                // При импорте папки после выбора отдельных файлов пути уже различаются.
                let size = fs::metadata(&source)?.len();
                let candidates = by_size.entry(size).or_default();
                if candidates.iter().any(|file| same_recording(&source, file).unwrap_or(false)) {
                    result.skipped += 1;
                } else if let Some(added) = copy_recording(&source, &target, root)? {
                    candidates.push(added);
                    result.added += 1;
                } else {
                    result.skipped += 1;
                }
            }
            Ok(())
        };
        if read().is_err() { result.failed.push(source.to_string_lossy().into_owned()); }
    }
    result
}

static IMPORT: std::sync::Mutex<()> = std::sync::Mutex::new(());

#[tauri::command]
pub async fn import_items(app: AppHandle, paths: Vec<String>) -> Result<ImportResult, String> {
    let root = music_folder(&app)?.canonicalize().map_err(|e| error("папка музыки", e))?;
    tauri::async_runtime::spawn_blocking(move || {
        let _guard = IMPORT.lock().unwrap_or_else(|err| err.into_inner());
        import_music(&root, paths)
    }).await.map_err(|e| error("импорт", e))
}

#[cfg(target_os = "macos")]
fn move_to_mac_trash(path: &Path) -> Result<Option<PathBuf>, String> {
    use objc2_foundation::{NSFileManager, NSString, NSURL};
    let name = path.to_str().ok_or("нечитаемое имя файла")?;
    let source = NSURL::fileURLWithPath(&NSString::from_str(name));
    let mut trashed = None;
    NSFileManager::defaultManager().trashItemAtURL_resultingItemURL_error(&source, Some(&mut trashed))
        .map_err(|err| error("корзина", err))?;
    Ok(trashed.and_then(|url| url.path()).map(|path| PathBuf::from(path.to_string())))
}

#[cfg(target_os = "macos")]
fn trash_files(paths: &[PathBuf]) -> Result<(), String> {
    for path in paths { move_to_mac_trash(path)?; }
    Ok(())
}

#[cfg(not(target_os = "macos"))]
fn trash_files(paths: &[PathBuf]) -> Result<(), String> {
    trash::delete_all(paths).map_err(|err| error("корзина", err))
}

#[tauri::command]
pub fn remove_local(app: AppHandle, path: String) -> Result<(), String> {
    let root = music_folder(&app)?.canonicalize().map_err(|e| error("папка музыки", e))?;
    let target = PathBuf::from(path).canonicalize().map_err(|e| error("файл", e))?;
    if !target.is_file() { return Err("нужен файл".into()); }
    if target.starts_with(&root) && is_audio(&target) {
        return trash_files(&[target]);
    }
    let legacy = app.path().app_local_data_dir().map_err(|e| error("загрузки", e))?.join("downloads");
    if target.parent() != legacy.canonicalize().ok().as_deref() { return Err("файл вне папки музыки".into()); }
    let items = collect_downloads(&legacy)?;
    let item = items.iter().find(|item| Path::new(&item.path) == target).ok_or("неизвестный файл")?;
    let mut files = vec![target.clone(), target.with_extension("json")];
    if let Some(cover) = &item.cover { files.push(PathBuf::from(cover)); }
    trash_files(&files)
}

/// Идентификатор сервера превращаем в безопасное имя файла.
fn file_stem_for(id: &str) -> String {
    let label: String = id.chars().take(64).map(|c| if c.is_ascii_alphanumeric() || c == '-' || c == '_' { c } else { '_' }).collect();
    format!("{}-{label}", stable_hash(id))
}

fn extension_for(content_type: &str) -> &'static str {
    match content_type.split(';').next().unwrap_or("").trim() {
        "audio/mpeg" | "audio/mp3" => "mp3",
        "audio/flac" | "audio/x-flac" => "flac",
        "audio/mp4" | "audio/m4a" | "audio/x-m4a" | "audio/aac" => "m4a",
        "audio/wav" | "audio/x-wav" | "audio/wave" | "audio/vnd.wave" => "wav",
        "audio/ogg" | "application/ogg" => "ogg",
        "audio/opus" => "opus",
        _ => "audio",
    }
}

/// Скачивает трек с сервера во временный файл и переносит на место, только когда он дошёл целиком:
/// оборванная загрузка не должна выглядеть как готовая.
#[tauri::command]
pub async fn download_track(
    app: AppHandle,
    url: String,
    id: String,
    account: String,
    song: Value,
    automatic: Option<bool>,
    limit_bytes: Option<u64>,
    cover_url: Option<String>,
) -> Result<Download, String> {
    if account.is_empty() { return Err("не указан владелец загрузки".into()); }
    let folder = downloads_folder(&app, &account)?;
    if account == "device-web-tracks" && id.starts_with("local:web:") {
        let _guard = web_transfer::TransferGuard::acquire(&folder,&id)?;
        let (partial, mime, size) = web_transfer::fetch(&folder,&url,&id).await?;
        let result = finish_download(&folder, id.clone(), song, false, None, partial, mime, size).await;
        web_transfer::forget(&folder,&id);
        return result;
    }
    store_audio_download(&folder, &url, id, song, automatic.unwrap_or(false), limit_bytes, cover_url).await
}

async fn store_audio_download(
    folder: &Path, url: &str, id: String, mut song: Value, automatic: bool,
    limit_bytes: Option<u64>, cover_url: Option<String>,
) -> Result<Download, String> {
    if automatic && !crate::network::unmetered() { return Err("ожидание неограниченной сети".into()); }
    if let Some(meta) = song.as_object_mut() { meta.insert("_nocturneAutomatic".into(), Value::Bool(automatic)); }
    let response = reqwest::get(url).await.map_err(|e| error("загрузка", e.without_url()))?;
    if response.status() != reqwest::StatusCode::OK {
        return Err(format!("сервер ответил {}", response.status()));
    }
    let content_type = response
        .headers()
        .get(reqwest::header::CONTENT_TYPE)
        .and_then(|value| value.to_str().ok())
        .unwrap_or("")
        .to_string();
    if response.content_length().zip(limit_bytes).is_some_and(|(size, limit)| size > limit) {
        return Err("download_limit".into());
    }
    let expected_size = response.content_length();
    if content_type.starts_with("text/") || content_type.contains("json") {
        return Err("сервер вернул не аудиофайл".into());
    }
    // Обрыв сети или ошибка записи не оставляют частично скачанный трек на диске.
    let (temporary, partial) = tempfile::Builder::new().suffix(".part").tempfile_in(folder)
        .map_err(|e| error("файл", e))?.into_parts();
    let mut file = tokio::fs::File::from_std(temporary);
    let mut body = response.bytes_stream();
    let mut size = 0u64;
    while let Some(chunk) = body.next().await {
        let chunk = chunk.map_err(|e| error("загрузка", e.without_url()))?;
        if automatic && !crate::network::unmetered() {
            drop(file); let _ = tokio::fs::remove_file(&partial).await;
            return Err("download_metered".into());
        }
        size += chunk.len() as u64;
        if limit_bytes.is_some_and(|limit| size > limit) {
            drop(file);
            let _ = tokio::fs::remove_file(&partial).await;
            return Err("download_limit".into());
        }
        file.write_all(&chunk).await.map_err(|e| error("запись", e))?;
    }
    file.flush().await.map_err(|e| error("запись", e))?;
    drop(file);

    if size == 0 || expected_size.is_some_and(|expected| expected != size) {
        let _ = tokio::fs::remove_file(&partial).await;
        return Err("получен неполный аудиофайл".into());
    }
    finish_download(folder,id,song,automatic,cover_url,partial,content_type,size).await
}

async fn finish_download(folder: &Path, id: String, mut song: Value, automatic: bool, cover_url: Option<String>,
    partial: tempfile::TempPath, content_type: String, size: u64) -> Result<Download,String> {
    let stem = file_stem_for(&id);
    let Some(seconds) = audio_duration(&partial) else {
        let _ = tokio::fs::remove_file(&partial).await;
        return Err("не удалось прочитать аудиофайл".into());
    };
    if let Some(stamp) = audio_stamp(&partial) {
        song["_nocturneMeasurement"] = serde_json::json!({"file": stamp, "seconds": seconds});
    }
    let target = folder.join(format!("{stem}.{}", extension_for(&content_type)));
    let meta = serde_json::to_vec(&song).map_err(|e| error("метаданные", e))?;
    let meta_partial = folder.join(format!("{stem}.json.part"));
    tokio::fs::write(&meta_partial, meta).await.map_err(|e| error("метаданные", e))?;
    tokio::fs::rename(&meta_partial, folder.join(format!("{stem}.json"))).await.map_err(|e| error("метаданные", e))?;
    tokio::fs::rename(&partial, &target).await.map_err(|e| error("файл", e))?;
    // После смены формата старая копия не должна случайно выбираться при сканировании.
    if let Ok(mut entries) = tokio::fs::read_dir(&folder).await {
        while let Ok(Some(entry)) = entries.next_entry().await {
            let path = entry.path();
            if path != target && path.file_stem().is_some_and(|value| value == stem.as_str())
                && path.extension().is_some_and(|value| value != "json" && value != "part" && value != "cover") {
                let _ = tokio::fs::remove_file(path).await;
            }
        }
    }
    // Обложку кладём рядом: без сети серверный адрес не откроется, а файл — откроется.
    let cover = match cover_url {
        Some(address) => save_cover(&folder.join(format!("{stem}.cover")), &address).await,
        None => None,
    };
    Ok(Download { id, path: target.to_string_lossy().to_string(), song, cover, automatic, size, measured_duration: Some(seconds) })
}

/// Обложка — украшение: не дошла, и ничего страшного, трек всё равно скачан.
async fn save_cover(target: &Path, url: &str) -> Option<String> {
    let response = reqwest::get(url).await.ok()?;
    if !response.status().is_success() {
        return None;
    }
    let bytes = response.bytes().await.ok()?;
    tokio::fs::write(target, &bytes).await.ok()?;
    Some(target.to_string_lossy().to_string())
}

#[tauri::command]
pub fn downloads(app: AppHandle, account: String) -> Result<Vec<Download>, String> {
    collect_downloads(&downloads_folder(&app, &account)?)
}

fn audio_duration(path: &Path) -> Option<f64> {
    let audio = Probe::open(path).ok()?.guess_file_type().ok()?.read().ok()?;
    let seconds = audio.properties().duration().as_secs_f64();
    (seconds > 0.0).then_some(seconds)
}

fn audio_stamp(path: &Path) -> Option<String> {
    let meta = fs::metadata(path).ok()?;
    let modified = meta.modified().ok()?.duration_since(std::time::UNIX_EPOCH).ok()?;
    Some(format!("{}:{}", meta.len(), modified.as_nanos()))
}

fn collect_downloads(folder: &Path) -> Result<Vec<Download>, String> {
    // Чтение списка не удаляет .part: в этот момент другой запрос может писать файл.
    let mut result = Vec::new();
    let entries = fs::read_dir(folder).map_err(|e| error("загрузки", e))?;
    let files: Vec<PathBuf> = entries.flatten().map(|entry| entry.path()).collect();
    let audio: HashSet<&PathBuf> =
        files.iter().filter(|p| p.extension().is_some_and(|e| e != "json" && e != "part" && e != "cover")).collect();
    for meta in files.iter().filter(|p| p.extension().is_some_and(|e| e == "json")) {
        let Ok(text) = fs::read_to_string(meta) else { continue };
        let Ok(song) = serde_json::from_str::<Value>(&text) else { continue };
        let Some(id) = song.get("id").and_then(Value::as_str).map(str::to_string) else { continue };
        let stem = meta.file_stem().map(|s| s.to_string_lossy().to_string()).unwrap_or_default();
        // Без аудиофайла метаданные бесполезны — такую загрузку считаем несостоявшейся.
        let Some(path) = audio.iter().find(|p| p.file_stem().is_some_and(|s| s.to_string_lossy() == stem)) else { continue };
        let cover = folder.join(format!("{stem}.cover"));
        let cover = cover.exists().then(|| cover.to_string_lossy().to_string());
        let automatic = song.get("_nocturneAutomatic").and_then(Value::as_bool).unwrap_or(false);
        let size = fs::metadata(path).map(|meta| meta.len()).unwrap_or(0);
        let measured_duration = song.get("_nocturneMeasurement").and_then(|saved| {
            let stamp = audio_stamp(path)?;
            (saved["file"].as_str()? == stamp).then(|| saved["seconds"].as_f64()).flatten()
        }).filter(|value| value.is_finite() && *value > 0.).or_else(|| audio_duration(path));
        result.push(Download { id, path: path.to_string_lossy().to_string(), song, cover, automatic, size, measured_duration });
    }
    Ok(result)
}

#[tauri::command]
pub fn remove_download(app: AppHandle, id: String, account: String) -> Result<(), String> {
    let folder = downloads_folder(&app, &account)?;
    if account == "device-web-tracks" {
        let _guard = web_transfer::TransferGuard::acquire(&folder,&id)?;
        web_transfer::forget(&folder,&id);
        return remove_files_of(&folder, &file_stem_for(&id));
    }
    remove_files_of(&folder, &file_stem_for(&id))
}

/// Удаляет трек, его метаданные и обложку. На Windows файл, который сейчас открыт (играет или
/// заранее загружен как следующий), удалить нельзя — об этом надо сказать, а не делать вид, что
/// получилось: иначе загрузка «вернётся» после перезапуска. Аудио удаляется первым, чтобы при
/// отказе метаданные остались на месте и загрузка не превратилась в огрызок.
fn remove_files_of(folder: &Path, stem: &str) -> Result<(), String> {
    let mut files: Vec<PathBuf> = fs::read_dir(folder)
        .map_err(|e| error("загрузки", e))?
        .flatten()
        .map(|entry| entry.path())
        .filter(|path| path.file_stem().is_some_and(|s| s.to_string_lossy() == stem))
        .collect();
    files.sort_by_key(|path| path.extension().is_some_and(|e| e == "json" || e == "cover"));
    for path in files {
        fs::remove_file(&path).map_err(|e| error("удаление", e))?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(target_os = "macos")]
    #[test]
    #[ignore = "проверяет системную корзину на двух временных файлах"]
    fn mac_trash_restores_both_selected_files() {
        let dir = tempfile::tempdir().unwrap();
        let mut files = Vec::new();
        for name in ["first.wav", "second.wav"] {
            let path = dir.path().join(name);
            fs::write(&path, name).unwrap();
            let trashed = move_to_mac_trash(&path).unwrap().expect("системный путь в корзине");
            assert!(!path.exists());
            files.push((name, path, trashed));
        }
        for (name, path, trashed) in files {
            fs::rename(&trashed, &path).unwrap();
            assert_eq!(fs::read_to_string(path).unwrap(), name);
        }
    }

    #[test]
    fn import_repeats_only_new_recordings_and_preserves_name_collisions() {
        let area = tempfile::tempdir().unwrap();
        let root = area.path().join("library");
        let source = area.path().join("source");
        fs::create_dir(&root).unwrap();
        fs::create_dir(&source).unwrap();
        fs::write(source.join("A.mp3"), b"first").unwrap();
        let first = || import_music(&root, vec![source.to_string_lossy().into_owned()]);
        assert_eq!(first().added, 1);
        fs::write(source.join("B.mp3"), b"new").unwrap();
        let second = first();
        assert_eq!((second.added, second.skipped), (1, 1));
        fs::write(source.join("A.mp3"), b"other").unwrap();
        assert_eq!(first().added, 1);
        assert_eq!(first().skipped, 2);
        assert_eq!(fs::read(root.join("source/A.mp3")).unwrap(), b"first");
        assert_eq!(fs::read(root.join("source/A 2.mp3")).unwrap(), b"other");
        let renamed = area.path().join("renamed.mp3");
        fs::copy(source.join("B.mp3"), &renamed).unwrap();
        let repeated = import_music(&root, vec![renamed.to_string_lossy().into_owned()]);
        assert_eq!((repeated.added, repeated.skipped), (0, 1));
        let missing = source.join("missing.mp3").to_string_lossy().into_owned();
        assert_eq!(import_music(&root, vec![missing.clone()]).failed, [missing]);
    }

    #[test]
    fn track_number_comes_from_the_file_name() {
        assert_eq!(split_track_number("03 - Title"), (Some(3), "Title".into()));
        assert_eq!(split_track_number("12. Song"), (Some(12), "Song".into()));
        assert_eq!(split_track_number("7_Name"), (Some(7), "Name".into()));
        assert_eq!(split_track_number("1999"), (None, "1999".into()));
        assert_eq!(split_track_number("2024 Year Of"), (None, "2024 Year Of".into()));
        assert_eq!(split_track_number("Plain"), (None, "Plain".into()));
    }

    fn write_wav(path: &Path, seconds: u32) {
        let sample_rate = 8000_u32;
        let samples = seconds * sample_rate;
        let mut data = Vec::new();
        data.extend_from_slice(b"RIFF");
        data.extend_from_slice(&(samples + 36).to_le_bytes());
        data.extend_from_slice(b"WAVEfmt ");
        data.extend_from_slice(&16_u32.to_le_bytes());
        data.extend_from_slice(&1_u16.to_le_bytes());
        data.extend_from_slice(&1_u16.to_le_bytes());
        data.extend_from_slice(&sample_rate.to_le_bytes());
        data.extend_from_slice(&sample_rate.to_le_bytes());
        data.extend_from_slice(&1_u16.to_le_bytes());
        data.extend_from_slice(&8_u16.to_le_bytes());
        data.extend_from_slice(b"data");
        data.extend_from_slice(&samples.to_le_bytes());
        data.resize(44 + samples as usize, 128);
        fs::write(path, data).unwrap();
    }

    #[test]
    fn imported_folder_is_not_an_album_tag() {
        let area = tempfile::tempdir().unwrap();
        let folder = area.path().join("Folder name");
        fs::create_dir(&folder).unwrap();
        let file = folder.join("01 - Recording.wav");
        write_wav(&file, 1);
        let read = || read_track(area.path(), &file, area.path());
        let original = read();
        assert_eq!(original.album, None);
        assert_eq!(original.title, "Recording");
        let mut tag = lofty::tag::Tag::new(lofty::tag::TagType::RiffInfo);
        tag.set_album("Tagged album".to_owned());
        tag.save_to_path(&file, lofty::config::WriteOptions::default()).unwrap();
        let tagged = read();
        assert_eq!(tagged.album.as_deref(), Some("Tagged album"));
        assert_eq!(tagged.id, original.id);
    }

    #[test]
    fn direct_download_rejects_disguised_html_and_can_retry_with_audio() {
        use std::io::Write;
        let source = tempfile::tempdir().unwrap();
        let target = tempfile::tempdir().unwrap();
        let wav = source.path().join("tone.wav");
        write_wav(&wav, 2);
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/protected?fixture=audio", listener.local_addr().unwrap());
        let server = std::thread::spawn(move || {
            for body in [b"<!doctype html><title>sign in</title>".to_vec(), fs::read(wav).unwrap()] {
                let (mut client, _) = listener.accept().unwrap();
                let mut reader = BufReader::new(&client);
                loop {
                    let mut line = String::new();
                    if reader.read_line(&mut line).unwrap() == 0 || line == "\r\n" { break; }
                }
                write!(client, "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len()).unwrap();
                client.write_all(&body).unwrap();
            }
        });
        let id = "local:web:fixture";
        let save = || store_audio_download(target.path(), &url, id.into(), serde_json::json!({"id":id,"title":"tone"}), false, None, None);
        assert!(tauri::async_runtime::block_on(save()).is_err());
        assert_eq!(fs::read_dir(target.path()).unwrap().count(), 0);
        let saved = tauri::async_runtime::block_on(save()).unwrap();
        assert_eq!(saved.measured_duration, Some(2.0));
        let restored = collect_downloads(target.path()).unwrap();
        assert_eq!(restored.len(), 1);
        assert_eq!(restored[0].id, id);
        assert_eq!(restored[0].measured_duration, Some(2.0));
        assert!(!fs::read_to_string(target.path().join(format!("{}.json", file_stem_for(id)))).unwrap().contains("protected"));
        server.join().unwrap();
    }

    #[test]
    fn downloaded_wav_duration_survives_reload_and_file_replacement() {

        let area = tempfile::tempdir().unwrap();
        let wav = area.path().join("recording.wav");
        let index = area.path().join("recording.json");
        write_wav(&wav, 100);
        fs::write(&index, br#"{"id":"s1","title":"Track","duration":192}"#).unwrap();
        let copy = collect_downloads(area.path()).unwrap().pop().unwrap();
        assert_eq!(copy.measured_duration, Some(100.0));
        assert_eq!(copy.song["duration"], 192);
        let cached = serde_json::json!({"id": "s1", "duration": 192,
            "_nocturneMeasurement": {"file": audio_stamp(&wav), "seconds": 100}});
        fs::write(&index, cached.to_string()).unwrap();
        assert_eq!(collect_downloads(area.path()).unwrap()[0].measured_duration, Some(100.0));
        write_wav(&wav, 60);
        assert_eq!(collect_downloads(area.path()).unwrap()[0].measured_duration, Some(60.0));
        fs::rename(wav, area.path().join("recording.part")).unwrap();
        assert!(collect_downloads(area.path()).unwrap().is_empty());
    }

    #[test]
    fn identifiers_are_stable_and_safe() {
        assert_eq!(stable_hash("Album/01 Song.mp3"), stable_hash("Album/01 Song.mp3"));
        assert_ne!(stable_hash("a.mp3"), stable_hash("b.mp3"));
        assert!(!file_stem_for("al-1/../../etc").contains('/'));
        assert_ne!(file_stem_for("a/b"), file_stem_for("a_b"));
    }

    #[test]
    fn account_folders_and_automatic_metadata_are_independent() {
        let root = std::env::temp_dir().join(format!("nocturne-accounts-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let a = root.join(stable_hash("alice@https://a"));
        let b = root.join(stable_hash("alice@https://b"));
        for (folder, title, automatic) in [(&a, "A", true), (&b, "B", false)] {
            fs::create_dir_all(folder).unwrap();
            fs::write(folder.join("same.mp3"), b"audio").unwrap();
            fs::write(folder.join("same.json"), serde_json::json!({"id":"same", "title":title, "_nocturneAutomatic":automatic}).to_string()).unwrap();
        }
        let left = collect_downloads(&a).unwrap();
        let right = collect_downloads(&b).unwrap();
        assert_eq!(left[0].song["title"], "A");
        assert_eq!(right[0].song["title"], "B");
        assert!(left[0].automatic);
        assert!(!right[0].automatic);
        remove_files_of(&a, "same").unwrap();
        assert_eq!(collect_downloads(&b).unwrap().len(), 1);
        let _ = fs::remove_dir_all(root);
    }

    /// Обложка лежит рядом с треком и не должна сойти за сам трек: расширения у них разные.
    #[test]
    fn a_download_reports_the_cover_next_to_it() {
        let folder = std::env::temp_dir().join(format!("nocturne-downloads-{}", std::process::id()));
        let _ = fs::remove_dir_all(&folder);
        fs::create_dir_all(&folder).unwrap();
        fs::write(folder.join("t1.json"), r#"{"id":"t1","title":"Песня","coverArt":"al-1"}"#).unwrap();
        fs::write(folder.join("t1.mp3"), b"audio").unwrap();
        fs::write(folder.join("t1.cover"), b"image").unwrap();
        fs::write(folder.join("t2.json"), r#"{"id":"t2","title":"Без обложки"}"#).unwrap();
        fs::write(folder.join("t2.mp3"), b"audio").unwrap();
        fs::write(folder.join("t3.part"), "половина").unwrap();

        let mut found = collect_downloads(&folder).unwrap();
        found.sort_by(|a, b| a.id.cmp(&b.id));
        assert_eq!(found.len(), 2);
        assert!(found[0].path.ends_with("t1.mp3"));
        assert!(found[0].cover.as_ref().is_some_and(|cover| cover.ends_with("t1.cover")));
        assert!(found[1].path.ends_with("t2.mp3"));
        assert_eq!(found[1].cover, None);
        assert!(folder.join("t3.part").exists(), "чтение списка не должно удалять файл активной загрузки");
        let _ = fs::remove_dir_all(&folder);
    }

    #[test]
    fn removing_a_download_takes_the_audio_first() {
        let folder = std::env::temp_dir().join(format!("nocturne-remove-{}", std::process::id()));
        let _ = fs::remove_dir_all(&folder);
        fs::create_dir_all(&folder).unwrap();
        for name in ["t1.json", "t1.mp3", "t1.cover", "t10.mp3"] {
            fs::write(folder.join(name), b"x").unwrap();
        }
        remove_files_of(&folder, "t1").unwrap();
        let left: Vec<_> = fs::read_dir(&folder).unwrap().flatten().map(|e| e.file_name()).collect();
        assert_eq!(left, vec![std::ffi::OsString::from("t10.mp3")], "чужая загрузка с похожим именем должна остаться");
        let _ = fs::remove_dir_all(&folder);
    }

    #[test]
    fn content_type_picks_the_extension() {
        assert_eq!(extension_for("audio/mpeg"), "mp3");
        assert_eq!(extension_for("audio/flac; charset=binary"), "flac");
        assert_eq!(extension_for("audio/vnd.wave"), "wav");
    }
}
