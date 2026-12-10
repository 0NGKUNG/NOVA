import { readModuleSource } from "./_helpers/readSources.mjs";
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import ts from "typescript";

async function loadCalendarStoreModule() {
  const tsPath = path.resolve("src/lib/calendarStore.ts");
  const source = fs.readFileSync(tsPath, "utf8");
  const transpiled = ts.transpileModule(source, {
    compilerOptions: {
      module: ts.ModuleKind.ESNext,
      target: ts.ScriptTarget.ES2022,
    },
  });
  const dataUrl = `data:text/javascript;base64,${Buffer.from(
    transpiled.outputText,
    "utf8"
  ).toString("base64")}`;
  return import(dataUrl);
}

test("Week start and month grid respect Monday-first and Sunday-first settings", async () => {
  const { getStartOfWeek, formatLocalDateKey, buildMonthGridCells, stepDateKey } =
    await loadCalendarStoreModule();

  // Wed Dec 2, 2026
  const wed = new Date(2026, 11, 2);
  assert.equal(formatLocalDateKey(getStartOfWeek(wed, "monday")), "2026-12-01".replace("01", "30").replace("12", "11"));
  assert.equal(formatLocalDateKey(getStartOfWeek(wed, "monday")), "2026-11-30");
  assert.equal(formatLocalDateKey(getStartOfWeek(wed, "sunday")), "2026-11-29");

  const monCells = buildMonthGridCells(2026, 11, "monday");
  assert.equal(monCells[0].key, "2026-11-30");
  assert.equal(monCells[0].muted, true);
  assert.equal(monCells[1].key, "2026-12-01");
  assert.equal(monCells[1].muted, false);
  assert.equal(monCells.length % 7, 0);

  const sunCells = buildMonthGridCells(2026, 11, "sunday");
  assert.equal(sunCells[0].key, "2026-11-29");
  assert.equal(sunCells[2].key, "2026-12-01");

  assert.equal(stepDateKey("2026-12-02", -1), "2026-12-01");
  assert.equal(stepDateKey("2026-12-02", 7), "2026-12-09");
  assert.equal(stepDateKey("2026-12-02", -7), "2026-11-25");
});

test("Multi-slot repeating items expand strictly per day, sort chronologically, and keep Month dated-only dots", async () => {
  const {
    getOccurrencesForDate,
    hasDatedTaskOnDate,
    formatTimeSpan,
    describeTimeMode,
    formatRepeatBadge,
  } = await loadCalendarStoreModule();

  const items = [
    {
      id: "alg",
      title: "Algorithms",
      tag: "Class",
      color: "#fbbf24",
      gcal: true,
      slots: [
        { days: [1, 3], start: "09:00", end: "10:30", note: "Room 402" },
        { days: [2], start: "13:00", end: "14:30", note: "Lab B1" },
      ],
      doneDates: {},
    },
    {
      id: "pr",
      title: "Ship Ports PR",
      color: "#a78bfa",
      gcal: false,
      date: "2026-12-02",
      start: "15:00",
      end: "",
      note: "",
      doneDates: {},
    },
  ];

  // Wed Dec 2 (dow=3) gets slot 0 (Room 402) + dated PR item
  const wedOccs = getOccurrencesForDate(items, "2026-12-02");
  assert.equal(wedOccs.length, 2);
  assert.equal(wedOccs[0].item.id, "alg");
  assert.equal(wedOccs[0].slotIdx, 0);
  assert.equal(wedOccs[0].note, "Room 402");
  assert.equal(wedOccs[0].doneKey, "2026-12-02:0");
  assert.equal(wedOccs[1].item.id, "pr");
  assert.equal(wedOccs[1].doneKey, "2026-12-02");

  // Tue Dec 1 (dow=2) gets ONLY slot 1 (Lab B1), and hasDatedTaskOnDate is false
  const tueOccs = getOccurrencesForDate(items, "2026-12-01");
  assert.equal(tueOccs.length, 1);
  assert.equal(tueOccs[0].slotIdx, 1);
  assert.equal(tueOccs[0].note, "Lab B1");
  assert.equal(hasDatedTaskOnDate(items, "2026-12-01"), false);
  assert.equal(hasDatedTaskOnDate(items, "2026-12-02"), true);

  assert.equal(formatTimeSpan("09:00", "10:30"), "09:00–10:30");
  assert.equal(formatTimeSpan("09:00", "10:30", true), "9:00–10:30 AM");
  assert.equal(formatTimeSpan("11:30", "13:00", true), "11:30 AM–1:00 PM");
  assert.equal(formatTimeSpan("15:00", "", false), "15:00");
  assert.equal(formatTimeSpan("15:00", "", true), "3:00 PM");
  assert.equal(formatTimeSpan("1:30pm", "2:45pm", false), "13:30–14:45");
  assert.equal(formatTimeSpan("00:15", "", true), "12:15 AM");
  assert.equal(formatTimeSpan("", ""), "");
  assert.equal(describeTimeMode("09:00", "10:30"), "Time range");
  assert.equal(describeTimeMode("15:00", ""), "Timestamp");
  assert.equal(describeTimeMode("", ""), "All day");

  assert.equal(formatRepeatBadge([0, 1, 2, 3, 4, 5, 6]), "Daily");
  assert.equal(formatRepeatBadge([1, 2, 3, 4, 5]), "Mon–Fri");
  assert.equal(formatRepeatBadge([3, 1], "monday"), "Mon, Wed");
});

