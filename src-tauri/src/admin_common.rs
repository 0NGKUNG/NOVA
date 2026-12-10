//! Wire types and helpers shared by the Codex and Claude workspace-admin modules.

use serde::{Deserialize, Serialize};
use std::fs;
use std::path::Path;
use toml_edit::Document;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AdminEntry {
    pub name: String,
    pub path: String,
    pub scope: String,
    pub size_bytes: u64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub modified: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub enabled: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub customization_name: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub session_id: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AdminMcpServer {
    pub name: String,
    pub transport: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub command: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub url: Option<String>,
    #[serde(default)]
    pub args: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct AdminStorage {
    pub count: usize,
    pub total_bytes: u64,
    #[serde(default)]
    pub items: Vec<AdminEntry>,
}

/// Reads a TOML file (missing file = empty document) with a provider-specific error label.
pub fn read_toml_doc(path: &Path, label: &str) -> Result<Document, String> {
    let raw = fs::read_to_string(path).unwrap_or_default();
    raw.parse::<Document>()
        .map_err(|e| format!("{label} config.toml is invalid TOML: {e}"))
}
