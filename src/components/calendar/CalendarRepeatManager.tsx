import React from "react";
import type { CalendarItem, CalendarRepeatSlot, CalendarWeekStart } from "../../types";
import {
  CALENDAR_COLORS,
  formatRepeatBadge,
  formatTimeSpan,
  FULL_DAYS,
  getTimeSortMinutes,
} from "../../lib/calendarStore";
import { RepeatSubtabIcon } from "../NovaIcons";

export type RepeatGroupMode = "tag" | "day";

export interface CalendarRepeatManagerProps {
  repeatingItems: CalendarItem[];
  repFilterTag: string;
  repGroupMode: RepeatGroupMode;
  calendarTags: string[];
  countedDotTags: string[];
  dayOrder: number[];
  weekStart: CalendarWeekStart;
  use12Hour: boolean;
  onSetRepFilterTag: (tag: string) => void;
  onSetRepGroupMode: (mode: RepeatGroupMode) => void;
  onToggleTagDotCount: (tag: string) => void;
  onOpenRepeatModal: (item: CalendarItem) => void;
}

export const CalendarRepeatManager: React.FC<CalendarRepeatManagerProps> = ({
  repeatingItems,
  repFilterTag,
  repGroupMode,
  calendarTags,
  countedDotTags,
  dayOrder,
  weekStart,
  use12Hour,
  onSetRepFilterTag,
  onSetRepGroupMode,
  onToggleTagDotCount,
  onOpenRepeatModal,
}) => (
  <div className="nova-cal-repeat-wrap">
    <div className="nova-cal-repeat-bar">
      <div className="nova-cal-tag-filters">
        <button
          type="button"
          className={`nova-cal-tag-filter ${repFilterTag === "All" ? "is-active" : ""}`}
          onClick={() => onSetRepFilterTag("All")}
        >
          All
        </button>
        {calendarTags.map((tg) => {
          const isCounted = countedDotTags.some(
            (t) => t.toLowerCase() === tg.toLowerCase()
          );
          return (
            <button
              key={tg}
              type="button"
              className={`nova-cal-tag-filter ${repFilterTag === tg ? "is-active" : ""}`}
              onClick={() => onSetRepFilterTag(tg)}
            >
              {isCounted && <span className="nova-cal-tag-filter-dot" aria-hidden="true" />}
              <span>{tg}</span>
            </button>
          );
        })}
      </div>

      <div className="nova-cal-seg-group">
        <button
          type="button"
          className={`nova-cal-seg-btn ${repGroupMode === "tag" ? "is-active" : ""}`}
          onClick={() => onSetRepGroupMode("tag")}
        >
          By Tag
        </button>
        <button
          type="button"
          className={`nova-cal-seg-btn ${repGroupMode === "day" ? "is-active" : ""}`}
          onClick={() => onSetRepGroupMode("day")}
        >
          By Day
        </button>
      </div>
    </div>

    <div className="nova-cal-day-scroll nova-cal-repeat-scroll">
      {repFilterTag !== "All" && (repeatingItems.length === 0 || repGroupMode === "day") && (() => {
        const isCounted = countedDotTags.some(
          (t) => t.toLowerCase() === repFilterTag.toLowerCase()
        );
        return (
          <div className="nova-cal-repeat-group-hdr-row is-standalone">
            <span className="nova-cal-repeat-group-title">
              {repFilterTag} · {repeatingItems.length}
            </span>
            <button
              type="button"
              role="switch"
              aria-checked={isCounted}
              className={`nova-cal-dot-toggle ${isCounted ? "is-on" : ""}`}
              title="Count this tag's tasks as dots on the Calendar month view"
              onClick={() => onToggleTagDotCount(repFilterTag)}
            >
              <span>Count on calendar</span>
              <span className="nova-cal-mini-switch" aria-hidden="true">
                <span className="nova-cal-mini-switch-thumb" />
              </span>
            </button>
          </div>
        );
      })()}
      {repeatingItems.length === 0 ? (
        <div className="nova-cal-empty">
          <span className="nova-cal-empty-ico" aria-hidden="true">
            <RepeatSubtabIcon active={false} size={15} />
          </span>
          <span>
            No repeating schedules{repFilterTag !== "All" ? ` in "${repFilterTag}"` : ""}
          </span>
        </div>
      ) : repGroupMode === "tag" ? (
        (repFilterTag === "All" ? calendarTags : [repFilterTag]).map((tg) => {
          const group = repeatingItems.filter((it) => {
            const resolvedTag =
              it.tag && calendarTags.includes(it.tag) ? it.tag : calendarTags[0];
            return resolvedTag === tg;
          });
          if (group.length === 0) return null;
          const isCounted = countedDotTags.some(
            (t) => t.toLowerCase() === tg.toLowerCase()
          );
          return (
            <React.Fragment key={tg}>
              <div className="nova-cal-repeat-group-hdr-row">
                <span className="nova-cal-repeat-group-title">
                  {tg} · {group.length}
                </span>
                <button
                  type="button"
                  role="switch"
                  aria-checked={isCounted}
                  className={`nova-cal-dot-toggle ${isCounted ? "is-on" : ""}`}
                  title="Count this tag's tasks as dots on the Calendar month view"
                  onClick={() => onToggleTagDotCount(tg)}
                >
                  <span>Count on calendar</span>
                  <span className="nova-cal-mini-switch" aria-hidden="true">
                    <span className="nova-cal-mini-switch-thumb" />
                  </span>
                </button>
              </div>
              {group.map((it) => (
                <div
                  key={it.id}
                  className="nova-cal-repeat-row"
                  role="button"
                  tabIndex={0}
                  onClick={() => onOpenRepeatModal(it)}
                  onKeyDown={(e) => {
                    if (e.key === "Enter" || e.key === " ") {
                      e.preventDefault();
                      onOpenRepeatModal(it);
                    }
                  }}
                >
                  <div className="nova-cal-repeat-row-left">
                    <span
                      className="nova-cal-repeat-dot"
                      style={{ background: it.color || CALENDAR_COLORS[1] }}
                    />
                    <div className="nova-cal-repeat-copy">
                      <div className="nova-cal-repeat-title">{it.title}</div>
                      <div className="nova-cal-repeat-slots">
                        {(it.slots ?? []).map((slot, idx) => (
                          <div key={idx} className="nova-cal-slot-line">
                            <span className="nova-cal-slot-days">
                              {formatRepeatBadge(slot.days, weekStart)}
                            </span>
                            <span className="nova-cal-slot-time">
                              {formatTimeSpan(slot.start, slot.end, use12Hour) || "All day"}
                            </span>
                            {slot.note && (
                              <span className="nova-cal-slot-note">{slot.note}</span>
                            )}
                          </div>
                        ))}
                      </div>
                    </div>
                  </div>
                  <span className={`nova-cal-repeat-sync ${it.gcal ? "is-gcal" : ""}`}>
                    {it.gcal ? "GCal" : "Local"}
                  </span>
                </div>
              ))}
            </React.Fragment>
          );
        })
      ) : (
        dayOrder.map((dow) => {
          const entries: Array<{ item: CalendarItem; slot: CalendarRepeatSlot; idx: number }> = [];
          repeatingItems.forEach((it) => {
            (it.slots ?? []).forEach((slot, idx) => {
              if (slot.days.includes(dow)) entries.push({ item: it, slot, idx });
            });
          });
          if (entries.length === 0) return null;
          entries.sort(
            (a, b) => getTimeSortMinutes(a.slot.start) - getTimeSortMinutes(b.slot.start)
          );
          return (
            <React.Fragment key={dow}>
              <div className="nova-cal-repeat-group-hdr-row">
                <span className="nova-cal-repeat-group-title">
                  {FULL_DAYS[dow]} · {entries.length}
                </span>
              </div>
              {entries.map(({ item: it, slot, idx }) => {
                const resolvedTag =
                  it.tag && calendarTags.includes(it.tag) ? it.tag : calendarTags[0];
                return (
                  <div
                    key={`${it.id}:${idx}:${dow}`}
                    className="nova-cal-repeat-row"
                    role="button"
                    tabIndex={0}
                    onClick={() => onOpenRepeatModal(it)}
                    onKeyDown={(e) => {
                      if (e.key === "Enter" || e.key === " ") {
                        e.preventDefault();
                        onOpenRepeatModal(it);
                      }
                    }}
                  >
                    <div className="nova-cal-repeat-row-left">
                      <span
                        className="nova-cal-repeat-dot"
                        style={{ background: it.color || CALENDAR_COLORS[1] }}
                      />
                      <div className="nova-cal-repeat-copy">
                        <div className="nova-cal-repeat-title">{it.title}</div>
                        <div className="nova-cal-repeat-slots">
                          <div className="nova-cal-slot-line">
                            {resolvedTag && (
                              <span className="nova-cal-slot-days">{resolvedTag}</span>
                            )}
                            <span className="nova-cal-slot-time">
                              {formatTimeSpan(slot.start, slot.end, use12Hour) || "All day"}
                            </span>
                            {slot.note && (
                              <span className="nova-cal-slot-note">{slot.note}</span>
                            )}
                          </div>
                        </div>
                      </div>
                    </div>
                    <span className={`nova-cal-repeat-sync ${it.gcal ? "is-gcal" : ""}`}>
                      {it.gcal ? "GCal" : "Local"}
                    </span>
                  </div>
                );
              })}
            </React.Fragment>
          );
        })
      )}
    </div>
  </div>
);
