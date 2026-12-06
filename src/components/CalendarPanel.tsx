import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import {
  CalendarCheck2,
  CalendarDays,
  ChevronDown,
  ChevronLeft,
  ChevronRight,
  Clock,
  ExternalLink,
  Plus,
  Repeat,
  X,
} from "lucide-react";
import { CalendarItem, CalendarRepeatSlot, CalendarWeekStart, NovaSettings } from "../types";
import { novaApi } from "../lib/novaClient";
import { useCloseWhenIslandFolds, useIslandHoverRegion } from "./IslandPopover";
import { NovaSwitch } from "./NovaSwitch";
import { RepeatSubtabIcon } from "./SubtabIcons";
import {
  buildMonthGridCells,
  CALENDAR_COLORS,
  CalendarOccurrence,
  describeTimeMode,
  extractNoteUrl,
  formatLocalDateKey,
  formatRepeatBadge,
  formatTimeSpan,
  FULL_DAYS,
  getCalendarDotsForDate,
  getDayOrder,
  getOccurrencesForDate,
  getTimeSortMinutes,
  isRepeatingCalendarItem,
  loadCachedCalendarItems,
  normalizeCalendarDotTags,
  normalizeCalendarTags,
  parseDateKey,
  saveCachedCalendarItems,
  SHORT_DAY_2,
  SHORT_DAYS,
  SHORT_MONTHS,
  stepDateKey,
} from "../lib/calendarStore";

type CalendarView = "month" | "repeat";
type RepeatGroupMode = "tag" | "day";

interface RepeatSlotDraft {
  days: number[];
  start: string;
  end: string;
  note: string;
}

type CalendarModalState =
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

export interface CalendarPanelProps {
  settings: NovaSettings;
  isActive: boolean;
  isExpanded: boolean;
  items?: CalendarItem[];
  onCommitItems?: (updater: (prev: CalendarItem[]) => CalendarItem[]) => void;
  focusDateKey?: string | null;
  focusDateSeq?: number;
}

