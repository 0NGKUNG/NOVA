import React, { useRef } from "react";
import { createPortal } from "react-dom";
import {
  Bell,
  BellRing,
  Check,
  Clock,
  ExternalLink,
  FolderGit2,
  Timer,
  X,
} from "lucide-react";
import { novaApi } from "../lib/novaClient";
import { notifyIslandPopoverSelect } from "../lib/islandHover";
import { formatTimeSpan } from "../lib/calendarStore";
import {
  AgentCompletionNotification,
  CalendarNotificationItem,
  DevEventNotification,
  FocusCompletionNotification,
  formatCalendarCountdown,
  formatRelativeAgo,
  NotificationFeed,
} from "../lib/notifications";
import { useIslandPopover } from "./IslandPopover";

interface NotificationsPopoverProps {
  open: boolean;
  onOpenChange: (next: boolean) => void;
  feed: NotificationFeed;
  nowMs: number;
  use12Hour: boolean;
  onOpenAlertMode: () => void;
  onOpenCalendarEvent: (entry: CalendarNotificationItem) => void;
  onMarkCalendarDone: (entry: CalendarNotificationItem) => void;
  onSnoozeCalendar: (entry: CalendarNotificationItem) => void;
  onDismissCalendar: (entry: CalendarNotificationItem) => void;
  onOpenFocus?: () => void;
  onDismissFocusCompletion?: (id: string) => void;
  onOpenAgentSession: (entry: AgentCompletionNotification) => void;
  onDismissAgentCompletion: (id: string) => void;
  onOpenDevEvent?: (entry: DevEventNotification) => void;
  onDismissDevEvent?: (id: string) => void;
  onClearAll: () => void;
}

