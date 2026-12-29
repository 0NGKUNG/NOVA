//! Shared filesystem helpers: home/data dirs, atomic writes, path normalization, timestamped backups.

use std::ffi::OsString;
use std::fs;
use std::path::{Path, PathBuf};

pub fn user_home_dir() -> Option<PathBuf> {
    std::env::var_os("USERPROFILE")
        .or_else(|| std::env::var_os("HOME"))
        .map(PathBuf::from)
}

/// `%LOCALAPPDATA%\NOVA` on Windows, `$XDG_DATA_HOME/nova` (`~/.local/share/nova`) on Linux (created on demand).
pub fn nova_data_dir() -> PathBuf {
    #[cfg(windows)]
    let mut base = std::env::var_os("LOCALAPPDATA")
        .map(PathBuf::from)
        .or_else(|| user_home_dir().map(|p| p.join("AppData\\Local")))
        .unwrap_or_else(std::env::temp_dir);

    #[cfg(not(windows))]
    let mut base = std::env::var_os("XDG_DATA_HOME")
        .map(PathBuf::from)
        .or_else(|| user_home_dir().map(|p| p.join(".local").join("share")))
        .unwrap_or_else(std::env::temp_dir);

    base.push(if cfg!(windows) { "NOVA" } else { "nova" });
    let _ = fs::create_dir_all(&base);
    base
}

pub fn installed_hook_exe_path() -> PathBuf {
    let bin_dir = nova_data_dir().join("bin");
    let _ = fs::create_dir_all(&bin_dir);
    bin_dir.join(if cfg!(windows) {
        "nova-hook.exe"
    } else {
        "nova-hook"
    })
}

/// `$XDG_CONFIG_HOME/nova` (`~/.config/nova`) on Linux (created on demand).
pub fn nova_config_dir() -> PathBuf {
    let mut base = std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .or_else(|| user_home_dir().map(|p| p.join(".config")))
        .unwrap_or_else(std::env::temp_dir);
    base.push("nova");
    let _ = fs::create_dir_all(&base);
    base
}

/// Writes `content` atomically and restricts permissions to `0600` on Unix (for secrets/keys).
pub fn atomic_write_secret_text(path: &Path, content: &str) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("Failed creating dir: {e}"))?;
    }
    let mut tmp_name: OsString = path.file_name().unwrap_or_default().to_os_string();
    tmp_name.push(".tmp");
    let tmp = path.with_file_name(tmp_name);
    fs::write(&tmp, content).map_err(|e| format!("Failed writing temp file: {e}"))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = fs::set_permissions(&tmp, fs::Permissions::from_mode(0o600));
    }
    let _ = fs::remove_file(path);
    fs::rename(&tmp, path).map_err(|e| format!("Failed committing file: {e}"))?;
    Ok(())
}

/// Copies a legacy file to its XDG target only when `target` does not exist yet and `legacy` does.
/// Keeps `legacy` untouched for safe rollback. Returns `true` if a migration copy occurred.
pub fn migrate_legacy_file(legacy: &Path, target: &Path, secret: bool) -> bool {
    if target.exists() || !legacy.is_file() {
        return false;
    }
    let Ok(content) = fs::read_to_string(legacy) else {
        return false;
    };
    let res = if secret {
        atomic_write_secret_text(target, &content)
    } else {
        atomic_write_text(target, &content)
    };
    res.is_ok()
}

/// Writes `content` to a sibling `<name>.tmp` file, then swaps it into place.
pub fn atomic_write_text(path: &Path, content: &str) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("Failed creating dir: {e}"))?;
    }
    let mut tmp_name: OsString = path.file_name().unwrap_or_default().to_os_string();
    tmp_name.push(".tmp");
    let tmp = path.with_file_name(tmp_name);
    fs::write(&tmp, content).map_err(|e| format!("Failed writing temp file: {e}"))?;
    let _ = fs::remove_file(path);
    fs::rename(&tmp, path).map_err(|e| format!("Failed committing file: {e}"))?;
    Ok(())
}

/// Lowercased, forward-slash, trailing-slash-free key for comparing paths.
pub fn normalize_path_key(p: &str) -> String {
    p.replace('\\', "/")
        .trim_end_matches('/')
        .to_ascii_lowercase()
}

