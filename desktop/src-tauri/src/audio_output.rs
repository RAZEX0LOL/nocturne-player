//! Выходом для Web Audio, радио и кроссфейда управляет один системный маршрут.
#[tauri::command]
pub async fn open_sound_settings(app: tauri::AppHandle) -> Result<(), String> {
    #[cfg(any(target_os = "macos", windows))]
    {
        use tauri_plugin_opener::OpenerExt;
        #[cfg(target_os = "macos")]
        {
            if std::path::Path::new("/System/Library/ExtensionKit/Extensions/Sound.appex").exists()
            {
                return app
                    .opener()
                    .open_url(
                        "x-apple.systempreferences:com.apple.Sound-Settings.extension?output",
                        None::<&str>,
                    )
                    .map_err(|e| e.to_string());
            }
            app.opener()
                .open_path(
                    "/System/Library/PreferencePanes/Sound.prefPane",
                    None::<&str>,
                )
                .map_err(|e| e.to_string())
        }
        #[cfg(windows)]
        app.opener()
            .open_url("ms-settings:sound", None::<&str>)
            .map_err(|e| e.to_string())
    }
    #[cfg(target_os = "linux")]
    {
        let _ = app;
        tauri::async_runtime::spawn_blocking(linux_panel)
            .await
            .map_err(|e| e.to_string())?
    }
}

#[cfg(target_os = "linux")]
fn linux_panel() -> Result<(), String> {
    use std::process::{Command, Stdio};
    let desktop = std::env::var("XDG_CURRENT_DESKTOP")
        .unwrap_or_default()
        .to_lowercase();
    let mut panels: Vec<(&str, &[&str])> = Vec::new();
    if desktop.contains("kde") {
        panels.extend([
            ("kcmshell6", &["kcm_pulseaudio"][..]),
            ("kcmshell5", &["kcm_pulseaudio"][..]),
        ]);
    } else if desktop.contains("cinnamon") {
        panels.push(("cinnamon-settings", &["sound"]));
    } else if desktop.contains("mate") {
        panels.push(("mate-volume-control", &[]));
    } else if desktop.contains("gnome") || desktop.contains("unity") {
        panels.push(("gnome-control-center", &["sound"]));
    }
    panels.push(("pavucontrol", &[]));
    panels.push(("pavucontrol-qt", &[]));
    for (name, args) in panels {
        let Ok(mut child) = Command::new(name)
            .args(args)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
        else {
            continue;
        };
        // Некоторые панели завершаются сразу, если текущий сеанс их не поддерживает.
        std::thread::sleep(std::time::Duration::from_millis(230));
        match child.try_wait() {
            Ok(Some(status)) if !status.success() => continue,
            Ok(None) => {
                std::thread::spawn(move || {
                    let _ = child.wait();
                });
            }
            Ok(Some(_)) => {}
            Err(_) => continue,
        }
        return Ok(());
    }
    Err("Sound settings unavailable".into())
}
