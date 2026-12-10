import React from "react";
import { createPortal } from "react-dom";
import {
  CalendarDays,
  ChevronDown,
  ChevronLeft,
  ChevronRight,
  Clock,
  ExternalLink,
  Plus,
  X,
} from "lucide-react";
import type { CalendarItem, CalendarWeekStart } from "../../types";
import { novaApi } from "../../lib/novaClient";
import {
  buildMonthGridCells,
  CALENDAR_COLORS,
  describeTimeMode,
  extractNoteUrl,
  formatRepeatBadge,
  formatTimeSpan,
  isRepeatingCalendarItem,
  parseDateKey,
  SHORT_DAY_2,
  SHORT_DAYS,
  SHORT_MONTHS,
  stepDateKey,
} from "../../lib/calendarStore";
import { NovaSwitch } from "../NovaSwitch";

export interface RepeatSlotDraft {
  days: number[];
  start: string;
  end: string;
  note: string;
}

export type CalendarModalState =
  | {
      mode: "view";
      itemId: string;
      slotIdx: number;
      dateKey: string;
    }
  | {
      mode: "normal";
      itemId: string | null;
      dateKey: string;
      title: string;
      start: string;
      end: string;
      note: string;
      color: string;
      gcal: boolean;
    }
  | {
      mode: "repeat";
      itemId: string | null;
      title: string;
      tag: string;
      color: string;
      gcal: boolean;
      slots: RepeatSlotDraft[];
    };

export interface CalendarEventModalProps {
  modalState: CalendarModalState | null;
  items: CalendarItem[];
  calendarTags: string[];
  dayOrder: number[];
  weekStart: CalendarWeekStart;
  use12Hour: boolean;
  todayKey: string;
  datePickerOpen: boolean;
  pickerYear: number;
  pickerMonth: number;
  formError: string | null;
  overlayCenter: { x: number; y: number } | null;
  modalCardRef: React.RefObject<HTMLDivElement | null>;
  modalTitleInputRef: React.RefObject<HTMLInputElement | null>;
  onSetModalState: (next: CalendarModalState | null) => void;
  onSetFormError: (err: string | null) => void;
  onSetDatePickerOpen: React.Dispatch<React.SetStateAction<boolean>>;
  onSetPickerYear: React.Dispatch<React.SetStateAction<number>>;
  onSetPickerMonth: React.Dispatch<React.SetStateAction<number>>;
  onDeleteItem: (itemId: string) => void;
  onOpenRepeatModal: (item: CalendarItem) => void;
  onOpenNormalModal: (item: CalendarItem) => void;
  onSaveRepeat: () => void;
  onSaveNormal: () => void;
}