export const NotificationsPopover: React.FC<NotificationsPopoverProps> = ({
  open,
  onOpenChange,
  feed,
  nowMs,
  use12Hour,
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
  onClearAll,
}) => {
  const wrapRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);

  const position = useIslandPopover({
    open,
    onClose: () => onOpenChange(false),
    containerRef: wrapRef,
    menuRef,
    triggerSelector: ".nova-noti-trigger-btn",
    align: "right",
    preferMoreSpace: true,
    dockRightOfSelector: ".nova-island-shell",
    dockRightPreferredWidth: 356,
    dockRightMinWidth: 300,
    dockRightGap: 10,
    captureEscape: true,
    measureWidth: () => 348,
    measureHeight: () => {
      if (feed.items.length === 0) return 156;
      const rowsHeight = Math.min(340, feed.items.length * 78 + 20);
      return 44 + rowsHeight;
    },
    deps: [feed.items.length],
  });

  const countLabel = feed.totalCount > 99 ? "99+" : String(feed.totalCount);
  const hasUrgent = feed.urgentCount > 0;

  return (
    <div ref={wrapRef} className="nova-noti-trigger-wrap">
      <button
        type="button"
        className={`nova-noti-trigger-btn ${open ? "is-open" : ""} ${
          feed.totalCount > 0 ? "has-items" : ""
        } ${hasUrgent ? "is-urgent" : ""}`}
        aria-haspopup="dialog"
        aria-expanded={open}
        aria-label={
          feed.totalCount > 0 ? `Notifications (${feed.totalCount})` : "Notifications"
        }
        title={
          feed.totalCount > 0
            ? `Notifications (${feed.totalCount})`
            : "Notifications"
        }
        onClick={(e) => {
          e.stopPropagation();
          onOpenChange(!open);
        }}
      >
        {hasUrgent ? <BellRing size={13} /> : <Bell size={13} />}
        {feed.totalCount > 0 && (
          <span className="nova-noti-trigger-count">{countLabel}</span>
        )}
      </button>

      {open &&
        createPortal(
          <div
            ref={menuRef}
            className={`nova-noti-popover is-portaled ${
              position?.dockedSide === "right" ? "is-docked-right" : ""
            }`}
            role="dialog"
            aria-label="Notifications"
            data-nova-island-hover-region={position ? "true" : undefined}
            style={{
              top: `${position?.top ?? -10000}px`,
              left: `${position?.left ?? 8}px`,
              width: position?.width ? `${position.width}px` : "348px",
              maxHeight: position ? `${position.maxHeight}px` : undefined,
              visibility: position ? "visible" : "hidden",
            }}
            onClick={(e) => e.stopPropagation()}
          >
            <div className="nova-noti-popover-head">
              <div className={`nova-noti-popover-title ${hasUrgent ? "is-urgent" : ""}`}>
                {hasUrgent ? <BellRing size={13} /> : <Bell size={13} />}
                <span>Notifications</span>
                {feed.totalCount > 0 && (
                  <span
                    className={`nova-noti-head-badge ${hasUrgent ? "is-urgent" : ""}`}
                  >
                    {countLabel}
                  </span>
                )}
              </div>
              <div className="nova-noti-head-actions">
                {feed.dismissibleCount > 0 && (
                  <button
                    type="button"
                    className="nova-noti-clear-btn"
                    onClick={() => onClearAll()}
                  >
                    Clear
                  </button>
                )}
                <button
                  type="button"
                  className="nova-noti-close-btn"
                  aria-label="Close notifications"
                  title="Close notifications"
                  onClick={(e) => {
                    notifyIslandPopoverSelect(e);
                    onOpenChange(false);
                  }}
                >
                  <X size={13} />
                </button>
              </div>
            </div>

            <div className="nova-noti-list">
              {feed.items.length === 0 ? (
                <div className="nova-noti-empty">
                  <span className="nova-noti-empty-icon" aria-hidden="true">
                    <Bell size={15} />
                  </span>
                  <span>No notifications</span>
                </div>
              ) : (
                feed.items.map((entry) => {
                  if (entry.kind === "question") {
                    const q = entry.question;
                    const promptPreview =
                      q.questions?.[0]?.question || "Needs your choice";
                    return (
                      <div
                        key={entry.id}
                        className="nova-noti-item is-urgent"
                        role="button"
                        tabIndex={0}
                        onClick={(e) => {
                          notifyIslandPopoverSelect(e);
                          onOpenChange(false);
                          onOpenAlertMode();
                        }}
                        onKeyDown={(e) => {
                          if (e.key === "Enter" || e.key === " ") {
                            e.preventDefault();
                            onOpenChange(false);
                            onOpenAlertMode();
                          }
                        }}
                      >
                        <span className="nova-noti-dot is-urgent" aria-hidden="true" />
                        <div className="nova-noti-item-body">
                          <div className="nova-noti-item-top">
                            <span className="nova-noti-item-title">Needs Your Choice</span>
                            <span className="nova-noti-pill is-urgent">Action</span>
                          </div>
                          <div className="nova-noti-item-sub">{promptPreview}</div>
                          {q.workspaceName && (
                            <div className="nova-noti-item-meta">
                              <FolderGit2 size={10} />
                              <span>{q.workspaceName}</span>
                            </div>
                          )}
                        </div>
                      </div>
                    );
                  }

                  if (entry.kind === "approval") {
                    const a = entry.approval;
                    const detail = a.commandLine || a.targetFile || a.toolName;
                    return (
                      <div
                        key={entry.id}
                        className="nova-noti-item is-urgent"
                        role="button"
                        tabIndex={0}
                        onClick={(e) => {
                          notifyIslandPopoverSelect(e);
                          onOpenChange(false);
                          onOpenAlertMode();
                        }}
                        onKeyDown={(e) => {
                          if (e.key === "Enter" || e.key === " ") {
                            e.preventDefault();
                            onOpenChange(false);
                            onOpenAlertMode();
                          }
                        }}
                      >
                        <span className="nova-noti-dot is-urgent" aria-hidden="true" />
                        <div className="nova-noti-item-body">
                          <div className="nova-noti-item-top">
                            <span className="nova-noti-item-title">
                              {a.toolName || "Approval Needed"}
                            </span>
                            <span className="nova-noti-pill is-urgent">
                              {a.risk?.level || "review"}
                            </span>
                          </div>
                          {detail && <div className="nova-noti-item-sub">{detail}</div>}
                          {a.workspaceName && (
                            <div className="nova-noti-item-meta">
                              <FolderGit2 size={10} />
                              <span>{a.workspaceName}</span>
                            </div>
                          )}
                        </div>
                      </div>
                    );
                  }

                  if (entry.kind === "calendar") {
                    const span = formatTimeSpan(entry.start, entry.end, use12Hour);
                    const countdown = formatCalendarCountdown(
                      entry.minutesUntilStart,
                      entry.status
                    );
                    return (
                      <div
                        key={entry.id}
                        className={`nova-noti-item is-calendar ${
                          entry.status === "now" ? "is-now" : ""
                        }`}
                        role="button"
                        tabIndex={0}
                        onClick={(e) => {
                          notifyIslandPopoverSelect(e);
                          onOpenChange(false);
                          onOpenCalendarEvent(entry);
                        }}
                        onKeyDown={(e) => {
                          if (e.key === "Enter" || e.key === " ") {
                            e.preventDefault();
                            onOpenChange(false);
                            onOpenCalendarEvent(entry);
                          }
                        }}
                      >
                        <span
                          className="nova-noti-dot"
                          style={{ backgroundColor: entry.color }}
                          aria-hidden="true"
                        />
                        <div className="nova-noti-item-body">
                          <div className="nova-noti-item-top">
                            <span className="nova-noti-item-title">{entry.title}</span>
                            <span
                              className={`nova-noti-pill ${
                                entry.status === "now" ? "is-now" : "is-calendar"
                              }`}
                            >
                              {countdown}
                            </span>
                          </div>
                          <div className="nova-noti-item-meta">
                            <span>{span}</span>
                            {entry.tag && (
                              <>
                                <span aria-hidden="true">·</span>
                                <span>{entry.tag}</span>
                              </>
                            )}
                          </div>
                          <div
                            className="nova-noti-actions"
                            onClick={(e) => e.stopPropagation()}
                          >
                            {entry.url && (
                              <button
                                type="button"
                                className="nova-noti-action-btn is-primary"
                                title="Open link"
                                onClick={() => {
                                  if (entry.url) void novaApi.openExternalUrl(entry.url);
                                }}
                              >
                                <ExternalLink size={10} />
                                <span>Open</span>
                              </button>
                            )}
                            <button
                              type="button"
                              className="nova-noti-action-btn"
                              title="Mark done"
                              onClick={() => onMarkCalendarDone(entry)}
                            >
                              <Check size={10} />
                              <span>Done</span>
                            </button>
                            <button
                              type="button"
                              className="nova-noti-action-btn"
                              title="Snooze 5 minutes"
                              onClick={() => onSnoozeCalendar(entry)}
                            >
                              <Clock size={10} />
                              <span>5m</span>
                            </button>
                            <button
                              type="button"
                              className="nova-noti-dismiss-btn"
                              title="Dismiss reminder"
                              aria-label={`Dismiss ${entry.title}`}
                              onClick={() => onDismissCalendar(entry)}
                            >
                              <X size={11} />
                            </button>
                          </div>
                        </div>
                      </div>
                    );
                  }

                  if (entry.kind === "focus_done") {
                    const f: FocusCompletionNotification = entry;
                    return (
                      <div
                        key={f.id}
                        className="nova-noti-item is-focus"
                        role="button"
                        tabIndex={0}
                        onClick={(e) => {
                          notifyIslandPopoverSelect(e);
                          onOpenChange(false);
                          onOpenFocus?.();
                        }}
                        onKeyDown={(e) => {
                          if (e.key === "Enter" || e.key === " ") {
                            e.preventDefault();
                            onOpenChange(false);
                            onOpenFocus?.();
                          }
                        }}
                      >
                        <span className="nova-noti-dot" aria-hidden="true" />
                        <div className="nova-noti-item-body">
                          <div className="nova-noti-item-top">
                            <span className="nova-noti-item-title">{f.title}</span>
                            <div className="nova-noti-item-right">
                              <span className="nova-noti-pill is-calendar">Focus</span>
                              <button
                                type="button"
                                className="nova-noti-dismiss-btn"
                                title="Dismiss"
                                aria-label={`Dismiss ${f.title}`}
                                onClick={(e) => {
                                  e.stopPropagation();
                                  onDismissFocusCompletion?.(f.id);
                                }}
                              >
                                <X size={11} />
                              </button>
                            </div>
                          </div>
                          <div className="nova-noti-item-sub">{f.summary}</div>
                          <div className="nova-noti-item-meta">
                            <Timer size={10} />
                            <span>Novadoro</span>
                            <span aria-hidden="true">·</span>
                            <span>{formatRelativeAgo(f.timestampMs, nowMs)}</span>
                          </div>
                        </div>
                      </div>
                    );
                  }

                  if (entry.kind === "dev_event") {
                    const d: DevEventNotification = entry;
                    const isErr = d.tone === "error";
                    return (
                      <div
                        key={d.id}
                        className={`nova-noti-item ${isErr ? "is-urgent" : "is-done"}`}
                        role="button"
                        tabIndex={0}
                        onClick={(e) => {
                          notifyIslandPopoverSelect(e);
                          onOpenChange(false);
                          onOpenDevEvent?.(d);
                        }}
                        onKeyDown={(e) => {
                          if (e.key === "Enter" || e.key === " ") {
                            e.preventDefault();
                            onOpenChange(false);
                            onOpenDevEvent?.(d);
                          }
                        }}
                      >
                        <span
                          className={`nova-noti-dot ${isErr ? "is-urgent" : "is-done"}`}
                          aria-hidden="true"
                        />
                        <div className="nova-noti-item-body">
                          <div className="nova-noti-item-top">
                            <span className="nova-noti-item-title">{d.title}</span>
                            <div className="nova-noti-item-right">
                              <span
                                className={`nova-noti-pill ${
                                  isErr ? "is-urgent" : "is-done"
                                }`}
                              >
                                {d.actionLabel || "Dev"}
                              </span>
                              <button
                                type="button"
                                className="nova-noti-dismiss-btn"
                                title="Dismiss"
                                aria-label={`Dismiss ${d.title}`}
                                onClick={(e) => {
                                  e.stopPropagation();
                                  onDismissDevEvent?.(d.id);
                                }}
                              >
                                <X size={11} />
                              </button>
                            </div>
                          </div>
                          <div className="nova-noti-item-sub">{d.summary}</div>
                          <div className="nova-noti-item-meta">
                            <span>Dev</span>
                            <span aria-hidden="true">·</span>
                            <span>{formatRelativeAgo(d.timestampMs, nowMs)}</span>
                          </div>
                        </div>
                      </div>
                    );
                  }

                  return (
                    <div
                      key={entry.id}
                      className="nova-noti-item is-done"
                      role="button"
                      tabIndex={0}
                      onClick={(e) => {
                        notifyIslandPopoverSelect(e);
                        onOpenChange(false);
                        onOpenAgentSession(entry);
                      }}
                      onKeyDown={(e) => {
                        if (e.key === "Enter" || e.key === " ") {
                          e.preventDefault();
                          onOpenChange(false);
                          onOpenAgentSession(entry);
                        }
                      }}
                    >
                      <span className="nova-noti-dot is-done" aria-hidden="true" />
                      <div className="nova-noti-item-body">
                        <div className="nova-noti-item-top">
                          <span className="nova-noti-item-title">{entry.title}</span>
                          <div className="nova-noti-item-right">
                            <span className="nova-noti-pill is-done">Done</span>
                            <button
                              type="button"
                              className="nova-noti-dismiss-btn"
                              title="Dismiss"
                              aria-label={`Dismiss ${entry.title}`}
                              onClick={(e) => {
                                e.stopPropagation();
                                onDismissAgentCompletion(entry.id);
                              }}
                            >
                              <X size={11} />
                            </button>
                          </div>
                        </div>
                        <div className="nova-noti-item-sub">
                          {entry.summary || "Turn finished"}
                        </div>
                        <div className="nova-noti-item-meta">
                          <FolderGit2 size={10} />
                          <span>{entry.workspaceName || "Workspace"}</span>
                          <span aria-hidden="true">·</span>
                          <span>{formatRelativeAgo(entry.timestampMs, nowMs)}</span>
                        </div>
                      </div>
                    </div>
                  );
                })
              )}
            </div>
          </div>,
          document.body
        )}
    </div>
  );
};
