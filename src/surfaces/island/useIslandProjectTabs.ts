import React, { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import type { AgentSession, NovaSnapshot } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { withNativeDialog } from "../../lib/nativeDialog";
import { computePopoverPlacement } from "../../lib/islandHover";
import { useIslandHoverRegion } from "../../components/IslandPopover";
import {
  getAgentDescriptor,
  isNovaCliSession,
  resolveDefaultAgentProvider,
} from "../../agents/registry";
import { refreshAgentUsageIfStale, supportsLiveCliUsage } from "../../agents/usageCache";
import {
  isInternalChatSandboxPath,
  markProjectDeletedFromMemory,
  readRecentProjectPaths,
  writeRecentProjectPaths,
} from "../../lib/projectHistory";
import { pathBasename } from "../../lib/pathUtils";
import {
  getSessionProjectPath,
  IslandModuleTabId,
  IslandSurfaceMode,
  readStoredStringList,
  writeStoredStringList,
} from "./islandHelpers";
import type { DeleteModalBounds, ProjectDeleteTarget } from "./ProjectDeleteModal";

export function useIslandProjectTabs(params: {
  snapshot: NovaSnapshot;
  sessions: AgentSession[];
  showAppActivityInPill: boolean;
  islandExpandedVisual: boolean;
  islandMode: IslandSurfaceMode;
  activeModuleTab: IslandModuleTabId;
  switchAgentsView: (next: "workspace" | "history") => void;
  shellRef: React.RefObject<HTMLDivElement | null>;
  manuallyClosedIdsRef: React.MutableRefObject<Set<string>>;
  pendingQuestionsCount: number;
}) {
  const {
    snapshot,
    sessions,
    showAppActivityInPill,
    islandExpandedVisual,
    islandMode,
    activeModuleTab,
    switchAgentsView,
    shellRef,
    manuallyClosedIdsRef,
    pendingQuestionsCount,
  } = params;

  const [selectedSessionId, setSelectedSessionId] = useState<string | null>(null);
  const [isNewChatDraft, setIsNewChatDraft] = useState(true);
  const [forkingSessionId, setForkingSessionId] = useState<string | null>(null);
  const [selectedWorkspacePath, setSelectedWorkspacePath] = useState(
    () => readRecentProjectPaths()[0] ?? ""
  );
  const [addedWorkspacePaths, setAddedWorkspacePaths] = useState<string[]>(readRecentProjectPaths);
  const [projectMenuOpen, setProjectMenuOpen] = useState(false);
  const [projectMenuPosition, setProjectMenuPosition] = useState<{
    top: number;
    left: number;
    maxHeight: number;
  } | null>(null);
  const projectSwitcherRef = useRef<HTMLDivElement | null>(null);
  const projectMenuRef = useRef<HTMLDivElement | null>(null);
  const [hiddenProjectPaths, setHiddenProjectPaths] = useState<string[]>(() =>
    readStoredStringList("nova_hidden_project_tabs")
  );
  const [hiddenChatIds, setHiddenChatIds] = useState<string[]>(() =>
    readStoredStringList("nova_hidden_chat_tabs")
  );
  const [projectActionMenu, setProjectActionMenu] = useState<{
    path: string;
    label: string;
    top: number;
    left: number;
  } | null>(null);
  const projectSubmenuRef = useRef<HTMLDivElement | null>(null);
  const [deleteProjectTarget, setDeleteProjectTarget] = useState<ProjectDeleteTarget | null>(null);
  const [deletingProject, setDeletingProject] = useState(false);
  const [deleteModalBounds, setDeleteModalBounds] = useState<DeleteModalBounds | null>(null);

  const hiddenChatIdSet = useMemo(() => new Set(hiddenChatIds), [hiddenChatIds]);
  const hiddenProjectSet = useMemo(
    () => new Set(hiddenProjectPaths.map((p) => p.toLowerCase())),
    [hiddenProjectPaths]
  );
  const cliSessions = useMemo(() => sessions.filter(isNovaCliSession), [sessions]);
  const visibleCliSessions = useMemo(
    () =>
      cliSessions.filter(
        (s) =>
          !isInternalChatSandboxPath(getSessionProjectPath(s)) &&
          !hiddenChatIdSet.has(s.conversationId) &&
          (!s.cliConversationId || !hiddenChatIdSet.has(s.cliConversationId)) &&
          !hiddenProjectSet.has(getSessionProjectPath(s).toLowerCase())
      ),
    [cliSessions, hiddenChatIdSet, hiddenProjectSet]
  );
  const activeAgentCount = useMemo(
    () =>
      visibleCliSessions.filter(
        (s) => s.status === "active" || s.status === "waiting_approval"
      ).length,
    [visibleCliSessions]
  );
  const activeAppSession = useMemo(() => {
    if (!showAppActivityInPill) return null;
    const now = Date.now();
    return (
      sessions.find((s) => {
        if (isNovaCliSession(s)) return false;
        if (s.status !== "active" && s.status !== "waiting_approval") return false;
        const ts = Date.parse(s.updatedAt);
        return Number.isNaN(ts) || now - ts < 5 * 60_000;
      }) ?? null
    );
  }, [sessions, showAppActivityInPill]);
  const isAnyAgentWorking = activeAgentCount > 0 || Boolean(activeAppSession);

  const allProjectPaths = [
    ...(snapshot.recentWorkspaces ?? []).map((workspace) => workspace.path),
    ...cliSessions.map((session) => getSessionProjectPath(session)),
    ...addedWorkspacePaths,
  ].reduce<string[]>((unique, path) => {
    if (
      path &&
      !isInternalChatSandboxPath(path) &&
      !unique.some((existing) => existing.toLowerCase() === path.toLowerCase())
    ) {
      unique.push(path);
    }
    return unique;
  }, []);

  const projectPaths = allProjectPaths.filter(
    (path) => !hiddenProjectPaths.some((hidden) => hidden.toLowerCase() === path.toLowerCase())
  );
  const activeWorkspacePath =
    (selectedWorkspacePath &&
    projectPaths.some((path) => path.toLowerCase() === selectedWorkspacePath.toLowerCase())
      ? selectedWorkspacePath
      : projectPaths[0]) ?? "";
  const activeWorkspaceName =
    snapshot.recentWorkspaces?.find(
      (workspace) => workspace.path.toLowerCase() === activeWorkspacePath.toLowerCase()
    )?.name ||
    pathBasename(activeWorkspacePath, "Agent");

  const workspaceSessions = visibleCliSessions.filter(
    (session) =>
      getSessionProjectPath(session).toLowerCase() === activeWorkspacePath.toLowerCase()
  );
  const selectedSession = isNewChatDraft
    ? null
    : selectedSessionId
      ? workspaceSessions.find((session) => session.conversationId === selectedSessionId) || null
      : workspaceSessions[0] || null;

  useEffect(() => {
    if (activeWorkspacePath && !isNewChatDraft && selectedSessionId && !selectedSession) {
      setSelectedSessionId(null);
      setIsNewChatDraft(true);
    }
  }, [activeWorkspacePath, isNewChatDraft, selectedSessionId, selectedSession?.conversationId]);

  useEffect(() => {
    if (
      !islandExpandedVisual ||
      islandMode !== "workspace" ||
      activeModuleTab !== "agents"
    ) {
      return;
    }
    const provider = selectedSession?.runtimeProvider ?? resolveDefaultAgentProvider(snapshot);
    if (!supportsLiveCliUsage(provider)) return;
    if (!getAgentDescriptor(snapshot, provider)?.available) return;
    void refreshAgentUsageIfStale(provider, 5 * 60_000, { background: true }).catch(() => {});
  }, [
    islandExpandedVisual,
    islandMode,
    activeModuleTab,
    selectedSession?.runtimeProvider,
    snapshot,
  ]);

  useLayoutEffect(() => {
    if (!projectMenuOpen) {
      setProjectMenuPosition(null);
      setProjectActionMenu(null);
      return;
    }
    const rect = projectSwitcherRef.current?.getBoundingClientRect();
    if (!rect) return;
    const rawHeight = projectMenuRef.current?.scrollHeight ?? 180;
    const desiredHeight = Math.min(280, rawHeight);
    const menuWidth = projectMenuRef.current?.offsetWidth || 260;
    const placement = computePopoverPlacement({
      triggerRect: rect,
      desiredHeight,
      menuWidth,
      viewportW: window.innerWidth,
      viewportH: window.innerHeight,
      gap: 8,
      margin: 8,
    });
    setProjectMenuPosition({
      top: placement.top,
      left: placement.left,
      maxHeight: Math.max(72, Math.min(280, placement.availableHeight)),
    });
  }, [projectMenuOpen, projectPaths.length]);

  useLayoutEffect(() => {
    if (!deleteProjectTarget) {
      setDeleteModalBounds(null);
      return;
    }
    const host = shellRef.current;
    if (!host) return;
    const updateBounds = () => {
      const rect = host.getBoundingClientRect();
      setDeleteModalBounds({
        left: rect.left,
        top: rect.top,
        width: rect.width,
        height: rect.height,
        borderRadius: window.getComputedStyle(host).borderRadius || "24px",
      });
    };
    updateBounds();
    window.addEventListener("resize", updateBounds);
    const observer = new ResizeObserver(updateBounds);
    observer.observe(host);
    return () => {
      window.removeEventListener("resize", updateBounds);
      observer.disconnect();
    };
  }, [deleteProjectTarget, shellRef]);

  useEffect(() => {
    if (!deleteProjectTarget) return;
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape" && !deletingProject) {
        event.preventDefault();
        event.stopPropagation();
        setDeleteProjectTarget(null);
      }
    };
    window.addEventListener("keydown", onKeyDown, true);
    return () => window.removeEventListener("keydown", onKeyDown, true);
  }, [deleteProjectTarget, deletingProject]);

  useIslandHoverRegion(projectMenuOpen, projectMenuRef, projectMenuPosition);
  useIslandHoverRegion(Boolean(projectActionMenu), projectSubmenuRef, projectActionMenu);

  useEffect(() => {
    if (!projectMenuOpen) return;
    const closeOnOutsidePointer = (event: PointerEvent) => {
      if (
        !projectSwitcherRef.current?.contains(event.target as Node) &&
        !projectMenuRef.current?.contains(event.target as Node) &&
        !projectSubmenuRef.current?.contains(event.target as Node)
      ) {
        setProjectActionMenu(null);
        setProjectMenuOpen(false);
      }
    };
    const closeOnEscape = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        if (projectActionMenu) {
          setProjectActionMenu(null);
        } else {
          setProjectMenuOpen(false);
        }
      }
    };
    document.addEventListener("pointerdown", closeOnOutsidePointer);
    document.addEventListener("keydown", closeOnEscape);
    return () => {
      document.removeEventListener("pointerdown", closeOnOutsidePointer);
      document.removeEventListener("keydown", closeOnEscape);
    };
  }, [projectActionMenu, projectMenuOpen]);

  useEffect(() => {
    if (pendingQuestionsCount > 0) return;
    let timer = 0;
    let cancelled = false;
    const focusComposer = (retries: number) => {
      if (cancelled) return;
      const input = document.querySelector<HTMLTextAreaElement>(
        ".nova-mission-full textarea.cockpit-input"
      );
      if (input) {
        input.focus({ preventScroll: true });
        const cursor = input.value.length;
        input.setSelectionRange(cursor, cursor);
      } else if (retries > 0) {
        timer = window.setTimeout(() => focusComposer(retries - 1), 40);
      }
    };
    timer = window.setTimeout(() => focusComposer(6), 30);
    return () => {
      cancelled = true;
      window.clearTimeout(timer);
    };
  }, [activeWorkspacePath, isNewChatDraft, pendingQuestionsCount, selectedSession?.conversationId]);

  const selectWorkspaceForMission = (workspacePath: string) => {
    if (isInternalChatSandboxPath(workspacePath)) {
      setProjectMenuOpen(false);
      return;
    }
    const savedPaths = readRecentProjectPaths();
    const nextSavedPaths = [
      workspacePath,
      ...savedPaths.filter((path) => path.toLowerCase() !== workspacePath.toLowerCase()),
    ];
    writeRecentProjectPaths(nextSavedPaths);
    setAddedWorkspacePaths(nextSavedPaths);
    setHiddenProjectPaths((hidden) => {
      const next = hidden.filter((path) => path.toLowerCase() !== workspacePath.toLowerCase());
      writeStoredStringList("nova_hidden_project_tabs", next);
      return next;
    });
    setSelectedWorkspacePath(workspacePath);
    setProjectMenuOpen(false);
    setSelectedSessionId(null);
    setIsNewChatDraft(true);
  };

  const closeProjectTab = (workspacePath: string) => {
    setProjectMenuOpen(false);
    for (const s of cliSessions) {
      if (
        getSessionProjectPath(s).toLowerCase() === workspacePath.toLowerCase() &&
        (s.status === "active" || s.status === "waiting_approval")
      ) {
        manuallyClosedIdsRef.current.add(s.conversationId);
        void novaApi.stopSession(s.conversationId);
      }
    }
    const nextHidden = [
      ...hiddenProjectPaths.filter((path) => path.toLowerCase() !== workspacePath.toLowerCase()),
      workspacePath,
    ];
    setHiddenProjectPaths(nextHidden);
    setAddedWorkspacePaths((paths) =>
      paths.filter((path) => path.toLowerCase() !== workspacePath.toLowerCase())
    );
    writeRecentProjectPaths(
      readRecentProjectPaths().filter((path) => path.toLowerCase() !== workspacePath.toLowerCase())
    );
    writeStoredStringList("nova_hidden_project_tabs", nextHidden);
    if (activeWorkspacePath.toLowerCase() === workspacePath.toLowerCase()) {
      const nextProject = projectPaths.find(
        (path) => path.toLowerCase() !== workspacePath.toLowerCase()
      );
      if (nextProject) selectWorkspaceForMission(nextProject);
      else {
        setSelectedWorkspacePath("");
        setSelectedSessionId(null);
        setIsNewChatDraft(false);
      }
    }
  };

  const confirmDeleteProject = async () => {
    if (!deleteProjectTarget || deletingProject) return;
    const target = deleteProjectTarget;
    setDeletingProject(true);
    try {
      markProjectDeletedFromMemory(target.path);
      closeProjectTab(target.path);
      await novaApi.forgetWorkspaceProject(target.path);
    } finally {
      setDeletingProject(false);
      setDeleteProjectTarget(null);
    }
  };

  const closeChatTab = (conversationId: string) => {
    const targetSession = cliSessions.find(
      (s) => s.conversationId === conversationId || s.cliConversationId === conversationId
    );
    if (
      targetSession &&
      (targetSession.status === "active" || targetSession.status === "waiting_approval")
    ) {
      manuallyClosedIdsRef.current.add(targetSession.conversationId);
      void novaApi.stopSession(targetSession.conversationId);
    }
    const idsToHide = [
      conversationId,
      ...(targetSession?.cliConversationId ? [targetSession.cliConversationId] : []),
    ];
    const nextHidden = [
      ...hiddenChatIds.filter((id) => !idsToHide.includes(id)),
      ...idsToHide,
    ];
    setHiddenChatIds(nextHidden);
    writeStoredStringList("nova_hidden_chat_tabs", nextHidden);
    if (selectedSessionId === conversationId || selectedSession?.conversationId === conversationId) {
      setSelectedSessionId(null);
      setIsNewChatDraft(true);
    }
  };

  const handleResumePastSession = (resumed: AgentSession) => {
    const resumedWorkspace = resumed.workspacePath?.trim();
    if (resumedWorkspace) {
      setHiddenProjectPaths((hidden) => {
        const next = hidden.filter(
          (path) => path.toLowerCase() !== resumedWorkspace.toLowerCase()
        );
        writeStoredStringList("nova_hidden_project_tabs", next);
        return next;
      });
      setAddedWorkspacePaths((paths) =>
        paths.some((path) => path.toLowerCase() === resumedWorkspace.toLowerCase())
          ? paths
          : [...paths, resumedWorkspace]
      );
      setSelectedWorkspacePath(resumedWorkspace);
    }
    const nextHidden = hiddenChatIds.filter(
      (id) => id !== resumed.conversationId && id !== resumed.cliConversationId
    );
    if (nextHidden.length !== hiddenChatIds.length) {
      setHiddenChatIds(nextHidden);
      try {
        localStorage.setItem("nova_hidden_chat_tabs", JSON.stringify(nextHidden));
      } catch {}
    }
    setIsNewChatDraft(false);
    setSelectedSessionId(resumed.conversationId);
    switchAgentsView("workspace");
  };

  const handleForkSession = async (session: AgentSession) => {
    if (forkingSessionId) return;
    setForkingSessionId(session.conversationId);
    try {
      const res = await novaApi.forkCliSession(
        session.cliConversationId || session.conversationId,
        session.workspacePath,
        session.runtimeProvider ?? "agy"
      );
      if (res.ok && res.session) {
        const forked = res.session;
        const nextHidden = hiddenChatIds.filter(
          (id) => id !== forked.conversationId && id !== forked.cliConversationId
        );
        if (nextHidden.length !== hiddenChatIds.length) {
          setHiddenChatIds(nextHidden);
          try {
            localStorage.setItem("nova_hidden_chat_tabs", JSON.stringify(nextHidden));
          } catch {}
        }
        setIsNewChatDraft(false);
        setSelectedSessionId(forked.conversationId);
      }
    } finally {
      setForkingSessionId(null);
    }
  };

  const addProjectFromFolder = async () => {
    setProjectMenuOpen(false);
    try {
      const { open } = await import("@tauri-apps/plugin-dialog");
      const selected = await withNativeDialog(() =>
        open({
          directory: true,
          multiple: false,
          title: "Select project folder",
        })
      );
      if (typeof selected === "string") selectWorkspaceForMission(selected);
    } catch {
      // The project picker remains available on the empty state if the native dialog cannot open.
    }
  };

  return {
    cliSessions,
    visibleCliSessions,
    activeAgentCount,
    activeAppSession,
    isAnyAgentWorking,
    selectedSessionId,
    setSelectedSessionId,
    isNewChatDraft,
    setIsNewChatDraft,
    forkingSessionId,
    hiddenProjectPaths,
    hiddenChatIds,
    projectMenuOpen,
    setProjectMenuOpen,
    projectMenuPosition,
    projectActionMenu,
    setProjectActionMenu,
    deleteProjectTarget,
    setDeleteProjectTarget,
    deletingProject,
    deleteModalBounds,
    projectSwitcherRef,
    projectMenuRef,
    projectSubmenuRef,
    projectPaths,
    activeWorkspacePath,
    activeWorkspaceName,
    workspaceSessions,
    selectedSession,
    selectWorkspaceForMission,
    closeProjectTab,
    confirmDeleteProject,
    closeChatTab,
    handleResumePastSession,
    handleForkSession,
    addProjectFromFolder,
  };
}
