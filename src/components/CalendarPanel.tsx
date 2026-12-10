import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { ChevronLeft, ChevronRight, Plus } from "lucide-react";
import { CalendarItem, CalendarRepeatSlot, CalendarWeekStart, NovaSettings } from "../types";
import { novaApi } from "../lib/novaClient";
import { useCloseWhenIslandFolds, useIslandHoverRegion } from "./IslandPopover";
import { RepeatSubtabIcon } from "./NovaIcons";
import { TabStage } from "./TabStage";
import {
  buildMonthGridCells,
  CALENDAR_COLORS,
  formatLocalDateKey,
  getDayOrder,
  getOccurrencesForDate,
  isRepeatingCalendarItem,
  loadCachedCalendarItems,
  normalizeCalendarDotTags,
  normalizeCalendarTags,
  parseDateKey,
  saveCachedCalendarItems,
  SHORT_MONTHS,
  stepDateKey,
} from "../lib/calendarStore";
import { CalendarMonthGrid } from "./calendar/CalendarMonthGrid";
import {
  CalendarRepeatManager,
  type RepeatGroupMode,
} from "./calendar/CalendarRepeatManager";
import {
  CalendarEventModal,
  type CalendarModalState,
} from "./calendar/CalendarEventModal";

type CalendarView = "month" | "repeat";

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

      <TabStage stageKey={calView} className="nova-cal-view-stage">
        {/* 1. MONTH GRID + WIDE LIVE DAY AGENDA */}
        {calView === "month" && (
          <CalendarMonthGrid
            monthCells={monthCells}
            dayOrder={dayOrder}
            todayKey={todayKey}
            focusedDateKey={focusedDateKey}
            focusedDateObj={focusedDateObj}
            relativeDayLabel={relativeDayLabel}
            items={items}
            countedDotTags={countedDotTags}
            calendarTags={calendarTags}
            focusedOccurrences={focusedOccurrences}
            use12Hour={use12Hour}
            onFocusDate={focusDate}
            onSelectOccurrence={(occ, dateKey) =>
              setModalState({
                mode: "view",
                itemId: occ.item.id,
                slotIdx: occ.slotIdx,
                dateKey,
              })
            }
            onToggleDone={handleToggleDone}
          />
        )}

        {/* 3. REPEAT SCHEDULE MANAGER */}
        {calView === "repeat" && (
          <CalendarRepeatManager
            repeatingItems={repeatingItems}
            repFilterTag={repFilterTag}
            repGroupMode={repGroupMode}
            calendarTags={calendarTags}
            countedDotTags={countedDotTags}
            dayOrder={dayOrder}
            weekStart={weekStart}
            use12Hour={use12Hour}
            onSetRepFilterTag={setRepFilterTag}
            onSetRepGroupMode={setRepGroupMode}
            onToggleTagDotCount={toggleTagDotCount}
            onOpenRepeatModal={openRepeatModal}
          />
        )}
      </TabStage>

      <CalendarEventModal
        modalState={modalState}
        items={items}
        calendarTags={calendarTags}
        dayOrder={dayOrder}
        weekStart={weekStart}
        use12Hour={use12Hour}
        todayKey={todayKey}
        datePickerOpen={datePickerOpen}
        pickerYear={pickerYear}
        pickerMonth={pickerMonth}
        formError={formError}
        overlayCenter={overlayCenter}
        modalCardRef={modalCardRef}
        modalTitleInputRef={modalTitleInputRef}
        onSetModalState={setModalState}
        onSetFormError={setFormError}
        onSetDatePickerOpen={setDatePickerOpen}
        onSetPickerYear={setPickerYear}
        onSetPickerMonth={setPickerMonth}
        onDeleteItem={handleDeleteItem}
        onOpenRepeatModal={openRepeatModal}
        onOpenNormalModal={openNormalModal}
        onSaveRepeat={handleSaveRepeat}
        onSaveNormal={handleSaveNormal}
      />
    </div>
  );
};
