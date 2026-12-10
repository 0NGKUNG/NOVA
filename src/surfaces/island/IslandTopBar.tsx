import React from "react";
import { Pin, Scan, Settings } from "lucide-react";
import { novaApi } from "../../lib/novaClient";
import type { FocusDurations, FocusPhase, FocusTimerState } from "../../lib/focusStore";
import type {
  AgentCompletionNotification,
  CalendarNotificationItem,
  DevEventNotification,
  NotificationFeed,
} from "../../lib/notifications";
import { NovaIcon } from "../../components/NovaIcons";
import { FocusPopover } from "../../components/FocusPopover";
import { NotificationsPopover } from "../../components/NotificationsPopover";
import { ISLAND_MODULE_TABS, IslandModuleTabId } from "./islandHelpers";

export interface IslandTopBarProps {
  topbarRef: React.RefObject<HTMLDivElement | null>;
  topbarTabsRef: React.RefObject<HTMLDivElement | null>;
  topbarControlsRef: React.RefObject<HTMLDivElement | null>;
  tabButtonRefs: React.MutableRefObject<Partial<Record<IslandModuleTabId, HTMLButtonElement | null>>>;
  tabInkRef: React.RefObject<HTMLSpanElement | null>;
  activeModuleTab: IslandModuleTabId;
  activeAgentCount: number;
  chatStreaming: boolean;
  activeWorkspacePath: string;
  isSelfDragSuppressed: () => boolean;
  onSelectTab: (tab: IslandModuleTabId) => void;
  focusPopoverOpen: boolean;
  onFocusPopoverOpenChange: (open: boolean) => void;
  focusState: FocusTimerState;
  focusDurations: FocusDurations;
  focusNowMs: number;
  onFocusStart: () => void;
  onFocusPause: () => void;
  onFocusReset: () => void;
  onFocusSkip: () => void;
  onFocusSelectPhase: (phase: FocusPhase) => void;
  onFocusChangeLabel: (label: string) => void;
  notiPopoverOpen: boolean;
  onNotiPopoverOpenChange: (open: boolean) => void;
  notificationFeed: NotificationFeed;
  nowTickMs: number;
  use12HourTime: boolean;
  onOpenAlertMode: () => void;
  onOpenCalendarEvent: (entry: CalendarNotificationItem) => void;
  onMarkCalendarDone: (entry: CalendarNotificationItem) => void;
  onSnoozeCalendar: (entry: CalendarNotificationItem) => void;
  onDismissCalendar: (entry: CalendarNotificationItem) => void;
  onOpenFocus: () => void;
  onDismissFocusCompletion: (id: string) => void;
  onOpenAgentSession: (entry: AgentCompletionNotification) => void;
  onDismissAgentCompletion: (id: string) => void;
  onOpenDevEvent: (entry: DevEventNotification) => void;
  onDismissDevEvent: (id: string) => void;
  onClearAllNotifications: () => void;
  snipBusy: boolean;
  onVisionSnip: () => void;
  islandPinned: boolean;
  onTogglePin: () => void;
}

