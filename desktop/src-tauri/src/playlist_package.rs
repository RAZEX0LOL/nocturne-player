use super::{audio_duration, audio_files, copy_recording, music_folder, stable_hash};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::{HashMap, HashSet};
use std::fs::{self, File};
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use tauri::AppHandle;
use tauri_plugin_dialog::DialogExt;

const MAGIC: &[u8; 8] = b"NCTPL001";
const MANIFEST_LIMIT: usize = 4 * 1024 * 1024;
const TRACK_LIMIT: usize = 10_000;

#[derive(Serialize, Deserialize)]
struct AudioFile {
    name: String,
    size: u64,
    sha256: String,
}
#[derive(Serialize, Deserialize)]
struct Manifest {
    name: String,
    files: Vec<AudioFile>,
    order: Vec<usize>,
}

#[derive(Serialize)]
pub struct Preview {
    name: String,
    tracks: usize,
}
#[derive(Serialize)]
pub struct Imported {
    name: String,
    ids: Vec<String>,
}

fn invalid() -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, "invalid_playlist_package")
}

fn safe_name(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 255
        && !s.starts_with('.')
        && !s.ends_with(['.', ' '])
        && !s
            .chars()
            .any(|c| c.is_control() || r#"<>:"/\|?*"#.contains(c))
        && !matches!(
            s.split('.')
                .next()
                .unwrap_or("")
                .to_ascii_uppercase()
                .as_str(),
            "CON"
                | "AUX"
                | "PRN"
                | "NUL"
                | "COM1"
                | "COM2"
                | "COM3"
                | "COM4"
                | "COM5"
                | "COM6"
                | "COM7"
                | "COM8"
                | "COM9"
                | "LPT1"
                | "LPT2"
                | "LPT3"
                | "LPT4"
                | "LPT5"
                | "LPT6"
                | "LPT7"
                | "LPT8"
                | "LPT9"
        )
}

fn is_audio(path: &Path) -> bool {
    path.extension()
        .and_then(|ext| ext.to_str())
        .is_some_and(|ext| {
            matches!(
                ext.to_ascii_lowercase().as_str(),
                "mp3" | "m4a" | "m4b" | "aac" | "flac" | "wav" | "aif" | "aiff"
            )
        })
}

impl Manifest {
    fn validate(&self) -> io::Result<()> {
        let hashes: HashSet<_> = self.files.iter().map(|f| f.sha256.as_str()).collect();
        let indices: HashSet<_> = self.order.iter().copied().collect();
        if self.name.trim().is_empty()
            || self.name.chars().any(char::is_control)
            || self.order.is_empty()
            || self.order.len() > TRACK_LIMIT
            || self.files.len() > TRACK_LIMIT
            || self.order.iter().any(|&i| i >= self.files.len())
            || indices.len() != self.files.len()
            || hashes.len() != self.files.len()
            || self.files.iter().any(|f| {
                !safe_name(&f.name)
                    || !is_audio(Path::new(&f.name))
                    || f.size == 0
                    || f.sha256.len() != 64
                    || !f
                        .sha256
                        .bytes()
                        .all(|c| c.is_ascii_digit() || (b'a'..=b'f').contains(&c))
            })
        {
            return Err(invalid());
        }
        Ok(())
    }
}

fn header(reader: &mut File) -> io::Result<Manifest> {
    let mut prefix = [0; 12];
    reader.read_exact(&mut prefix)?;
    let len = u32::from_be_bytes(prefix[8..].try_into().unwrap()) as usize;
    if &prefix[..8] != MAGIC || len == 0 || len > MANIFEST_LIMIT {
        return Err(invalid());
    }
    let mut raw = vec![0; len];
    reader.read_exact(&mut raw)?;
    let manifest: Manifest = serde_json::from_slice(&raw).map_err(|_| invalid())?;
    manifest.validate()?;
    // До создания временных файлов сверяем длину всего контейнера, включая хвост.
    let bytes = manifest
        .files
        .iter()
        .try_fold((12 + len) as u64, |sum, f| sum.checked_add(f.size))
        .ok_or_else(invalid)?;
    if bytes != reader.metadata()?.len() {
        return Err(invalid());
    }
    Ok(manifest)
}

fn copy_hash(mut source: impl Read, mut target: impl Write) -> io::Result<(u64, String)> {
    let mut hash = Sha256::new();
    let mut buf = [0; 64 * 1024];
    let mut count = 0;
    loop {
        let n = source.read(&mut buf)?;
        if n == 0 {
            break;
        }
        target.write_all(&buf[..n])?;
        hash.update(&buf[..n]);
        count += n as u64;
    }
    Ok((count, format!("{:x}", hash.finalize())))
}

fn export_to(root: &Path, name: String, paths: Vec<String>, output: &Path) -> io::Result<()> {
    if paths.is_empty()
        || paths.len() > TRACK_LIMIT
        || !output
            .extension()
            .is_some_and(|ext| ext.eq_ignore_ascii_case("nocturneplaylist"))
    {
        return Err(invalid());
    }
    let root = root.canonicalize()?;
    let mut manifest = Manifest {
        name,
        files: vec![],
        order: vec![],
    };
    let mut sources = Vec::new();
    let mut by_hash = HashMap::new();
    let mut by_path = HashMap::new();
    for supplied in paths {
        let path = PathBuf::from(supplied).canonicalize()?;
        if !path.starts_with(&root) || !is_audio(&path) || !path.is_file() {
            return Err(invalid());
        }
        if let Some(&index) = by_path.get(&path) {
            manifest.order.push(index);
            continue;
        }
        let (size, sha256) = copy_hash(File::open(&path)?, io::sink())?;
        let i = *by_hash.entry(sha256.clone()).or_insert_with(|| {
            sources.push(path.clone());
            let name = path
                .file_name()
                .unwrap_or_default()
                .to_string_lossy()
                .to_string();
            let name = if safe_name(&name) {
                name
            } else {
                format!(
                    "Track-{}.{}",
                    sources.len(),
                    path.extension().unwrap().to_string_lossy()
                )
            };
            manifest.files.push(AudioFile { name, size, sha256 });
            sources.len() - 1
        });
        by_path.insert(path, i);
        manifest.order.push(i);
    }
    manifest.validate()?;
    let raw = serde_json::to_vec(&manifest)?;
    if raw.len() > MANIFEST_LIMIT {
        return Err(invalid());
    }
    let mut tmp = tempfile::NamedTempFile::new_in(output.parent().ok_or_else(invalid)?)?;
    tmp.write_all(MAGIC)?;
    tmp.write_all(&(raw.len() as u32).to_be_bytes())?;
    tmp.write_all(&raw)?;
    for (path, file) in sources.iter().zip(&manifest.files) {
        let (size, hash) = copy_hash(File::open(path)?, &mut tmp)?;
        if size != file.size || hash != file.sha256 {
            return Err(invalid());
        }
    }
    tmp.as_file().sync_all()?;
    tmp.persist(output)?;
    Ok(())
}

fn import_from(root: &Path, input: &Path) -> io::Result<Imported> {
    let root = root.canonicalize()?;
    let mut source = File::open(input)?;
    let manifest = header(&mut source)?;
    let staged = tempfile::tempdir()?;
    for (i, f) in manifest.files.iter().enumerate() {
        let path = staged.path().join(i.to_string());
        let mut dest = File::create(&path)?;
        let (size, hash) = copy_hash((&mut source).take(f.size), &mut dest)?;
        drop(dest);
        if size != f.size || hash != f.sha256 || audio_duration(&path).is_none() {
            return Err(invalid());
        }
    }
    if source.read(&mut [0])? != 0 {
        return Err(invalid());
    }
    let _guard = super::IMPORT.lock().unwrap_or_else(|err| err.into_inner());
    // Индексируем только размеры, встречающиеся в импортируемом плейлисте.
    let wanted: HashSet<_> = manifest.files.iter().map(|f| f.size).collect();
    let mut by_hash = HashMap::new();
    for path in audio_files(&root) {
        if fs::metadata(&path).is_ok_and(|m| wanted.contains(&m.len())) {
            if let Ok((_, hash)) = File::open(&path).and_then(|f| copy_hash(f, io::sink())) {
                by_hash.entry(hash).or_insert(path);
            }
        }
    }
    let mut ids = Vec::new();
    let mut created = Vec::new();
    let apply = || -> io::Result<Imported> {
        for (i, f) in manifest.files.iter().enumerate() {
            let path = if let Some(path) = by_hash.get(&f.sha256) {
                path.clone()
            } else {
                let target = root.join(&f.name);
                match copy_recording(&staged.path().join(i.to_string()), &target, &root)? {
                    Some(path) => {
                        created.push(path.clone());
                        path
                    }
                    None => {
                        // Файл мог появиться между построением индекса и фиксацией.
                        audio_files(&root)
                            .into_iter()
                            .find(|p| {
                                fs::metadata(p).is_ok_and(|m| m.len() == f.size)
                                    && File::open(p)
                                        .and_then(|file| copy_hash(file, io::sink()))
                                        .is_ok_and(|(_, h)| h == f.sha256)
                            })
                            .ok_or_else(invalid)?
                    }
                }
            };
            let relative = path
                .strip_prefix(&root)
                .map_err(|_| invalid())?
                .to_string_lossy()
                .replace('\\', "/");
            ids.push(format!("local:{}", stable_hash(&relative)));
        }
        Ok(Imported {
            name: manifest.name,
            ids: manifest.order.iter().map(|&i| ids[i].clone()).collect(),
        })
    };
    let result = apply();
    if result.is_err() {
        for path in created {
            let _ = fs::remove_file(path);
        }
    }
    result
}

#[tauri::command]
pub async fn export_playlist_package(
    app: AppHandle,
    name: String,
    paths: Vec<String>,
) -> Result<bool, String> {
    let root = music_folder(&app)?;
    tauri::async_runtime::spawn_blocking(move || {
        let filename = if safe_name(&name) {
            name.clone()
        } else {
            "Nocturne".into()
        };
        let Some(file) = app
            .dialog()
            .file()
            .add_filter("Nocturne Player", &["nocturneplaylist"])
            .set_file_name(format!("{filename}.nocturneplaylist"))
            .blocking_save_file()
        else {
            return Ok(false);
        };
        let mut target = file.into_path().map_err(|_| "invalid_playlist_package")?;
        if target.extension().is_none() {
            target.set_extension("nocturneplaylist");
        }
        export_to(&root, name, paths, &target).map_err(|_| "playlist_export_failed".to_string())?;
        Ok(true)
    })
    .await
    .map_err(|_| "playlist_export_failed".to_string())?
}

#[tauri::command]
pub async fn preview_playlist_package(path: String) -> Result<Preview, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let manifest = File::open(path)
            .and_then(|mut file| header(&mut file))
            .map_err(|_| "invalid_playlist_package")?;
        Ok(Preview {
            name: manifest.name,
            tracks: manifest.order.len(),
        })
    })
    .await
    .map_err(|_| "invalid_playlist_package".to_string())?
}

