import React from "react";
import { CalendarCheck2, ExternalLink } from "lucide-react";
import { novaApi } from "../../lib/novaClient";
import {
  CALENDAR_COLORS,
  type CalendarOccurrence,
  extractNoteUrl,
  formatTimeSpan,
  SHORT_DAYS,
} from "../../lib/calendarStore";
import { RepeatSubtabIcon } from "../NovaIcons";

export interface CalendarAgendaListProps {
  occurrences: CalendarOccurrence[];
  focusedDateObj: Date;
  focusedDateKey: string;
  use12Hour: boolean;
  compact: boolean;
  onSelectOccurrence: (occ: CalendarOccurrence, dateKey: string) => void;
  onToggleDone: (itemId: string, doneKey: string) => void;
}

export const CalendarAgendaList: React.FC<CalendarAgendaListProps> = ({
  occurrences,
  focusedDateObj,
  focusedDateKey,
  use12Hour,
  compact,
  onSelectOccurrence,
  onToggleDone,
}) => {
  if (occurrences.length === 0) {
    return (
      <div className="nova-cal-empty">
        <span className="nova-cal-empty-ico" aria-hidden="true">
          <CalendarCheck2 size={16} />
        </span>
        <span>Nothing scheduled for {SHORT_DAYS[focusedDateObj.getDay()]}</span>
      </div>
    );
  }

  return (
    <>
      {occurrences.map((occ) => {
        const it = occ.item;
        const isDone = Boolean(it.doneDates?.[occ.doneKey]);
        const timeStr = formatTimeSpan(occ.start, occ.end, use12Hour);
        const noteUrl = extractNoteUrl(occ.note);
        const chkColor = it.color || CALENDAR_COLORS[0];
        return (
          <div
            key={`${it.id}:${occ.slotIdx}`}
            className="nova-cal-row"
            role="button"
            tabIndex={0}
            onClick={() => onSelectOccurrence(occ, focusedDateKey)}
            onKeyDown={(e) => {
              if (e.key === "Enter" || e.key === " ") {
                e.preventDefault();
                onSelectOccurrence(occ, focusedDateKey);
              }
            }}
          >
            <div className="nova-cal-row-main">
              <button
                type="button"
                className={`nova-cal-check ${isDone ? "is-checked" : ""}`}
                style={
                  {
                    "--chk": chkColor,
                    "--chk-border": `${chkColor}99`,
                    "--chk-hover": `${chkColor}26`,
                  } as React.CSSProperties
                }
                aria-label={isDone ? `Mark ${it.title} not done` : `Mark ${it.title} done`}
                onClick={(e) => {
                  e.stopPropagation();
                  onToggleDone(it.id, occ.doneKey);
                }}
              >
                <span className="nova-cal-check-box">
                  <svg
                    className="nova-cal-check-svg"
                    width="10"
                    height="10"
                    viewBox="0 0 12 12"
                    fill="none"
                    stroke="#08080b"
                    strokeWidth="2.2"
                    strokeLinecap="round"
                    strokeLinejoin="round"
                  >
                    <path d="M2.2 6.3 4.8 8.9 9.8 3.5" />
                  </svg>
                </span>
              </button>

              {timeStr && (
                <span className={`nova-cal-row-time ${compact ? "is-compact" : ""}`}>
                  {compact ? occ.start : timeStr}
                </span>
              )}

              <span className={`nova-cal-row-title ${isDone ? "is-done" : ""}`}>{it.title}</span>

              {!compact && occ.note && !noteUrl && (
                <span className="nova-cal-row-note">· {occ.note}</span>
              )}
            </div>

            <div className="nova-cal-row-trail">
              {occ.isRep && (
                <span className="nova-cal-repeat-mark" title="Repeating">
                  <RepeatSubtabIcon active={false} size={12} />
                </span>
              )}
              {noteUrl && (
                <button
                  type="button"
                  className="nova-cal-row-link"
                  onClick={(e) => {
                    e.stopPropagation();
                    void novaApi.openExternalUrl(noteUrl);
                  }}
                >
                  Open <ExternalLink size={10} />
                </button>
              )}
            </div>
          </div>
        );
      })}
    </>
  );
};