export const CalendarEventModal: React.FC<CalendarEventModalProps> = ({
  modalState,
  items,
  calendarTags,
  dayOrder,
  weekStart,
  use12Hour,
  todayKey,
  datePickerOpen,
  pickerYear,
  pickerMonth,
  formError,
  overlayCenter,
  modalCardRef,
  modalTitleInputRef,
  onSetModalState,
  onSetFormError,
  onSetDatePickerOpen,
  onSetPickerYear,
  onSetPickerMonth,
  onDeleteItem,
  onOpenRepeatModal,
  onOpenNormalModal,
  onSaveRepeat,
  onSaveNormal,
}) => {
  if (!modalState || typeof document === "undefined") return null;

  let body: React.ReactNode = null;
  const isWide = modalState.mode === "repeat";

  if (modalState.mode === "view") {
    const it = items.find((x) => x.id === modalState.itemId);
    if (!it) return null;
    const rep = isRepeatingCalendarItem(it);
    const slot = rep ? it.slots?.[modalState.slotIdx] ?? it.slots?.[0] : null;
    const dt = parseDateKey(modalState.dateKey);
    const dateLabel = `${SHORT_DAYS[dt.getDay()]}, ${SHORT_MONTHS[dt.getMonth()]} ${dt.getDate()}`;
    const timeStr =
      formatTimeSpan(rep ? slot?.start : it.start, rep ? slot?.end : it.end, use12Hour) ||
      "All day";
    const noteText = rep ? slot?.note || "" : it.note || "";
    const noteUrl = extractNoteUrl(noteText);

    body = (
      <div className="nova-cal-modal-stack">
        <div className="nova-cal-modal-head">
          <div className="nova-cal-modal-title-row">
            <span className="nova-cal-dot" style={{ background: it.color || CALENDAR_COLORS[0] }} />
            <div className="nova-cal-modal-title">{it.title}</div>
            {rep && it.tag && <span className="nova-cal-tag-pill">{it.tag}</span>}
          </div>
          <button
            type="button"
            className="nova-cal-icon-btn"
            aria-label="Close"
            onClick={() => onSetModalState(null)}
          >
            <X size={14} />
          </button>
        </div>

        <div className="nova-cal-event-details">
          <div className="nova-cal-event-when">
            <span className="nova-cal-event-icon" aria-hidden="true">
              <CalendarDays size={16} />
            </span>
            <div className="nova-cal-event-when-copy">
              <span className="nova-cal-event-date">{dateLabel}</span>
              <span className="nova-cal-event-time">{timeStr}</span>
            </div>
          </div>
          {noteText && (
            <div className="nova-cal-event-note">
              <span className="nova-cal-event-note-label">Note</span>
              <div className="nova-cal-info-note-val">
                <span>{noteText}</span>
                {noteUrl && (
                  <button
                    type="button"
                    className="nova-cal-row-link"
                    onClick={() => void novaApi.openExternalUrl(noteUrl)}
                  >
                    Open <ExternalLink size={10} />
                  </button>
                )}
              </div>
            </div>
          )}
          <div className="nova-cal-event-sync">
            <span className={`nova-cal-event-sync-dot ${it.gcal ? "is-synced" : ""}`} />
            <span>{it.gcal ? "Synced with Google Calendar" : "Only on this device"}</span>
          </div>
        </div>

        <div className="nova-cal-modal-foot">
          <button
            type="button"
            className="nova-btn nova-btn-deny nova-btn-xs"
            onClick={() => onDeleteItem(it.id)}
          >
            Delete
          </button>
          <button
            type="button"
            className="nova-btn nova-btn-primary nova-btn-xs"
            onClick={() => {
              if (rep) onOpenRepeatModal(it);
              else onOpenNormalModal(it);
            }}
          >
            Edit
          </button>
        </div>
      </div>
    );
  } else if (modalState.mode === "repeat") {
    body = (
      <div className="nova-cal-modal-stack">
        <div className="nova-cal-modal-head">
          <span className="nova-cal-modal-title">
            {modalState.itemId ? "Edit Repeat" : "New Repeat"}
          </span>
          <div className="nova-cal-modal-head-right">
            <div className="nova-cal-swatches">
              {CALENDAR_COLORS.map((c) => (
                <button
                  key={c}
                  type="button"
                  className={`nova-cal-swatch ${modalState.color === c ? "is-active" : ""}`}
                  style={{ background: c, color: c }}
                  aria-label={`Select color ${c}`}
                  onClick={() => onSetModalState({ ...modalState, color: c })}
                />
              ))}
            </div>
            <button
              type="button"
              className="nova-cal-icon-btn"
              aria-label="Close"
              onClick={() => onSetModalState(null)}
            >
              <X size={14} />
            </button>
          </div>
        </div>

        <input
          ref={modalTitleInputRef}
          type="text"
          className="nova-cal-input is-lg"
          value={modalState.title}
          placeholder="Title"
          onChange={(e) => {
            onSetFormError(null);
            onSetModalState({ ...modalState, title: e.target.value });
          }}
          onKeyDown={(e) => {
            if (e.key === "Enter") onSaveRepeat();
          }}
        />

        <div className="nova-cal-field-group">
          <span className="nova-cal-section-lbl">Tag</span>
          <div className="nova-cal-tag-picker-wrap">
            {calendarTags.map((tg) => (
              <button
                key={tg}
                type="button"
                className={`nova-cal-tag-choice ${modalState.tag === tg ? "is-active" : ""}`}
                onClick={() => onSetModalState({ ...modalState, tag: tg })}
              >
                {tg}
              </button>
            ))}
          </div>
        </div>

        <div className="nova-cal-slots-section">
          <div className="nova-cal-slots-head">
            <span className="nova-cal-section-lbl">Schedule</span>
            <button
              type="button"
              className="nova-cal-add-slot-btn"
              onClick={() =>
                onSetModalState({
                  ...modalState,
                  slots: [...modalState.slots, { days: [], start: "", end: "", note: "" }],
                })
              }
            >
              <Plus size={11} /> Add time slot
            </button>
          </div>

          <div className="nova-cal-slots-scroll">
            {modalState.slots.map((slot, sIdx) => {
              const daySet = new Set(slot.days);
              const isWeekdays =
                daySet.size === 5 && [1, 2, 3, 4, 5].every((d) => daySet.has(d));
              const isDaily = daySet.size === 7;
              const slotSummary =
                slot.days.length > 0 ? formatRepeatBadge(slot.days, weekStart) : "Select days";

              const updateSlot = (patch: Partial<RepeatSlotDraft>) => {
                onSetFormError(null);
                const nextSlots = modalState.slots.map((item, idx) =>
                  idx === sIdx ? { ...item, ...patch } : item
                );
                onSetModalState({ ...modalState, slots: nextSlots });
              };

              return (
                <div key={sIdx} className="nova-cal-slot-box">
                  <div className="nova-cal-slot-top">
                    <span
                      className={`nova-cal-slot-summary ${
                        slot.days.length === 0 ? "is-empty" : ""
                      }`}
                    >
                      {slotSummary}
                    </span>
                    <div className="nova-cal-preset-row">
                      <button
                        type="button"
                        className={`nova-cal-preset-btn ${isWeekdays ? "is-active" : ""}`}
                        onClick={() => updateSlot({ days: [1, 2, 3, 4, 5] })}
                      >
                        Weekdays
                      </button>
                      <button
                        type="button"
                        className={`nova-cal-preset-btn ${isDaily ? "is-active" : ""}`}
                        onClick={() => updateSlot({ days: [0, 1, 2, 3, 4, 5, 6] })}
                      >
                        Daily
                      </button>
                      <button
                        type="button"
                        className="nova-cal-preset-btn is-reset"
                        disabled={slot.days.length === 0}
                        onClick={() => updateSlot({ days: [] })}
                      >
                        Reset
                      </button>
                      {modalState.slots.length > 1 && (
                        <button
                          type="button"
                          className="nova-cal-slot-remove"
                          aria-label="Remove time slot"
                          title="Remove slot"
                          onClick={() =>
                            onSetModalState({
                              ...modalState,
                              slots: modalState.slots.filter((_, idx) => idx !== sIdx),
                            })
                          }
                        >
                          <X size={13} />
                        </button>
                      )}
                    </div>
                  </div>

                  <div className="nova-cal-dow-grid">
                    {dayOrder.map((d) => (
                      <button
                        key={d}
                        type="button"
                        className={`nova-cal-dow-btn ${daySet.has(d) ? "is-active" : ""}`}
                        onClick={() => {
                          const next = new Set(slot.days);
                          if (next.has(d)) next.delete(d);
                          else next.add(d);
                          updateSlot({ days: Array.from(next) });
                        }}
                      >
                        {SHORT_DAYS[d]}
                      </button>
                    ))}
                  </div>

                  <div className="nova-cal-slot-bottom-grid">
                    <div className="nova-cal-time-pill">
                      <Clock size={12} className="nova-cal-time-ico" />
                      <input
                        type="text"
                        className="nova-cal-time-cell"
                        value={slot.start}
                        placeholder="Start"
                        onChange={(e) => updateSlot({ start: e.target.value })}
                      />
                      <span className="nova-cal-dash">–</span>
                      <input
                        type="text"
                        className="nova-cal-time-cell"
                        value={slot.end}
                        placeholder="End"
                        onChange={(e) => updateSlot({ end: e.target.value })}
                      />
                    </div>
                    <input
                      type="text"
                      className="nova-cal-input"
                      value={slot.note}
                      placeholder="Note"
                      onChange={(e) => updateSlot({ note: e.target.value })}
                    />
                  </div>
                </div>
              );
            })}
          </div>
        </div>

        {formError && <div className="nova-cal-form-err">{formError}</div>}

        <div className="nova-cal-modal-foot is-bordered">
          <label className="nova-cal-switch-label">
            <NovaSwitch
              ariaLabel="Sync repeat schedule to Google Calendar"
              checked={modalState.gcal}
              onChange={(checked) => onSetModalState({ ...modalState, gcal: checked })}
            />
            <span>Sync to Google Calendar</span>
          </label>
          <div className="nova-cal-foot-btns">
            {modalState.itemId && (
              <button
                type="button"
                className="nova-btn nova-btn-deny nova-btn-xs"
                onClick={() => onDeleteItem(modalState.itemId!)}
              >
                Delete
              </button>
            )}
            <button
              type="button"
              className="nova-cal-cancel-btn"
              onClick={() => onSetModalState(null)}
            >
              Cancel
            </button>
            <button
              type="button"
              className="nova-btn nova-btn-primary nova-btn-xs nova-cal-save-btn"
              onClick={onSaveRepeat}
            >
              Save
            </button>
          </div>
        </div>
      </div>
    );
  } else {
    const dt = parseDateKey(modalState.dateKey);
    const dateLabel = `${SHORT_DAYS[dt.getDay()]}, ${SHORT_MONTHS[dt.getMonth()]} ${dt.getDate()}`;
    const timeMode = describeTimeMode(modalState.start, modalState.end);
    const tomorrowKey = stepDateKey(todayKey, 1);
    const pickerCells = datePickerOpen
      ? buildMonthGridCells(pickerYear, pickerMonth, weekStart)
      : [];
    const setModalDate = (nextKey: string) => {
      onSetModalState({ ...modalState, dateKey: nextKey });
      const nextDt = parseDateKey(nextKey);
      onSetPickerYear(nextDt.getFullYear());
      onSetPickerMonth(nextDt.getMonth());
      onSetDatePickerOpen(false);
    };
    body = (
      <div className="nova-cal-modal-stack">
        <div className="nova-cal-modal-head">
          <div className="nova-cal-modal-title-row">
            <span className="nova-cal-modal-title">{modalState.itemId ? "Edit" : "New"}</span>
            <button
              type="button"
              className={`nova-cal-date-trigger ${datePickerOpen ? "is-open" : ""}`}
              title="Change date"
              onClick={() => {
                if (!datePickerOpen) {
                  onSetPickerYear(dt.getFullYear());
                  onSetPickerMonth(dt.getMonth());
                }
                onSetDatePickerOpen((open) => !open);
              }}
            >
              <CalendarDays size={12} />
              <span>{dateLabel}</span>
              <ChevronDown size={11} />
            </button>
          </div>
          <div className="nova-cal-modal-head-right">
            <div className="nova-cal-swatches">
              {CALENDAR_COLORS.map((c) => (
                <button
                  key={c}
                  type="button"
                  className={`nova-cal-swatch ${modalState.color === c ? "is-active" : ""}`}
                  style={{ background: c, color: c }}
                  aria-label={`Select color ${c}`}
                  onClick={() => onSetModalState({ ...modalState, color: c })}
                />
              ))}
            </div>
            <button
              type="button"
              className="nova-cal-icon-btn"
              aria-label="Close"
              onClick={() => onSetModalState(null)}
            >
              <X size={14} />
            </button>
          </div>
        </div>

        {datePickerOpen && (
          <div className="nova-cal-mini-picker">
            <div className="nova-cal-mini-picker-head">
              <div className="nova-cal-title-nav">
                <button
                  type="button"
                  className="nova-cal-icon-btn"
                  aria-label="Previous month"
                  onClick={() => {
                    if (pickerMonth === 0) {
                      onSetPickerMonth(11);
                      onSetPickerYear((y) => y - 1);
                    } else {
                      onSetPickerMonth((m) => m - 1);
                    }
                  }}
                >
                  <ChevronLeft size={13} />
                </button>
                <span className="nova-cal-mini-picker-month">
                  {SHORT_MONTHS[pickerMonth]} {pickerYear}
                </span>
                <button
                  type="button"
                  className="nova-cal-icon-btn"
                  aria-label="Next month"
                  onClick={() => {
                    if (pickerMonth === 11) {
                      onSetPickerMonth(0);
                      onSetPickerYear((y) => y + 1);
                    } else {
                      onSetPickerMonth((m) => m + 1);
                    }
                  }}
                >
                  <ChevronRight size={13} />
                </button>
              </div>
              <div className="nova-cal-mini-picker-quick">
                <button
                  type="button"
                  className={`nova-cal-preset-btn ${modalState.dateKey === todayKey ? "is-active" : ""}`}
                  onClick={() => setModalDate(todayKey)}
                >
                  Today
                </button>
                <button
                  type="button"
                  className={`nova-cal-preset-btn ${modalState.dateKey === tomorrowKey ? "is-active" : ""}`}
                  onClick={() => setModalDate(tomorrowKey)}
                >
                  Tomorrow
                </button>
              </div>
            </div>

            <div className="nova-cal-mini-head">
              {dayOrder.map((dow) => (
                <span key={dow}>{SHORT_DAY_2[dow]}</span>
              ))}
            </div>
            <div className="nova-cal-mini-grid">
              {pickerCells.map((cell) => {
                const isToday = cell.key === todayKey;
                const isSelected = cell.key === modalState.dateKey;
                return (
                  <button
                    key={cell.key}
                    type="button"
                    className={`nova-cal-mini-day ${cell.muted ? "is-muted" : ""} ${
                      isToday ? "is-today" : ""
                    } ${isSelected ? "is-selected" : ""}`}
                    onClick={() => setModalDate(cell.key)}
                  >
                    {cell.day}
                  </button>
                );
              })}
            </div>
          </div>
        )}

        <input
          ref={modalTitleInputRef}
          type="text"
          className="nova-cal-input is-lg"
          value={modalState.title}
          placeholder="Title"
          onChange={(e) => {
            onSetFormError(null);
            onSetModalState({ ...modalState, title: e.target.value });
          }}
          onKeyDown={(e) => {
            if (e.key === "Enter") onSaveNormal();
          }}
        />

        <div className="nova-cal-field-group">
          <div className="nova-cal-field-head">
            <span className="nova-cal-section-lbl">
              Time <span className="is-opt">(optional)</span>
            </span>
            <span className="nova-cal-time-mode">{timeMode}</span>
          </div>
          <div className="nova-cal-time-pill is-wide">
            <Clock size={12} className="nova-cal-time-ico" />
            <input
              type="text"
              className="nova-cal-time-cell"
              value={modalState.start}
              placeholder="Start"
              onChange={(e) => onSetModalState({ ...modalState, start: e.target.value })}
            />
            <span className="nova-cal-dash">–</span>
            <input
              type="text"
              className="nova-cal-time-cell"
              value={modalState.end}
              placeholder="End"
              onChange={(e) => onSetModalState({ ...modalState, end: e.target.value })}
            />
          </div>
        </div>

        <input
          type="text"
          className="nova-cal-input"
          value={modalState.note}
          placeholder="Note"
          onChange={(e) => onSetModalState({ ...modalState, note: e.target.value })}
          onKeyDown={(e) => {
            if (e.key === "Enter") onSaveNormal();
          }}
        />

        {formError && <div className="nova-cal-form-err">{formError}</div>}

        <div className="nova-cal-modal-foot is-bordered">
          <label className="nova-cal-switch-label">
            <NovaSwitch
              ariaLabel="Sync item to Google Calendar"
              checked={modalState.gcal}
              onChange={(checked) => onSetModalState({ ...modalState, gcal: checked })}
            />
            <span>Sync to Google Calendar</span>
          </label>
          <div className="nova-cal-foot-btns">
            {modalState.itemId && (
              <button
                type="button"
                className="nova-btn nova-btn-deny nova-btn-xs"
                onClick={() => onDeleteItem(modalState.itemId!)}
              >
                Delete
              </button>
            )}
            <button
              type="button"
              className="nova-cal-cancel-btn"
              onClick={() => onSetModalState(null)}
            >
              Cancel
            </button>
            <button
              type="button"
              className="nova-btn nova-btn-primary nova-btn-xs nova-cal-save-btn"
              onClick={onSaveNormal}
            >
              Save
            </button>
          </div>
        </div>
      </div>
    );
  }

  return createPortal(
    <div
      ref={modalCardRef}
      className={`nova-cal-modal-card ${isWide ? "is-wide" : ""}`}
      style={overlayCenter ? { left: `${overlayCenter.x}px`, top: `${overlayCenter.y}px` } : undefined}
      data-nova-island-hover-region="true"
      role="dialog"
      aria-modal="true"
      onMouseDownCapture={(e) => {
        const el = e.target as HTMLElement | null;
        if (el?.closest("input, textarea, [contenteditable='true']")) {
          void novaApi.focusIslandWindow();
        }
      }}
    >
      {body}
    </div>,
    document.body
  );
};