test("normalizeCalendarTags, normalizeCalendarDotTags, getCalendarDotsForDate, and extractNoteUrl work cleanly", async () => {
  const {
    CALENDAR_COLORS,
    normalizeCalendarTags,
    normalizeCalendarDotTags,
    getCalendarDotsForDate,
    MAX_CALENDAR_CELL_DOTS,
    extractNoteUrl,
  } = await loadCalendarStoreModule();

  assert.equal(CALENDAR_COLORS.length, 6);
  assert.equal(MAX_CALENDAR_CELL_DOTS, 3);
  assert.deepEqual(normalizeCalendarTags([]), ["Class", "Work", "Personal"]);
  assert.deepEqual(normalizeCalendarTags([" Class ", "class", "Gym", ""]), ["Class", "Gym"]);
  assert.deepEqual(
    normalizeCalendarDotTags(["class", "CLASS", "RemovedTag", "work"], ["Class", "Work", "Personal"]),
    ["Class", "Work"]
  );

  const items = [
    {
      id: "r-class",
      title: "Algorithms",
      tag: "Class",
      color: "#fbbf24",
      gcal: false,
      slots: [{ days: [3], start: "09:00", end: "10:00", note: "" }],
      doneDates: {},
    },
    {
      id: "r-work",
      title: "Standup",
      tag: "Work",
      color: "#34d399",
      gcal: false,
      slots: [{ days: [3], start: "09:30", end: "10:00", note: "" }],
      doneDates: { "2026-12-02:0": true },
    },
    ...Array.from({ length: 7 }, (_, i) => ({
      id: `d-${i}`,
      title: `Task ${i + 1}`,
      color: "#a78bfa",
      gcal: false,
      date: "2026-12-02",
      start: `${String(10 + i).padStart(2, "0")}:00`,
      end: "",
      note: "",
      doneDates: i === 0 ? { "2026-12-02": true } : {},
    })),
  ];

  // With 0 repeat tags toggled on -> only dated tasks count, capped cleanly at 3 (single crisp row)
  const datedOnly = getCalendarDotsForDate(items, "2026-12-02", [], ["Class", "Work", "Personal"]);
  assert.equal(datedOnly.length, 3);
  assert.equal(datedOnly[0].color, "#a78bfa");
  assert.equal(datedOnly[0].done, true);
  assert.equal(datedOnly[1].done, false);

  // On a day with only repeating items (Wed Dec 9 -> dow 3, no dated items):
  // Off -> 0 dots; Class only -> 1 amber dot; Class + Work -> 2 dots with Work marked done
  assert.equal(
    getCalendarDotsForDate(items, "2026-12-09", [], ["Class", "Work", "Personal"]).length,
    0
  );
  const classOnly = getCalendarDotsForDate(items, "2026-12-09", ["Class"], ["Class", "Work", "Personal"]);
  assert.deepEqual(classOnly, [{ color: "#fbbf24", done: false, isRep: true }]);

  const classAndWork = getCalendarDotsForDate(
    items,
    "2026-12-09",
    ["Class", "Work"],
    ["Class", "Work", "Personal"]
  );
  assert.deepEqual(classAndWork, [
    { color: "#fbbf24", done: false, isRep: true },
    { color: "#34d399", done: false, isRep: true },
  ]);

  assert.equal(extractNoteUrl("Room 402"), null);
  assert.equal(extractNoteUrl("https://meet.google.com/abc-defg-hij"), "https://meet.google.com/abc-defg-hij");
  assert.equal(extractNoteUrl("meet.google.com/abc-defg-hij"), "https://meet.google.com/abc-defg-hij");
});

test("CalendarPanel and IslandSurface uphold V5 UI and Tauri overlay invariants", () => {
  const calSrc = readModuleSource("src/components/CalendarPanel.tsx", "src/components/calendar");
  const stylesSrc = readModuleSource("src/styles.css", "src/styles");
  const islandSrc = readModuleSource("src/surfaces/IslandSurface.tsx", "src/surfaces/island");

  assert.ok(calSrc.includes("createPortal("), "Calendar floating modals must portal to document.body");
  assert.ok(
    calSrc.includes('data-nova-island-hover-region="true"') &&
      calSrc.includes("useIslandHoverRegion") &&
      calSrc.includes("useCloseWhenIslandFolds"),
    "Portaled Calendar modals must use the universal Island modal hover & close-return hooks"
  );
  assert.equal(calSrc.includes("color-mix("), false, "Calendar must avoid unsupported color-mix()");
  assert.equal(stylesSrc.includes("color-mix("), false, "Styles must avoid unsupported color-mix()");
  assert.equal(/e\.g\./i.test(calSrc), false, "Calendar placeholders must not contain e.g. examples");
  assert.equal(calSrc.includes("nova-cal-week-strip"), false, "Month-only Calendar must not render a redundant Week strip");
  assert.ok(calSrc.includes("nova-cal-month-wrap"), "Calendar must render the Month + Wide Day Agenda layout");
  assert.ok(islandSrc.includes("<CalendarPanel"), "IslandSurface must mount CalendarPanel");
  assert.equal(islandSrc.includes("clientWidth"), false, "IslandSurface must stay zero-reflow");
});
