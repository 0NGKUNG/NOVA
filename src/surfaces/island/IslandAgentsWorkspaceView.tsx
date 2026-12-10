import React from "react";
import { createPortal } from "react-dom";
import {
  Archive,
  Check,
  ChevronDown,
  ExternalLink,
  FolderGit2,
  GitBranch,
  GitFork,
  MoreHorizontal,
  Plus,
  RefreshCw,
  Trash2,
  X,
} from "lucide-react";
import type { AgentSession, NovaSnapshot } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { notifyIslandPopoverSelect } from "../../lib/islandHover";
import { getAgentDescriptor } from "../../agents/registry";
import { normalizeProjectPathKey } from "../../lib/projectHistory";
import { AgentBrandIcon, AttachedImageItem, NewRunBar, SessionCockpit } from "../../components/AgentComposer";
import { HistorySubtabIcon } from "../../components/NovaIcons";
import { PastCliHistoryPanel } from "../../components/PastCliHistoryPopover";
import { ProjectSelectHero } from "../../components/ProjectSelectHero";
import { SessionTelemetryView } from "../../components/SessionTelemetryView";
import { TabStage } from "../../components/TabStage";
import { WorktreeBanner } from "../../components/WorktreeBanner";
import { getSessionProjectPath, resolveWorkspaceLabel } from "./islandHelpers";
import type { ProjectDeleteTarget } from "./ProjectDeleteModal";

export interface IslandAgentsWorkspaceViewProps {
  snapshot: NovaSnapshot;
  sessions: AgentSession[];
  cliSessions: AgentSession[];
  agentsView: "workspace" | "history";
  switchAgentsView: (next: "workspace" | "history") => void;
  activeWorkspacePath: string;
  projectPaths: string[];
  workspaceSessions: AgentSession[];
  selectedSession: AgentSession | null;
  isNewChatDraft: boolean;
  forkingSessionId: string | null;
  projectMenuOpen: boolean;
  projectMenuPosition: { top: number; left: number; maxHeight: number } | null;
  projectActionMenu: { path: string; label: string; top: number; left: number } | null;
  projectSwitcherRef: React.RefObject<HTMLDivElement | null>;
  projectMenuRef: React.RefObject<HTMLDivElement | null>;
  projectSubmenuRef: React.RefObject<HTMLDivElement | null>;
  agentHandoffDraft: { prompt: string; seq: number; images: AttachedImageItem[] } | null;
  sessionRewindDraft: { prompt: string; seq: number } | null;
  onSetSessionRewindDraft: (draft: { prompt: string; seq: number } | null) => void;
  onToggleProjectMenu: () => void;
  onSetProjectActionMenu: React.Dispatch<
    React.SetStateAction<{ path: string; label: string; top: number; left: number } | null>
  >;
  onCloseProjectMenu: () => void;
  onRequestDeleteProject: (target: ProjectDeleteTarget) => void;
  onSelectWorkspace: (path: string) => void;
  onCloseProjectTab: (path: string) => void;
  onAddProjectFromFolder: () => void;
  onNewChatDraft: () => void;
  onSelectSession: (conversationId: string) => void;
  onCloseChatTab: (conversationId: string) => void;
  onForkSession: (session: AgentSession) => void;
  onResumePastSession: (session: AgentSession) => void;
  onRunStarted: () => void;
}

