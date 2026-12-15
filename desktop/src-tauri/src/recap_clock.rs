// Монотонные часы WebView на некоторых ОС останавливаются во сне. Срок доступа включает сон.
#[tauri::command]
pub fn recap_uptime() -> Result<u64, String> {
    #[cfg(windows)]
    {
        Ok(unsafe { windows::Win32::System::SystemInformation::GetTickCount64() })
    }

    #[cfg(unix)]
    {
        #[cfg(target_os = "macos")]
        let clock = libc::CLOCK_MONOTONIC_RAW;
        #[cfg(target_os = "linux")]
        let clock = libc::CLOCK_BOOTTIME;
        let mut time = std::mem::MaybeUninit::uninit();
        if unsafe { libc::clock_gettime(clock, time.as_mut_ptr()) } != 0 {
            return Err(std::io::Error::last_os_error().to_string());
        }
        let time = unsafe { time.assume_init() };
        Ok(time.tv_sec as u64 * 1000 + time.tv_nsec as u64 / 1_000_000)
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn uptime_advances_independently_of_the_calendar() {
        let start = super::recap_uptime().unwrap();
        std::thread::sleep(std::time::Duration::from_millis(32));
        assert!(super::recap_uptime().unwrap() > start);
    }
}
