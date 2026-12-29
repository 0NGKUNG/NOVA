//! Portable user binary resolution across `$PATH` and standard local bin dirs.

use std::path::{Path, PathBuf};

fn is_executable_file(path: &Path) -> bool {
    if !path.is_file() {
        return false;
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::metadata(path)
            .map(|m| m.permissions().mode() & 0o111 != 0)
            .unwrap_or(false)
    }
    #[cfg(not(unix))]
    {
        true
    }
}

fn candidate_bin_dirs(path_var: Option<&str>, home: Option<&Path>) -> Vec<PathBuf> {
    let mut dirs = Vec::new();
    if let Some(p) = path_var {
        for entry in std::env::split_paths(p) {
            if !entry.as_os_str().is_empty() {
                dirs.push(entry);
            }
        }
    }
    if let Some(h) = home {
        dirs.push(h.join(".local").join("bin"));
        dirs.push(h.join(".gemini").join("antigravity-cli").join("bin"));
    }
    dirs
}

pub fn resolve_user_bin_in(
    name: &str,
    path_var: Option<&str>,
    home: Option<&Path>,
) -> Option<PathBuf> {
    let clean = name.trim();
    if clean.is_empty() {
        return None;
    }
    let direct = Path::new(clean);
    if direct.components().count() > 1 {
        return is_executable_file(direct).then(|| direct.to_path_buf());
    }
    for dir in candidate_bin_dirs(path_var, home) {
        let cand = dir.join(clean);
        if is_executable_file(&cand) {
            return Some(cand);
        }
    }
    None
}

/// Resolves an executable by searching `$PATH`, `~/.local/bin`, and `~/.gemini/antigravity-cli/bin`.
/// Falls back to returning `name` if not found on disk.
pub fn resolve_user_bin(name: &str) -> String {
    let path_env = std::env::var("PATH").ok();
    let home = nova_core::fs_utils::user_home_dir();
    resolve_user_bin_in(name, path_env.as_deref(), home.as_deref())
        .map(|p| p.to_string_lossy().to_string())
        .unwrap_or_else(|| name.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn resolves_from_path_then_local_bin_and_falls_back() {
        let base = std::env::temp_dir().join(format!("nova-env-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&base);
        let local_bin = base.join(".local/bin");
        fs::create_dir_all(&local_bin).unwrap();
        let fake_bin = local_bin.join("fake-agy-tool");
        fs::write(&fake_bin, "#!/bin/sh\n").unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mut perms = fs::metadata(&fake_bin).unwrap().permissions();
            perms.set_mode(0o755);
            fs::set_permissions(&fake_bin, perms).unwrap();
        }

        let found = resolve_user_bin_in("fake-agy-tool", Some(""), Some(&base));
        assert_eq!(found, Some(fake_bin));
        assert_eq!(
            resolve_user_bin_in("nonexistent-nova-bin", Some(""), Some(&base)),
            None
        );
        let _ = fs::remove_dir_all(&base);
    }
}