#[tauri::command]
pub async fn import_playlist_package(app: AppHandle, path: String) -> Result<Imported, String> {
    let root = music_folder(&app)?;
    tauri::async_runtime::spawn_blocking(move || {
        import_from(&root, Path::new(&path)).map_err(|_| "invalid_playlist_package".to_string())
    })
    .await
    .map_err(|_| "playlist_import_failed".to_string())?
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn shared_playlist_roundtrip_and_corruption() {
        let fixture = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../shared/cases/playlist-transfer/road.nocturneplaylist");
        let tmp = tempfile::tempdir().unwrap();
        let music = tmp.path().join("music");
        fs::create_dir(&music).unwrap();
        let result = import_from(&music, &fixture).unwrap();
        assert_eq!(result.name, "Дорога");
        assert_eq!(result.ids.len(), 3);
        assert_eq!(result.ids[0], result.ids[2]);
        let paths = ["Morning.wav", "Ночь.wav", "Morning.wav"]
            .map(|s| music.join(s).to_str().unwrap().to_owned());
        let target = tmp.path().join("desktop.nocturneplaylist");
        export_to(&music, result.name.clone(), paths.to_vec(), &target).unwrap();
        assert_eq!(import_from(&music, &target).unwrap().ids, result.ids);
        assert_eq!(audio_files(&music).len(), 2);
        if let Some(peers) = std::env::var_os("NOCTURNE_QA_PLAYLIST_PEERS") {
            for path in std::env::split_paths(&peers) {
                let imported = import_from(&music, &path).unwrap();
                assert_eq!(
                    (imported.name, imported.ids),
                    (result.name.clone(), result.ids.clone())
                );
                assert_eq!(audio_files(&music).len(), 2);
                println!(
                    "Peer playlist passed: {}",
                    path.file_name().unwrap().to_string_lossy()
                );
            }
        }
        if let Some(output) = std::env::var_os("NOCTURNE_QA_PLAYLIST_EXPORT") {
            fs::copy(&target, output).unwrap();
        }
        let fresh = tmp.path().join("fresh");
        fs::create_dir(&fresh).unwrap();
        let mut bytes = fs::read(&fixture).unwrap();
        *bytes.last_mut().unwrap() ^= 1;
        fs::write(&target, bytes).unwrap();
        assert!(import_from(&fresh, &target).is_err());
        assert!(audio_files(&fresh).is_empty());
    }
}
