import React, { useState } from "react";
import { FolderOpen } from "lucide-react";
import { NovaSnapshot } from "../types";
import { novaApi } from "../lib/novaClient";
import { withNativeDialog } from "../lib/nativeDialog";

export const ProjectSelectHero: React.FC<{
  snapshot: NovaSnapshot;
  compact?: boolean;
  onSelectWorkspace?: (path: string) => void | Promise<void>;
}> = ({ compact = true, onSelectWorkspace }) => {
  const [notice, setNotice] = useState<string | null>(null);
  const [opening, setOpening] = useState(false);

  const openProject = async (path: string) => {
    setOpening(true);
    setNotice(null);
    try {
      if (onSelectWorkspace) {
        await onSelectWorkspace(path);
        return;
      }
      const result = await novaApi.openInEditor(path, undefined, "antigravity");
      const response = result as { ok?: boolean; error?: string };
      if (response.ok === false) throw new Error(response.error || "Could not open project.");
    } catch (error) {
      setNotice(error instanceof Error ? error.message : "Could not open project.");
    } finally {
      setOpening(false);
    }
  };

  const chooseProject = async () => {
    try {
      const { open } = await import("@tauri-apps/plugin-dialog");
      const selected = await withNativeDialog(() =>
        open({
          directory: true,
          multiple: false,
          title: "Select project folder",
        })
      );
      if (typeof selected === "string") await openProject(selected);
    } catch (error) {
      setNotice(
        error instanceof Error ? error.message : "Could not open the folder picker."
      );
    }
  };

  return (
    <section
      className={`project-select-hero ${compact ? "compact" : ""}`}
      aria-label="Select a project"
    >
      <div className={`project-select-controls ${compact ? "is-compact" : ""}`}>
        <button
          type="button"
          className={`nova-btn nova-btn-primary nova-btn-xs ${compact ? "is-compact" : ""} project-select-button`}
          aria-label={opening ? "Opening project folder" : "Choose project folder"}
          title={opening ? "Opening project folder" : "Choose project folder"}
          onClick={() => void chooseProject()}
          disabled={opening}
        >
          <FolderOpen size={14} />
          {opening ? "Opening…" : compact ? "Select project" : "Choose project folder"}
        </button>
      </div>
      {notice && (
        <p role="status" className="project-select-notice">
          {notice}
        </p>
      )}
    </section>
  );
};
