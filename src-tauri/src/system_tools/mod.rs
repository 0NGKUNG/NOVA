mod launch;
mod attachments;
mod win_capture;
mod workspace_exec;
pub use launch::*;
pub use attachments::*;
pub use win_capture::*;
pub use workspace_exec::*;

use crate::fs_utils::nova_data_dir;

use crate::models::{ProcessAncestor, WorkspaceEntry};

use base64::Engine;

use std::collections::HashSet;

use std::path::{Path, PathBuf};

use std::process::Command;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn saves_text_and_binary_file_attachments_safely_with_sanitized_names() {
        assert_eq!(sanitize_attachment_filename("../../etc/passwd"), "passwd");
        assert_eq!(
            sanitize_attachment_filename(r"C:\Users\me\Desktop\my<bad>:doc.pdf"),
            "my_bad__doc.pdf"
        );
        assert_eq!(sanitize_attachment_filename("..."), "attachment.bin");

        let root = std::env::temp_dir().join(format!(
            "nova-att-test-{}",
            uuid::Uuid::new_v4().simple()
        ));
        let txt_path =
            save_file_attachment_to_dir(&root, "../notes/plan.md", Some("# Hello\nWorld"), None)
                .expect("text attachment should save");
        assert_eq!(txt_path.file_name().unwrap().to_str().unwrap(), "plan.md");
        assert_eq!(std::fs::read_to_string(&txt_path).unwrap(), "# Hello\nWorld");

        let bin_path = save_file_attachment_to_dir(
            &root,
            "spec.pdf",
            None,
            Some("data:application/pdf;base64,JVBERi0xLjQ="),
        )
        .expect("pdf base64 attachment should save");
        assert_eq!(bin_path.file_name().unwrap().to_str().unwrap(), "spec.pdf");
        assert_eq!(std::fs::read(&bin_path).unwrap(), b"%PDF-1.4");

        let parsed = parse_data_url_with_mime("data:application/pdf;base64,JVBERi0=")
            .expect("pdf data url should parse");
        assert_eq!(parsed.0, "application/pdf");

        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn recognizes_snipping_overlay_classes_and_clipboard_seq_is_safe() {
        assert!(is_snipping_overlay_class("ScreenClippingHost"));
        assert!(is_snipping_overlay_class("SnippingToolWindow"));
        assert!(!is_snipping_overlay_class("Chrome_WidgetWin_1"));
        let _seq = clipboard_sequence_number();
    }
}
