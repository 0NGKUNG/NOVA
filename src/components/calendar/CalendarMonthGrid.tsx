import React from "react";
import type { CalendarItem } from "../../types";
import {
  type CalendarOccurrence,
  getCalendarDotsForDate,
  SHORT_DAY_2,
  SHORT_DAYS,
  SHORT_MONTHS,
} from "../../lib/calendarStore";
import { CalendarAgendaList } from "./CalendarAgendaList";

export interface CalendarMonthCell {
  key: string;
  day: number;
  muted: boolean;
}

export interface CalendarMonthGridProps {
  monthCells: CalendarMonthCell[];
  dayOrder: number[];
  todayKey: string;
  focusedDateKey: string;
  focusedDateObj: Date;
  relativeDayLabel: string;
  items: CalendarItem[];
  countedDotTags: string[];
  calendarTags: string[];
  focusedOccurrences: CalendarOccurrence[];
  use12Hour: boolean;
  onFocusDate: (key: string) => void;
  onSelectOccurrence: (occ: CalendarOccurrence, dateKey: string) => void;
  onToggleDone: (itemId: string, doneKey: string) => void;
}

export const CalendarMonthGrid: React.FC<CalendarMonthGridProps> = ({
  monthCells,
  dayOrder,
  todayKey,
  focusedDateKey,
  focusedDateObj,
  relativeDayLabel,
  items,
  countedDotTags,
  calendarTags,
  focusedOccurrences,
  use12Hour,
  onFocusDate,
  onSelectOccurrence,
  onToggleDone,
}) => (
  <div className={`nova-cal-month-wrap ${monthCells.length > 35 ? "is-six-weeks" : ""}`}>
    <div className="nova-cal-month-grid-pane">
      <div className="nova-cal-month-head">
        {dayOrder.map((dow) => (
          <span key={dow}>{SHORT_DAY_2[dow]}</span>
        ))}
      </div>
      <div className="nova-cal-month-grid">
        {monthCells.map((cell) => {
          const isToday = cell.key === todayKey;
          const isSelected = cell.key === focusedDateKey;
          const dots = getCalendarDotsForDate(items, cell.key, countedDotTags, calendarTags);
          return (
            <button
              key={cell.key}
              type="button"
              className={`nova-cal-month-day ${cell.muted ? "is-muted" : ""} ${
                isToday ? "is-today" : ""
              } ${isSelected ? "is-selected" : ""}`}
              onClick={() => onFocusDate(cell.key)}
            >
              <span>{cell.day}</span>
              {dots.length > 0 && (
                <span className="nova-cal-month-dots" aria-hidden="true">
                  {dots.map((dot, idx) => (
                    <span
                      key={idx}
                      className={`nova-cal-month-dot ${dot.done ? "is-done" : ""}`}
                      style={{ background: dot.color }}
                    />
                  ))}
                </span>
              )}
            </button>
          );
        })}
      </div>
    </div>

    <div className="nova-cal-month-day-pane">
      <div className="nova-cal-month-day-head">
        <span className="nova-cal-month-day-title">
          {SHORT_DAYS[focusedDateObj.getDay()]}, {SHORT_MONTHS[focusedDateObj.getMonth()]}{" "}
          {focusedDateObj.getDate()}
        </span>
        <span className="nova-cal-relative-day">{relativeDayLabel}</span>
      </div>
      <div key={focusedDateKey} className="nova-cal-day-stage-inner">
        <div className="nova-cal-day-scroll">
          <CalendarAgendaList
            occurrences={focusedOccurrences}
            focusedDateObj={focusedDateObj}
            focusedDateKey={focusedDateKey}
            use12Hour={use12Hour}
            compact={false}
            onSelectOccurrence={onSelectOccurrence}
            onToggleDone={onToggleDone}
          />
        </div>
      </div>
    </div>
  </div>
);
