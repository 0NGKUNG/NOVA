mod runtime;
mod docker;
mod git;
mod github;
pub use runtime::*;
pub use docker::*;
pub use git::*;
pub use github::*;

use crate::agents::silent_std_command;

use crate::models::{
    DevDockerContainer, DevDockerOverview, DevGhIssue, DevGhOverview, DevGhPr, DevGhRun,
    DevGitChangedFile, DevGitRepoStatus, DevGitWorktree, DevHardwareSnapshot, DevManagedTask,
    DevPortEntry, DevProcessMetric, DevProjectScript,
};

use crate::state::worktree::is_nova_worktree_path;

use crate::system_tools::kill_owned_child_tree;

use serde_json::{json, Value};

use std::collections::{HashMap, HashSet, VecDeque};

use std::fs;

use std::io::{BufRead, BufReader};

use std::path::{Path, PathBuf};

use std::process::Stdio;

use std::sync::{Arc, Mutex};

use tokio::sync::broadcast;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_netstat_listening_tcp_ports_cleanly() {
        let sample = "\
  Proto  Local Address          Foreign Address        State           PID
  TCP    0.0.0.0:135            0.0.0.0:0              LISTENING       1020
  TCP    127.0.0.1:5173         0.0.0.0:0              LISTENING       4420
  TCP    127.0.0.1:5173         127.0.0.1:55210        ESTABLISHED     4420
  TCP    [::1]:47920            [::]:0                 LISTENING       8112
  TCP    0.0.0.0:8080           0.0.0.0:0              LISTENING       4
";
        let parsed = parse_netstat_listening_ports(sample);
        assert_eq!(parsed.len(), 3);
        assert_eq!(parsed[0], (135, 1020, "0.0.0.0".to_string()));
        assert_eq!(parsed[1], (5173, 4420, "127.0.0.1".to_string()));
        assert_eq!(parsed[2], (47920, 8112, "[::1]".to_string()));
    }

    #[test]
    fn parses_git_porcelain_v2_and_worktree_list() {
        let status_sample = "\
# branch.oid 1234567890
# branch.head feat/nova-dev
# branch.upstream origin/feat/nova-dev
# branch.ab +2 -1
1 M. N... 100644 100644 100644 abc def src/App.tsx
1 .M N... 100644 100644 100644 abc def src/styles.css
? src/components/DevPanel.tsx
";
        let st = parse_git_porcelain_v2(status_sample);
        assert_eq!(st.branch.as_deref(), Some("feat/nova-dev"));
        assert_eq!(st.ahead, 2);
        assert_eq!(st.behind, 1);
        assert_eq!(st.staged, 1);
        assert_eq!(st.unstaged, 1);
        assert_eq!(st.untracked, 1);
        assert_eq!(st.files.len(), 3);

        let wt_sample = "\
worktree C:/repos/NOVA
HEAD abcdef123456
branch refs/heads/main

worktree C:/Users/dev/AppData/Local/NOVA/worktrees/NOVA/wt-1234
HEAD 9876543210ab
branch refs/heads/nova/wt-1234
prunable gitdir file points to non-existent location
";
        let wts = parse_git_worktree_list(wt_sample, r"C:\repos\NOVA");
        assert_eq!(wts.len(), 2);
        assert!(wts[0].is_main);
        assert!(!wts[1].is_main);
        assert_eq!(wts[1].branch.as_deref(), Some("nova/wt-1234"));
        assert!(wts[1].prunable);
    }

    #[test]
    fn discovers_scripts_and_validates_docker_ids() {
        let root = std::env::temp_dir().join(format!(
            "nova-dev-scripts-{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&root).unwrap();
        std::fs::write(
            root.join("package.json"),
            r#"{"scripts":{"dev":"vite","test":"node --test","build":"tsc && vite build"}}"#,
        )
        .unwrap();
        std::fs::write(root.join("pnpm-lock.yaml"), "lockfileVersion: '9.0'").unwrap();
        std::fs::write(root.join("Cargo.toml"), "[package]\nname='demo'").unwrap();

        let scripts = discover_project_scripts(root.to_string_lossy().as_ref());
        assert!(scripts.iter().any(|s| s.command == "pnpm run dev"));
        assert!(scripts.iter().any(|s| s.command == "cargo test"));

        assert!(validate_docker_container_id("my_app-db.1").is_ok());
        assert!(validate_docker_container_id("bad;rm -rf").is_err());

        let _ = std::fs::remove_dir_all(&root);
    }
}