export const CalendarPanel: React.FC<CalendarPanelProps> = ({
  settings,
  isActive,
  isExpanded,
  items: controlledItems,
  onCommitItems,
  focusDateKey: externalFocusDateKey,
  focusDateSeq,
}) => {
  const weekStart: CalendarWeekStart =
    settings.calendarWeekStart === "sunday" ? "sunday" : "monday";
  const use12Hour = settings.timeFormat === "12h";
  const calendarTags = useMemo(
    () => normalizeCalendarTags(settings.calendarTags),
    [settings.calendarTags]
  );
  const syncedDotTags = useMemo(
    () => normalizeCalendarDotTags(settings.calendarDotTags, calendarTags),
    [settings.calendarDotTags, calendarTags]
  );
  const [countedDotTags, setCountedDotTags] = useState<string[]>(() => syncedDotTags);
  const syncedDotTagsKey = syncedDotTags.join("\u0000");
  useEffect(() => {
    setCountedDotTags(syncedDotTags);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [syncedDotTagsKey]);

  const toggleTagDotCount = useCallback(
    (tag: string) => {
      setCountedDotTags((prev) => {
        const lower = tag.toLowerCase();
        const exists = prev.some((t) => t.toLowerCase() === lower);
        const next = exists
          ? prev.filter((t) => t.toLowerCase() !== lower)
          : [...prev, tag];
        void novaApi.saveSettings({
          ...settings,
          calendarDotTags: next,
        });
        return next;
      });
    },
    [settings]
  );
  const dayOrder = useMemo(() => getDayOrder(weekStart), [weekStart]);

  const isControlled = controlledItems !== undefined && onCommitItems !== undefined;
  const [todayKey, setTodayKey] = useState<string>(() => formatLocalDateKey(new Date()));
  const [internalItems, setInternalItems] = useState<CalendarItem[]>(() =>
    isControlled ? [] : loadCachedCalendarItems()
  );
  const items = isControlled ? controlledItems : internalItems;
  const [calView, setCalView] = useState<CalendarView>("month");
  const [calViewDir, setCalViewDir] = useState<"forward" | "backward">("forward");
  const [calViewSeq, setCalViewSeq] = useState(0);
  const [focusedDateKey, setFocusedDateKey] = useState<string>(() => formatLocalDateKey(new Date()));
  const [viewYear, setViewYear] = useState<number>(() => new Date().getFullYear());
  const [viewMonth, setViewMonth] = useState<number>(() => new Date().getMonth());
  const [repFilterTag, setRepFilterTag] = useState<string>("All");
  const [repGroupMode, setRepGroupMode] = useState<RepeatGroupMode>("tag");
  const [modalState, setModalState] = useState<CalendarModalState | null>(null);
  const [formError, setFormError] = useState<string | null>(null);
  const [datePickerOpen, setDatePickerOpen] = useState(false);
  const [pickerYear, setPickerYear] = useState<number>(() => new Date().getFullYear());
  const [pickerMonth, setPickerMonth] = useState<number>(() => new Date().getMonth());

  const modalTitleInputRef = useRef<HTMLInputElement | null>(null);
  const modalCardRef = useRef<HTMLDivElement | null>(null);
  const panelRef = useRef<HTMLDivElement | null>(null);
  const [overlayCenter, setOverlayCenter] = useState<{ x: number; y: number } | null>(null);

  useLayoutEffect(() => {
    if (!modalState) {
      setOverlayCenter(null);
      return;
    }
    const panel = panelRef.current;
    if (!panel) return;

    const updateCenter = () => {
      const rect = panel.getBoundingClientRect();
      setOverlayCenter({ x: rect.left + rect.width / 2, y: rect.top + rect.height / 2 });
    };
    updateCenter();
    window.addEventListener("resize", updateCenter);
    const observer = new ResizeObserver(updateCenter);
    observer.observe(panel);
    return () => {
      window.removeEventListener("resize", updateCenter);
      observer.disconnect();
    };
  }, [Boolean(modalState), isExpanded, calView]);

  // Refresh local midnight date key automatically
  useEffect(() => {
    const id = window.setInterval(() => {
      const next = formatLocalDateKey(new Date());
      setTodayKey((prev) => (prev === next ? prev : next));
    }, 60_000);
    return () => window.clearInterval(id);
  }, []);

  // Load persisted calendar items from NOVA Core on mount (only when uncontrolled)
  useEffect(() => {
    if (isControlled) return;
    let cancelled = false;
    void novaApi
      .getCalendarItems()
      .then((res) => {
        if (cancelled || !res || !Array.isArray(res.items)) return;
        setInternalItems((current) => {
          if (res.items.length === 0 && current.length > 0) {
            void novaApi.saveCalendarItems(current).catch(() => {});
            return current;
          }
          saveCachedCalendarItems(res.items);
          return res.items;
        });
      })
      .catch(() => {
        // Fallback to cached localStorage items when core is offline
      });
    return () => {
      cancelled = true;
    };
  }, [isControlled]);

  // Keep filter tag valid if user deletes a tag in Settings
  useEffect(() => {
    if (repFilterTag !== "All" && !calendarTags.includes(repFilterTag)) {
      setRepFilterTag("All");
    }
  }, [calendarTags, repFilterTag]);

  // Close floating modal when leaving Calendar tab or folding the Island
  useEffect(() => {
    if ((!isActive || !isExpanded) && modalState) {
      setModalState(null);
      setFormError(null);
    }
  }, [isActive, isExpanded, modalState]);

  // Universal Island modal rule: include modal bounds in hover area while open, auto-close on
  // Island fold, and require pointer return to main Island if closed/shrunk outside main Island.
  useCloseWhenIslandFolds(Boolean(modalState), () => {
    setModalState(null);
    setFormError(null);
  });
  useIslandHoverRegion(Boolean(modalState), modalCardRef);

  // Auto-focus modal title input on open
  const modalOpenKey = modalState ? `${modalState.mode}:${modalState.itemId ?? "new"}` : "";
  useEffect(() => {
    setDatePickerOpen(false);
    if (modalState && (modalState.mode === "normal" || modalState.mode === "repeat")) {
      const id = window.requestAnimationFrame(() => {
        modalTitleInputRef.current?.focus();
      });
      return () => window.cancelAnimationFrame(id);
    }
  }, [modalOpenKey]);

  const commitItems = useCallback(
    (updater: (prev: CalendarItem[]) => CalendarItem[]) => {
      if (onCommitItems) {
        onCommitItems(updater);
        return;
      }
      setInternalItems((prev) => {
        const next = updater(prev);
        saveCachedCalendarItems(next);
        void novaApi.saveCalendarItems(next).catch(() => {});
        return next;
      });
    },
    [onCommitItems]
  );

  const focusDate = useCallback((nextKey: string) => {
    setFocusedDateKey(nextKey);
    const dt = parseDateKey(nextKey);
    setViewYear(dt.getFullYear());
    setViewMonth(dt.getMonth());
  }, []);

  const switchCalView = useCallback(
    (nextView: CalendarView) => {
      if (nextView === calView) return;
      setCalViewDir(nextView === "repeat" ? "forward" : "backward");
      setCalViewSeq((n) => n + 1);
      setCalView(nextView);
    },
    [calView]
  );

  useEffect(() => {
    if (!focusDateSeq || !externalFocusDateKey) return;
    focusDate(externalFocusDateKey);
    switchCalView("month");
  }, [externalFocusDateKey, focusDate, focusDateSeq, switchCalView]);

  const stepDay = useCallback(
    (delta: number) => {
      const nextKey = stepDateKey(focusedDateKey, delta);
      focusDate(nextKey);
    },
    [focusDate, focusedDateKey]
  );

  // Full 4-way keyboard navigation (← → ±1 day, ↑ ↓ ±7 days, Escape closes modal)
  useEffect(() => {
    if (!isActive || !isExpanded) return;
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape" && modalState) {
        e.preventDefault();
        setModalState(null);
        setFormError(null);
        return;
      }
      if (modalState || calView === "repeat") return;
      const tag = (document.activeElement?.tagName || "").toLowerCase();
      if (tag === "input" || tag === "textarea" || tag === "select") return;
      if (e.key === "ArrowLeft") {
        e.preventDefault();
        stepDay(-1);
      } else if (e.key === "ArrowRight") {
        e.preventDefault();
        stepDay(1);
      } else if (e.key === "ArrowUp") {
        e.preventDefault();
        stepDay(-7);
      } else if (e.key === "ArrowDown") {
        e.preventDefault();
        stepDay(7);
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [calView, isActive, isExpanded, modalState, stepDay]);

  const focusedDateObj = useMemo(() => parseDateKey(focusedDateKey), [focusedDateKey]);
  const relativeDayLabel = useMemo(() => {
    const dayNumber = (date: Date) =>
      Date.UTC(date.getFullYear(), date.getMonth(), date.getDate()) / 86_400_000;
    const offset = Math.round(dayNumber(focusedDateObj) - dayNumber(parseDateKey(todayKey)));
    if (offset === 0) return "Today";
    const days = Math.abs(offset);
    const duration = `${days} ${days === 1 ? "day" : "days"}`;
    return offset > 0 ? `in ${duration}` : `${duration} ago`;
  }, [focusedDateObj, todayKey]);

  const focusedOccurrences = useMemo(
    () => getOccurrencesForDate(items, focusedDateKey, weekStart),
    [focusedDateKey, items, weekStart]
  );

  const monthCells = useMemo(
    () => buildMonthGridCells(viewYear, viewMonth, weekStart),
    [viewMonth, viewYear, weekStart]
  );

  const todayDt = useMemo(() => parseDateKey(todayKey), [todayKey]);
  const showTodayBtn =
    calView === "month" &&
    (focusedDateKey !== todayKey ||
      viewYear !== todayDt.getFullYear() ||
      viewMonth !== todayDt.getMonth());

  const headerTitle =
    calView === "repeat" ? "Repeat Schedule" : `${SHORT_MONTHS[viewMonth]} ${viewYear}`;

  const openNormalModal = useCallback(
    (existing: CalendarItem | null) => {
      setFormError(null);
      if (existing) {
        setModalState({
          mode: "normal",
          itemId: existing.id,
          dateKey: existing.date || focusedDateKey,
          title: existing.title,
          start: existing.start || "",
          end: existing.end || "",
          note: existing.note || "",
          color: existing.color || CALENDAR_COLORS[0],
          gcal: Boolean(existing.gcal),
        });
      } else {
        setModalState({
          mode: "normal",
          itemId: null,
          dateKey: focusedDateKey,
          title: "",
          start: "",
          end: "",
          note: "",
          color: CALENDAR_COLORS[0],
          gcal: true,
        });
      }
    },
    [focusedDateKey]
  );

  const openRepeatModal = useCallback(
    (existing: CalendarItem | null) => {
      setFormError(null);
      if (existing && isRepeatingCalendarItem(existing)) {
        setModalState({
          mode: "repeat",
          itemId: existing.id,
          title: existing.title,
          tag:
            existing.tag && calendarTags.includes(existing.tag)
              ? existing.tag
              : calendarTags[0] || "Class",
          color: existing.color || CALENDAR_COLORS[1],
          gcal: Boolean(existing.gcal),
          slots: (existing.slots ?? []).map((s) => ({
            days: [...s.days],
            start: s.start || "",
            end: s.end || "",
            note: s.note || "",
          })),
        });
      } else {
        setModalState({
          mode: "repeat",
          itemId: null,
          title: "",
          tag:
            repFilterTag !== "All" && calendarTags.includes(repFilterTag)
              ? repFilterTag
              : calendarTags[0] || "Class",
          color: CALENDAR_COLORS[1],
          gcal: false,
          slots: [{ days: [], start: "", end: "", note: "" }],
        });
      }
    },
    [calendarTags, repFilterTag]
  );

  const handleToggleDone = useCallback(
    (itemId: string, doneKey: string) => {
      commitItems((prev) =>
        prev.map((it) => {
          if (it.id !== itemId) return it;
          const nextDone = { ...(it.doneDates || {}) };
          if (nextDone[doneKey]) delete nextDone[doneKey];
          else nextDone[doneKey] = true;
          return { ...it, doneDates: nextDone };
        })
      );
    },
    [commitItems]
  );

  const handleDeleteItem = useCallback(
    (itemId: string) => {
      commitItems((prev) => prev.filter((it) => it.id !== itemId));
      setModalState(null);
      setFormError(null);
    },
    [commitItems]
  );

  const handleSaveNormal = useCallback(() => {
    if (!modalState || modalState.mode !== "normal") return;
    const title = modalState.title.trim();
    if (!title) {
      setFormError("Enter a title");
      return;
    }
    const existing = modalState.itemId ? items.find((x) => x.id === modalState.itemId) : null;
    const payload: CalendarItem = {
      id: modalState.itemId || `cal_${Date.now()}_${Math.random().toString(36).slice(2, 6)}`,
      title,
      color: modalState.color,
      gcal: modalState.gcal,
      date: modalState.dateKey,
      start: modalState.start.trim(),
      end: modalState.end.trim(),
      note: modalState.note.trim(),
      doneDates: existing?.doneDates ?? {},
    };
    commitItems((prev) =>
      modalState.itemId ? prev.map((x) => (x.id === modalState.itemId ? payload : x)) : [...prev, payload]
    );
    focusDate(modalState.dateKey);
    setModalState(null);
    setFormError(null);
  }, [commitItems, focusDate, items, modalState]);

  const handleSaveRepeat = useCallback(() => {
    if (!modalState || modalState.mode !== "repeat") return;
    const title = modalState.title.trim();
    const cleanSlots: CalendarRepeatSlot[] = modalState.slots
      .map((s) => ({
        days: Array.from(new Set(s.days)).sort((a, b) => a - b),
        start: s.start.trim(),
        end: s.end.trim(),
        note: s.note.trim(),
      }))
      .filter((s) => s.days.length > 0);

    if (!title || cleanSlots.length === 0) {
      setFormError("Enter a title and choose at least one day");
      return;
    }
    const existing = modalState.itemId ? items.find((x) => x.id === modalState.itemId) : null;
    const payload: CalendarItem = {
      id: modalState.itemId || `rep_${Date.now()}_${Math.random().toString(36).slice(2, 6)}`,
      title,
      tag: modalState.tag,
      color: modalState.color,
      gcal: modalState.gcal,
      slots: cleanSlots,
      doneDates: existing?.doneDates ?? {},
    };
    commitItems((prev) =>
      modalState.itemId ? prev.map((x) => (x.id === modalState.itemId ? payload : x)) : [...prev, payload]
    );
    setModalState(null);
    setFormError(null);
  }, [commitItems, items, modalState]);

  const renderAgendaRows = (occurrences: CalendarOccurrence[], compact: boolean) => {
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
    return occurrences.map((occ) => {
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
          onClick={() =>
            setModalState({
              mode: "view",
              itemId: it.id,
              slotIdx: occ.slotIdx,
              dateKey: focusedDateKey,
            })
          }
          onKeyDown={(e) => {
            if (e.key === "Enter" || e.key === " ") {
              e.preventDefault();
              setModalState({
                mode: "view",
                itemId: it.id,
                slotIdx: occ.slotIdx,
                dateKey: focusedDateKey,
              });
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
                handleToggleDone(it.id, occ.doneKey);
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
                <Repeat size={12} />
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
    });
  };

  const repeatingItems = useMemo(
    () =>
      items
        .filter(isRepeatingCalendarItem)
        .filter((it) => {
          if (repFilterTag === "All") return true;
          const resolvedTag =
            it.tag && calendarTags.includes(it.tag) ? it.tag : calendarTags[0];
          return resolvedTag === repFilterTag;
        }),
    [calendarTags, items, repFilterTag]
  );

  // Build portaled floating modal (floats cleanly above & taller than NOVA Island!)
  const renderPortaledModal = () => {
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
              onClick={() => setModalState(null)}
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
              onClick={() => handleDeleteItem(it.id)}
            >
              Delete
            </button>
            <button
              type="button"
              className="nova-btn nova-btn-primary nova-btn-xs"
              onClick={() => {
                if (rep) openRepeatModal(it);
                else openNormalModal(it);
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
                    onClick={() => setModalState({ ...modalState, color: c })}
                  />
                ))}
              </div>
              <button
                type="button"
                className="nova-cal-icon-btn"
                aria-label="Close"
                onClick={() => setModalState(null)}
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
              setFormError(null);
              setModalState({ ...modalState, title: e.target.value });
            }}
            onKeyDown={(e) => {
              if (e.key === "Enter") handleSaveRepeat();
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
                  onClick={() => setModalState({ ...modalState, tag: tg })}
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
                  setModalState({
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
                  setFormError(null);
                  const nextSlots = modalState.slots.map((item, idx) =>
                    idx === sIdx ? { ...item, ...patch } : item
                  );
                  setModalState({ ...modalState, slots: nextSlots });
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
                              setModalState({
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
                onChange={(checked) => setModalState({ ...modalState, gcal: checked })}
              />
              <span>Sync to Google Calendar</span>
            </label>
            <div className="nova-cal-foot-btns">
              {modalState.itemId && (
                <button
                  type="button"
                  className="nova-btn nova-btn-deny nova-btn-xs"
                  onClick={() => handleDeleteItem(modalState.itemId!)}
                >
                  Delete
                </button>
              )}
              <button
                type="button"
                className="nova-cal-cancel-btn"
                onClick={() => setModalState(null)}
              >
                Cancel
              </button>
              <button
                type="button"
                className="nova-btn nova-btn-primary nova-btn-xs nova-cal-save-btn"
                onClick={handleSaveRepeat}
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
        setModalState({ ...modalState, dateKey: nextKey });
        const nextDt = parseDateKey(nextKey);
        setPickerYear(nextDt.getFullYear());
        setPickerMonth(nextDt.getMonth());
        setDatePickerOpen(false);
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
                    setPickerYear(dt.getFullYear());
                    setPickerMonth(dt.getMonth());
                  }
                  setDatePickerOpen((open) => !open);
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
                    onClick={() => setModalState({ ...modalState, color: c })}
                  />
                ))}
              </div>
              <button
                type="button"
                className="nova-cal-icon-btn"
                aria-label="Close"
                onClick={() => setModalState(null)}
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
                        setPickerMonth(11);
                        setPickerYear((y) => y - 1);
                      } else {
                        setPickerMonth((m) => m - 1);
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
                        setPickerMonth(0);
                        setPickerYear((y) => y + 1);
                      } else {
                        setPickerMonth((m) => m + 1);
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
              setFormError(null);
              setModalState({ ...modalState, title: e.target.value });
            }}
            onKeyDown={(e) => {
              if (e.key === "Enter") handleSaveNormal();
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
                onChange={(e) => setModalState({ ...modalState, start: e.target.value })}
              />
              <span className="nova-cal-dash">–</span>
              <input
                type="text"
                className="nova-cal-time-cell"
                value={modalState.end}
                placeholder="End"
                onChange={(e) => setModalState({ ...modalState, end: e.target.value })}
              />
            </div>
          </div>

          <input
            type="text"
            className="nova-cal-input"
            value={modalState.note}
            placeholder="Note"
            onChange={(e) => setModalState({ ...modalState, note: e.target.value })}
            onKeyDown={(e) => {
              if (e.key === "Enter") handleSaveNormal();
            }}
          />

          {formError && <div className="nova-cal-form-err">{formError}</div>}

          <div className="nova-cal-modal-foot is-bordered">
            <label className="nova-cal-switch-label">
              <NovaSwitch
                ariaLabel="Sync item to Google Calendar"
                checked={modalState.gcal}
                onChange={(checked) => setModalState({ ...modalState, gcal: checked })}
              />
              <span>Sync to Google Calendar</span>
            </label>
            <div className="nova-cal-foot-btns">
              {modalState.itemId && (
                <button
                  type="button"
                  className="nova-btn nova-btn-deny nova-btn-xs"
                  onClick={() => handleDeleteItem(modalState.itemId!)}
                >
                  Delete
                </button>
              )}
              <button
                type="button"
                className="nova-cal-cancel-btn"
                onClick={() => setModalState(null)}
              >
                Cancel
              </button>
              <button
                type="button"
                className="nova-btn nova-btn-primary nova-btn-xs nova-cal-save-btn"
                onClick={handleSaveNormal}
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

  return (
    <div
      ref={panelRef}
      className="nova-cal-panel"
      role="tabpanel"
      id="island-module-panel-calendar"
      aria-labelledby="island-module-tab-calendar"
    >
      {/* Dim scrim restricted to the island panel when a portaled floating modal is open */}
      {modalState && (
        <div
          className="nova-cal-panel-scrim"
          aria-hidden="true"
          onClick={() => {
            setModalState(null);
            setFormError(null);
          }}
        />
      )}

      {/* Single Clean Calendar Control Row */}
      <div className="nova-cal-toolbar">
        <div className="nova-cal-toolbar-left">
          <div className="nova-cal-title-nav">
            {calView === "month" && (
              <button
                type="button"
                className="nova-cal-icon-btn"
                title="Previous month"
                aria-label="Previous month"
                onClick={() => {
                  if (viewMonth === 0) {
                    setViewMonth(11);
                    setViewYear((y) => y - 1);
                  } else {
                    setViewMonth((m) => m - 1);
                  }
                }}
              >
                <ChevronLeft size={14} />
              </button>
            )}
            <span className="nova-cal-range-title">{headerTitle}</span>
            {calView === "month" && (
              <button
                type="button"
                className="nova-cal-icon-btn"
                title="Next month"
                aria-label="Next month"
                onClick={() => {
                  if (viewMonth === 11) {
                    setViewMonth(0);
                    setViewYear((y) => y + 1);
                  } else {
                    setViewMonth((m) => m + 1);
                  }
                }}
              >
                <ChevronRight size={14} />
              </button>
            )}
          </div>
          {showTodayBtn && (
            <button
              type="button"
              className="nova-cal-today-btn"
              onClick={() => focusDate(todayKey)}
            >
              Today
            </button>
          )}
        </div>

        <div className="nova-cal-toolbar-right">
          <button
            type="button"
            className={`nova-cal-repeat-toggle ${calView === "repeat" ? "is-active" : ""}`}
            title={calView === "repeat" ? "Back to calendar" : "Manage repeating schedules"}
            aria-label={calView === "repeat" ? "Back to calendar" : "Manage repeating schedules"}
            onClick={() => switchCalView(calView === "repeat" ? "month" : "repeat")}
          >
            <RepeatSubtabIcon active={calView === "repeat"} size={14} />
          </button>

          <button
            type="button"
            className="nova-btn nova-btn-primary nova-btn-xs nova-cal-add-btn"
            onClick={() => {
              if (calView === "repeat") openRepeatModal(null);
              else openNormalModal(null);
            }}
          >
            <Plus size={12} /> {calView === "repeat" ? "New" : "Add"}
          </button>
        </div>
      </div>

      <div
        key={calView}
        className={`nova-cal-view-stage ${calViewSeq > 0 ? `is-${calViewDir}` : ""}`}
      >
        {/* 1. MONTH GRID + WIDE LIVE DAY AGENDA */}
        {calView === "month" && (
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
                    onClick={() => focusDate(cell.key)}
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
                {renderAgendaRows(focusedOccurrences, false)}
              </div>
            </div>
          </div>
        </div>
      )}

      {/* 3. REPEAT SCHEDULE MANAGER */}
      {calView === "repeat" && (
        <div className="nova-cal-repeat-wrap">
          <div className="nova-cal-repeat-bar">
            <div className="nova-cal-tag-filters">
              <button
                type="button"
                className={`nova-cal-tag-filter ${repFilterTag === "All" ? "is-active" : ""}`}
                onClick={() => setRepFilterTag("All")}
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
                    onClick={() => setRepFilterTag(tg)}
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
                onClick={() => setRepGroupMode("tag")}
              >
                By Tag
              </button>
              <button
                type="button"
                className={`nova-cal-seg-btn ${repGroupMode === "day" ? "is-active" : ""}`}
                onClick={() => setRepGroupMode("day")}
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
                    onClick={() => toggleTagDotCount(repFilterTag)}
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
                  <Repeat size={15} />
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
                        onClick={() => toggleTagDotCount(tg)}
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
                        onClick={() => openRepeatModal(it)}
                        onKeyDown={(e) => {
                          if (e.key === "Enter" || e.key === " ") {
                            e.preventDefault();
                            openRepeatModal(it);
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
                          onClick={() => openRepeatModal(it)}
                          onKeyDown={(e) => {
                            if (e.key === "Enter" || e.key === " ") {
                              e.preventDefault();
                              openRepeatModal(it);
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
      )}
      </div>

      {renderPortaledModal()}
    </div>
  );
};