/// Canonicalizes `path`, re-appending components that do not exist yet.
#[allow(dead_code)] // Retained utility for future path-validation flows
pub fn canonicalize_with_missing_tail(path: &Path) -> PathBuf {
    if let Ok(p) = fs::canonicalize(path) {
        return p;
    }
    let mut tail = Vec::new();
    let mut cur = path;
    while !cur.exists() {
        let Some(name) = cur.file_name() else { break };
        tail.push(name.to_os_string());
        let Some(parent) = cur.parent() else { break };
        cur = parent;
    }
    let mut out = fs::canonicalize(cur).unwrap_or_else(|_| cur.to_path_buf());
    for part in tail.into_iter().rev() {
        out.push(part);
    }
    out
}

#[allow(dead_code)] // Retained utility for future path-validation flows
pub fn path_inside(path: &Path, root: &Path) -> bool {
    let candidate = canonicalize_with_missing_tail(path);
    let root = canonicalize_with_missing_tail(root);
    candidate.starts_with(root)
}

/// Copies `path` to `<name>.nova-backup-<timestamp>` and keeps only the newest `keep` backups.
#[allow(dead_code)] // Retained utility for future safe-write flows
pub fn backup_and_prune(path: &Path, keep: usize) -> Result<(), String> {
    if !path.is_file() {
        return Ok(());
    }
    let fname = path
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .unwrap_or_else(|| "file".to_string());
    let stamp = chrono::Utc::now().format("%Y%m%d-%H%M%S-%3f");
    let backup = path.with_file_name(format!("{fname}.nova-backup-{stamp}"));
    fs::copy(path, &backup).map_err(|e| format!("Could not back up {fname}: {e}"))?;
    let parent = path.parent().unwrap_or_else(|| Path::new("."));
    let prefix = format!("{fname}.nova-backup-");
    let mut items: Vec<_> = fs::read_dir(parent)
        .map_err(|e| e.to_string())?
        .flatten()
        .filter(|e| e.file_name().to_string_lossy().starts_with(&prefix))
        .filter_map(|e| Some((e.metadata().ok()?.modified().ok()?, e.path())))
        .collect();
    items.sort_by_key(|item| std::cmp::Reverse(item.0));
    for (_, old) in items.into_iter().skip(keep) {
        let _ = fs::remove_file(old);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalizes_path_keys() {
        assert_eq!(normalize_path_key("C:\\Foo\\Bar\\"), "c:/foo/bar");
    }

    #[test]
    fn atomic_write_replaces_file() {
        let dir = std::env::temp_dir().join(format!("nova-fs-utils-{}", uuid::Uuid::new_v4()));
        let file = dir.join("a.json");
        atomic_write_text(&file, "one").unwrap();
        atomic_write_text(&file, "two").unwrap();
        assert_eq!(fs::read_to_string(&file).unwrap(), "two");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn path_inside_handles_missing_tail() {
        let root = std::env::temp_dir();
        assert!(path_inside(&root.join("nova-missing-xyz").join("a"), &root));
        assert!(!path_inside(&root.join(".."), &root));
    }

    #[test]
    fn migrates_legacy_file_once_and_sets_secret_mode() {
        let base = std::env::temp_dir().join(format!("nova-fs-migrate-{}", uuid::Uuid::new_v4()));
        let _ = fs::remove_dir_all(&base);
        fs::create_dir_all(&base).unwrap();
        let legacy = base.join("legacy.json");
        let target = base.join("cfg").join("target.json");
        fs::write(&legacy, r#"{"k":"v"}"#).unwrap();

        assert!(migrate_legacy_file(&legacy, &target, true));
        assert!(target.is_file());
        assert!(legacy.is_file());
        assert_eq!(fs::read_to_string(&target).unwrap(), r#"{"k":"v"}"#);
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = fs::metadata(&target).unwrap().permissions().mode() & 0o777;
            assert_eq!(mode, 0o600);
        }

        // Second call does not overwrite existing target
        fs::write(&target, r#"{"k":"new"}"#).unwrap();
        assert!(!migrate_legacy_file(&legacy, &target, true));
        assert_eq!(fs::read_to_string(&target).unwrap(), r#"{"k":"new"}"#);
        let _ = fs::remove_dir_all(&base);
    }
}