export const IslandAgentsWorkspaceView: React.FC<IslandAgentsWorkspaceViewProps> = ({
  snapshot,
  sessions,
  cliSessions,
  agentsView,
  switchAgentsView,
  activeWorkspacePath,
  projectPaths,
  workspaceSessions,
  selectedSession,
  isNewChatDraft,
  forkingSessionId,
  projectMenuOpen,
  projectMenuPosition,
  projectActionMenu,
  projectSwitcherRef,
  projectMenuRef,
  projectSubmenuRef,
  agentHandoffDraft,
  sessionRewindDraft,
  onSetSessionRewindDraft,
  onToggleProjectMenu,
  onSetProjectActionMenu,
  onCloseProjectMenu,
  onRequestDeleteProject,
  onSelectWorkspace,
  onCloseProjectTab,
  onAddProjectFromFolder,
  onNewChatDraft,
  onSelectSession,
  onCloseChatTab,
  onForkSession,
  onResumePastSession,
  onRunStarted,
}) => (
  <div
    className="nova-mission-layout"
    role="tabpanel"
    id="island-module-panel-agents"
    aria-labelledby="island-module-tab-agents"
  >
    {!activeWorkspacePath ? (
      <div className="nova-agents-hero-pad">
        <ProjectSelectHero
          snapshot={snapshot}
          compact
          onSelectWorkspace={onSelectWorkspace}
        />
      </div>
    ) : (
      <div className="nova-mission-full">
        <div className="nova-agents-context-bar">
          <div className="nova-topbar-workspace-strip">
            <div className="nova-project-switcher-wrap" ref={projectSwitcherRef}>
              <div className="nova-project-switcher">
                <button
                  type="button"
                  className="nova-project-switcher-select"
                  aria-haspopup="menu"
                  aria-expanded={projectMenuOpen}
                  onClick={onToggleProjectMenu}
                  title={activeWorkspacePath}
                >
                  <FolderGit2 size={12} />
                  <span>
                    {resolveWorkspaceLabel(
                      activeWorkspacePath,
                      snapshot.recentWorkspaces,
                      sessions
                    )}
                  </span>
                  <ChevronDown size={12} />
                </button>
              </div>
              {projectMenuOpen &&
                createPortal(
                  <div
                    ref={projectMenuRef}
                    className="nova-project-menu is-portaled"
                    data-nova-island-hover-region={
                      projectMenuPosition ? "true" : undefined
                    }
                    style={{
                      top: `${projectMenuPosition?.top ?? -10000}px`,
                      left: `${projectMenuPosition?.left ?? 8}px`,
                      maxHeight: projectMenuPosition
                        ? `${projectMenuPosition.maxHeight}px`
                        : undefined,
                      visibility: projectMenuPosition ? "visible" : "hidden",
                    }}
                    role="menu"
                    aria-label="Choose project"
                  >
                    <div className="nova-popover-heading">Projects</div>
                    {projectPaths.map((path) => {
                      const label = resolveWorkspaceLabel(
                        path,
                        snapshot.recentWorkspaces,
                        sessions
                      );
                      const selected =
                        activeWorkspacePath.toLowerCase() === path.toLowerCase();
                      const actionsOpen = projectActionMenu?.path === path;
                      return (
                        <div
                          key={path}
                          className={`nova-project-menu-row ${selected ? "selected" : ""}`}
                        >
                          <button
                            type="button"
                            role="menuitemradio"
                            aria-checked={selected}
                            className="nova-project-menu-select"
                            title={path}
                            onClick={(e) => {
                              notifyIslandPopoverSelect(e);
                              onSelectWorkspace(path);
                            }}
                          >
                            <FolderGit2 size={12} />
                            <span>{label}</span>
                            {selected && (
                              <Check size={12} className="nova-project-menu-check" />
                            )}
                          </button>
                          <button
                            type="button"
                            className={`nova-project-menu-close ${actionsOpen ? "is-active" : ""}`}
                            aria-label={`Project options for ${label}`}
                            aria-expanded={actionsOpen}
                            title="Project options"
                            onClick={(e) => {
                              e.stopPropagation();
                              const btnRect = e.currentTarget.getBoundingClientRect();
                              const menuRect =
                                projectMenuRef.current?.getBoundingClientRect();
                              const submenuWidth = 148;
                              const submenuHeight = 76;
                              const rightLeft =
                                (menuRect ? menuRect.right : btnRect.right) + 6;
                              const leftFallback =
                                (menuRect ? menuRect.left : btnRect.left) -
                                submenuWidth -
                                6;
                              const left =
                                rightLeft + submenuWidth <= window.innerWidth - 8
                                  ? rightLeft
                                  : Math.max(8, leftFallback);
                              const top = Math.max(
                                8,
                                Math.min(
                                  btnRect.top - 6,
                                  window.innerHeight - submenuHeight - 8
                                )
                              );
                              onSetProjectActionMenu((prev) =>
                                prev?.path === path
                                  ? null
                                  : { path, label, top, left }
                              );
                            }}
                          >
                            <MoreHorizontal size={12} />
                          </button>
                        </div>
                      );
                    })}
                    <div className="nova-project-menu-separator" />
                    <button
                      type="button"
                      className="nova-project-menu-add"
                      role="menuitem"
                      onClick={(e) => {
                        notifyIslandPopoverSelect(e);
                        onAddProjectFromFolder();
                      }}
                    >
                      <Plus size={13} /> Add project folder
                    </button>
                  </div>,
                  document.body
                )}
              {projectMenuOpen &&
                projectActionMenu &&
                createPortal(
                  <div
                    ref={projectSubmenuRef}
                    className="nova-project-submenu is-portaled"
                    data-nova-island-hover-region="true"
                    style={{
                      top: `${projectActionMenu.top}px`,
                      left: `${projectActionMenu.left}px`,
                    }}
                    role="menu"
                    aria-label={`${projectActionMenu.label} options`}
                  >
                    <button
                      type="button"
                      role="menuitem"
                      className="nova-project-submenu-btn"
                      title="Hide from switcher while keeping history"
                      onClick={(e) => {
                        notifyIslandPopoverSelect(e);
                        const targetPath = projectActionMenu.path;
                        onSetProjectActionMenu(null);
                        onCloseProjectTab(targetPath);
                      }}
                    >
                      <Archive size={12} />
                      <span>Archive</span>
                    </button>
                    <button
                      type="button"
                      role="menuitem"
                      className="nova-project-submenu-btn is-danger"
                      title="Remove project and conversations from NOVA's memory (keeps files on disk)"
                      onClick={(e) => {
                        notifyIslandPopoverSelect(e);
                        const target = projectActionMenu;
                        const key = normalizeProjectPathKey(target.path);
                        const activeCount = cliSessions.filter(
                          (s) =>
                            normalizeProjectPathKey(getSessionProjectPath(s)) === key &&
                            (s.status === "active" ||
                              s.status === "waiting_approval")
                        ).length;
                        onSetProjectActionMenu(null);
                        onCloseProjectMenu();
                        onRequestDeleteProject({
                          path: target.path,
                          label: target.label,
                          activeCount,
                        });
                      }}
                    >
                      <Trash2 size={12} />
                      <span>Delete</span>
                    </button>
                  </div>,
                  document.body
                )}
            </div>
            <span className="nova-unified-divider" aria-hidden="true" />
            <div
              className="nova-chat-tabs nova-unified-chat-tabs"
              aria-label="Chats in project"
            >
              {workspaceSessions.length === 0 ? (
                <button
                  type="button"
                  className={`nova-chat-tab nova-chat-new-tab ${agentsView === "workspace" ? "selected" : ""}`}
                  aria-pressed={agentsView === "workspace"}
                  onClick={() => {
                    switchAgentsView("workspace");
                    onNewChatDraft();
                  }}
                >
                  <Plus size={12} />
                  <span>New chat</span>
                </button>
              ) : (
                <button
                  type="button"
                  className={`nova-chat-add nova-chat-add-icon nova-chat-new-tab ${
                    agentsView === "workspace" && (isNewChatDraft || !selectedSession)
                      ? "selected"
                      : ""
                  }`}
                  aria-label="New chat"
                  title="New chat"
                  aria-pressed={agentsView === "workspace" && (isNewChatDraft || !selectedSession)}
                  onClick={() => {
                    switchAgentsView("workspace");
                    onNewChatDraft();
                  }}
                >
                  <Plus size={14} />
                </button>
              )}
              {workspaceSessions.map((session, index) => {
                const agentDesc = getAgentDescriptor(
                  snapshot,
                  session.runtimeProvider ?? "agy"
                );
                const tabTitle =
                  session.customTitle?.trim() ||
                  session.lastUserInput?.trim() ||
                  `Chat ${index + 1}`;
                const tabSelected =
                  agentsView === "workspace" &&
                  selectedSession?.conversationId === session.conversationId;
                return (
                  <div
                    key={session.conversationId}
                    className={`nova-chat-tab ${tabSelected ? "selected" : ""}`}
                    title={tabTitle || session.workspacePath}
                  >
                    <button
                      type="button"
                      className="nova-chat-tab-main"
                      onClick={() => {
                        switchAgentsView("workspace");
                        onSelectSession(session.conversationId);
                      }}
                    >
                      <span className={`ws-status-dot status-${session.status}`} />
                      <span
                        className="nova-chat-agent-icon"
                        title={agentDesc.displayName}
                      >
                        <AgentBrandIcon descriptor={agentDesc} />
                      </span>
                      {session.worktree?.status === "active" && (
                        <span
                          className="nova-chat-wt-icon"
                          title={`Isolated worktree: ${session.worktree.branch}`}
                        >
                          <GitBranch size={11} />
                        </span>
                      )}
                      <span className="nova-chat-tab-title">
                        {tabTitle.slice(0, 28)}
                      </span>
                    </button>
                    <button
                      type="button"
                      className="nova-tab-close"
                      aria-label="Close chat tab"
                      title="Close chat tab"
                      onClick={() => onCloseChatTab(session.conversationId)}
                    >
                      <X size={10} />
                    </button>
                  </div>
                );
              })}
            </div>
          </div>

          <div className="nova-context-actions">
            {selectedSession &&
              !selectedSession.conversationId.startsWith("pending-") && (
                <button
                  type="button"
                  className="nova-icon-btn nova-context-ide-btn"
                  disabled={
                    Boolean(forkingSessionId) ||
                    selectedSession.status === "active" ||
                    selectedSession.status === "waiting_approval"
                  }
                  aria-label="Fork conversation"
                  title={
                    (selectedSession.runtimeProvider ?? "agy") === "agy"
                      ? "Fork conversation into a new branch (Antigravity ACP session/fork)"
                      : (selectedSession.runtimeProvider ?? "agy") === "codex_cli"
                        ? "Fork Codex session into a new branch (codex exec fork)"
                        : "Fork Claude session into a new branch (claude --fork-session)"
                  }
                  onClick={() => onForkSession(selectedSession)}
                >
                  {forkingSessionId === selectedSession.conversationId ? (
                    <RefreshCw size={12} className="spinning" />
                  ) : (
                    <GitFork size={13} />
                  )}
                </button>
              )}
            <button
              type="button"
              className={`nova-icon-btn history-trigger-btn ${
                agentsView === "history" ? "is-active" : ""
              }`}
              aria-label={agentsView === "history" ? "Back to workspace" : "Past conversations"}
              aria-pressed={agentsView === "history"}
              title={agentsView === "history" ? "Back to workspace" : "Past conversations"}
              onClick={() =>
                switchAgentsView(agentsView === "history" ? "workspace" : "history")
              }
            >
              <HistorySubtabIcon active={agentsView === "history"} size={14} />
            </button>
            <button
              type="button"
              className="nova-icon-btn nova-context-ide-btn"
              aria-label="Open workspace in Antigravity IDE"
              title={`Open in IDE: ${selectedSession?.workspacePath || activeWorkspacePath}`}
              onClick={() =>
                void novaApi.openInEditor(
                  selectedSession?.workspacePath || activeWorkspacePath,
                  undefined,
                  "antigravity"
                )
              }
            >
              <ExternalLink size={13} />
            </button>
          </div>
        </div>

        <TabStage stageKey={agentsView} className="nova-cal-view-stage">
          {agentsView === "history" ? (
            <PastCliHistoryPanel
              workspacePath={activeWorkspacePath}
              openProjectPaths={projectPaths}
              provider={
                selectedSession?.runtimeProvider ??
                (snapshot.settings.defaultAgentProvider === "codex_cli" ||
                snapshot.settings.defaultAgentProvider === "claude_cli"
                  ? snapshot.settings.defaultAgentProvider
                  : "agy")
              }
              onSelectSession={onResumePastSession}
              onClose={() => switchAgentsView("workspace")}
            />
          ) : selectedSession ? (
            <>
              <div className="nova-session-detail nova-session-transcript-panel">
                <WorktreeBanner session={selectedSession} />
                <SessionTelemetryView
                  session={selectedSession}
                  compact
                  onRewoundPrompt={(restoredPrompt) =>
                    onSetSessionRewindDraft({
                      prompt: restoredPrompt,
                      seq: Date.now(),
                    })
                  }
                />
              </div>
              <div className="nova-session-composer-dock">
                <SessionCockpit
                  snapshot={snapshot}
                  session={selectedSession}
                  compact
                  initialPrompt={sessionRewindDraft?.prompt}
                  initialPromptSeq={sessionRewindDraft?.seq}
                  onRequestNewChat={onNewChatDraft}
                />
              </div>
            </>
          ) : (
            <div className="nova-session-composer-dock nova-session-composer-dock-empty">
              <NewRunBar
                snapshot={snapshot}
                workspacePath={activeWorkspacePath}
                initialPrompt={agentHandoffDraft?.prompt}
                initialPromptSeq={agentHandoffDraft?.seq}
                initialImages={agentHandoffDraft?.images}
                onStarted={onRunStarted}
              />
            </div>
          )}
        </TabStage>
      </div>
    )}
  </div>
);