export const IslandTopBar: React.FC<IslandTopBarProps> = ({
  topbarRef,
  topbarTabsRef,
  topbarControlsRef,
  tabButtonRefs,
  tabInkRef,
  activeModuleTab,
  activeAgentCount,
  chatStreaming,
  activeWorkspacePath,
  isSelfDragSuppressed,
  onSelectTab,
  focusPopoverOpen,
  onFocusPopoverOpenChange,
  focusState,
  focusDurations,
  focusNowMs,
  onFocusStart,
  onFocusPause,
  onFocusReset,
  onFocusSkip,
  onFocusSelectPhase,
  onFocusChangeLabel,
  notiPopoverOpen,
  onNotiPopoverOpenChange,
  notificationFeed,
  nowTickMs,
  use12HourTime,
  onOpenAlertMode,
  onOpenCalendarEvent,
  onMarkCalendarDone,
  onSnoozeCalendar,
  onDismissCalendar,
  onOpenFocus,
  onDismissFocusCompletion,
  onOpenAgentSession,
  onDismissAgentCompletion,
  onOpenDevEvent,
  onDismissDevEvent,
  onClearAllNotifications,
  snipBusy,
  onVisionSnip,
  islandPinned,
  onTogglePin,
}) => (
  <div ref={topbarRef} className="nova-island-topbar nova-instrument-topbar">
    <div className="nova-topbar-left">
      <div className="nova-brand-cluster" aria-hidden="true" />

      <div
        ref={topbarTabsRef}
        className="nova-island-module-tabs"
        role="tablist"
        aria-label="NOVA modules"
      >
        {ISLAND_MODULE_TABS.map((tab) => {
          const isActive = activeModuleTab === tab.id;
          return (
            <button
              key={tab.id}
              ref={(el) => {
                tabButtonRefs.current[tab.id] = el;
              }}
              type="button"
              role="tab"
              id={`island-module-tab-${tab.id}`}
              aria-selected={isActive}
              aria-controls={`island-module-panel-${tab.id}`}
              className={`nova-island-module-tab ${isActive ? "is-active" : ""}`}
              onClick={() => onSelectTab(tab.id)}
              onDragEnter={(e) => {
                if (isSelfDragSuppressed()) return;
                if (!e.dataTransfer?.types?.includes("Files")) return;
                if (
                  tab.id === "chat" ||
                  tab.id === "shelf" ||
                  (tab.id === "agents" && activeWorkspacePath)
                ) {
                  onSelectTab(tab.id);
                }
              }}
            >
              <NovaIcon name={tab.id} active={isActive} size={14} />
              <span>{tab.label}</span>
              {tab.id === "agents" && activeAgentCount > 0 && (
                <span className="nova-module-tab-badge">{activeAgentCount}</span>
              )}
              {tab.id === "chat" && chatStreaming && (
                <span className="nova-chat-tab-streaming-dot" aria-label="Streaming" />
              )}
            </button>
          );
        })}
        <span ref={tabInkRef} className="nova-module-tab-ink" aria-hidden="true" />
      </div>
    </div>

    <div ref={topbarControlsRef} className="nova-header-controls">
      <FocusPopover
        open={focusPopoverOpen}
        onOpenChange={onFocusPopoverOpenChange}
        state={focusState}
        durations={focusDurations}
        nowMs={focusNowMs}
        onStart={onFocusStart}
        onPause={onFocusPause}
        onReset={onFocusReset}
        onSkip={onFocusSkip}
        onSelectPhase={onFocusSelectPhase}
        onChangeLabel={onFocusChangeLabel}
      />

      <NotificationsPopover
        open={notiPopoverOpen}
        onOpenChange={onNotiPopoverOpenChange}
        feed={notificationFeed}
        nowMs={nowTickMs}
        use12Hour={use12HourTime}
        onOpenAlertMode={onOpenAlertMode}
        onOpenCalendarEvent={onOpenCalendarEvent}
        onMarkCalendarDone={onMarkCalendarDone}
        onSnoozeCalendar={onSnoozeCalendar}
        onDismissCalendar={onDismissCalendar}
        onOpenFocus={onOpenFocus}
        onDismissFocusCompletion={onDismissFocusCompletion}
        onOpenAgentSession={onOpenAgentSession}
        onDismissAgentCompletion={onDismissAgentCompletion}
        onOpenDevEvent={onOpenDevEvent}
        onDismissDevEvent={onDismissDevEvent}
        onClearAll={onClearAllNotifications}
      />

      <button
        type="button"
        className={`nova-icon-btn nova-snip-btn ${snipBusy ? "is-busy" : ""}`}
        title="Vision Snip (capture region)"
        aria-label="Vision Snip"
        disabled={snipBusy}
        onClick={(e) => {
          e.stopPropagation();
          onVisionSnip();
        }}
      >
        <Scan size={14} />
      </button>

      <button
        type="button"
        className="nova-icon-btn"
        title="NOVA Settings"
        aria-label="Open NOVA Settings"
        onClick={(e) => {
          e.stopPropagation();
          void novaApi.openHubWindow();
        }}
      >
        <Settings size={14} />
      </button>

      <button
        type="button"
        className={`nova-icon-btn nova-pin-btn ${islandPinned ? "is-pinned" : ""}`}
        title={islandPinned ? "Unpin Island" : "Pin Island open"}
        aria-label={islandPinned ? "Unpin Island" : "Pin Island open"}
        aria-pressed={islandPinned}
        onClick={(e) => {
          e.stopPropagation();
          onTogglePin();
        }}
      >
        <Pin size={14} fill={islandPinned ? "currentColor" : "none"} />
      </button>
    </div>
  </div>
);
