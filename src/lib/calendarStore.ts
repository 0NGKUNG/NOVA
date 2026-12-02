import { CalendarItem, CalendarRepeatSlot, CalendarWeekStart } from "../types";

export const CALENDAR_STORAGE_KEY = "nova_calendar_items_v1";
export const DEFAULT_CALENDAR_TAGS = ["Class", "Work", "Personal"] as const;
export const CALENDAR_COLORS = [
  "#a78bfa", // Violet
  "#fbbf24", // Amber
  "#34d399", // Emerald
  "#60a5fa", // Sky
  "#fb7185", // Rose
  "#22d3ee", // Cyan
] as const;

export const SHORT_MONTHS = [
  "Jan",
  "Feb",
  "Mar",
  "Apr",
  "May",
  "Jun",
  "Jul",
  "Aug",
  "Sep",
  "Oct",
  "Nov",
  "Dec",
] as const;

export const SHORT_DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"] as const;
export const SHORT_DAY_2 = ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"] as const;
export const FULL_DAYS = [
  "Sunday",
  "Monday",
  "Tuesday",
  "Wednesday",
  "Thursday",
  "Friday",
  "Saturday",
] as const;

export function getDayOrder(weekStart: CalendarWeekStart = "monday"): number[] {
  return weekStart === "sunday" ? [0, 1, 2, 3, 4, 5, 6] : [1, 2, 3, 4, 5, 6, 0];
}

export function isRepeatingCalendarItem(item: CalendarItem): boolean {
  return Array.isArray(item.slots) && item.slots.length > 0;
}

export function formatDateKey(year: number, monthIndex: number, day: number): string {
  return `${year}-${String(monthIndex + 1).padStart(2, "0")}-${String(day).padStart(2, "0")}`;
}

export function formatLocalDateKey(date: Date = new Date()): string {
  return formatDateKey(date.getFullYear(), date.getMonth(), date.getDate());
}

export function parseDateKey(key: string): Date {
  const [y, m, d] = key.split("-").map(Number);
  return new Date(y || 2026, (m || 1) - 1, d || 1);
}

export function stepDateKey(key: string, deltaDays: number): string {
  const dt = parseDateKey(key);
  dt.setDate(dt.getDate() + deltaDays);
  return formatLocalDateKey(dt);
}

export function getStartOfWeek(date: Date, weekStart: CalendarWeekStart = "monday"): Date {
  const out = new Date(date.getFullYear(), date.getMonth(), date.getDate());
  const dow = out.getDay(); // 0=Sun..6=Sat
  const offset = weekStart === "sunday" ? dow : (dow + 6) % 7;
  out.setDate(out.getDate() - offset);
  return out;
}

export function buildMonthGridCells(
  year: number,
  monthIndex: number,
  weekStart: CalendarWeekStart = "monday"
): Array<{ year: number; month: number; day: number; key: string; muted: boolean }> {
  const firstDow = new Date(year, monthIndex, 1).getDay();
  const leading = weekStart === "sunday" ? firstDow : (firstDow + 6) % 7;
  const daysInMonth = new Date(year, monthIndex + 1, 0).getDate();
  const prevMonthDays = new Date(year, monthIndex, 0).getDate();

  const cells: Array<{ year: number; month: number; day: number; key: string; muted: boolean }> = [];
  for (let i = leading - 1; i >= 0; i--) {
    const pm = monthIndex === 0 ? 11 : monthIndex - 1;
    const py = monthIndex === 0 ? year - 1 : year;
    const d = prevMonthDays - i;
    cells.push({ year: py, month: pm, day: d, key: formatDateKey(py, pm, d), muted: true });
  }
  for (let d = 1; d <= daysInMonth; d++) {
    cells.push({ year, month: monthIndex, day: d, key: formatDateKey(year, monthIndex, d), muted: false });
  }
  let nextD = 1;
  while (cells.length < 35 || cells.length % 7 !== 0) {
    const nm = monthIndex === 11 ? 0 : monthIndex + 1;
    const ny = monthIndex === 11 ? year + 1 : year;
    cells.push({ year: ny, month: nm, day: nextD, key: formatDateKey(ny, nm, nextD), muted: true });
    nextD++;
  }
  return cells;
}

export function parseClockTime(raw?: string): { hour24: number; minute: number } | null {
  const s = (raw || "").trim();
  if (!s) return null;
  const match = s.match(/^(\d{1,2})(?::(\d{2}))?\s*(am|pm)?$/i);
  if (!match) return null;
  let hour = Number(match[1]);
  const minute = match[2] ? Number(match[2]) : 0;
  const meridiem = match[3]?.toLowerCase();
  if (!Number.isFinite(hour) || !Number.isFinite(minute) || minute < 0 || minute > 59) {
    return null;
  }
  if (meridiem) {
    if (hour < 1 || hour > 12) return null;
    if (meridiem === "am") hour = hour === 12 ? 0 : hour;
    else hour = hour === 12 ? 12 : hour + 12;
  } else if (hour < 0 || hour > 23) {
    return null;
  }
  return { hour24: hour, minute };
}

export function getTimeSortMinutes(raw?: string): number {
  const parsed = parseClockTime(raw);
  return parsed ? parsed.hour24 * 60 + parsed.minute : 24 * 60 + 1;
}

export function formatClockTime(raw?: string, use12Hour = false): string {
  const trimmed = (raw || "").trim();
  if (!trimmed) return "";
  const parsed = parseClockTime(trimmed);
  if (!parsed) return trimmed;
  const mm = String(parsed.minute).padStart(2, "0");
  if (!use12Hour) {
    return `${String(parsed.hour24).padStart(2, "0")}:${mm}`;
  }
  const suffix = parsed.hour24 >= 12 ? "PM" : "AM";
  const h12 = parsed.hour24 % 12 || 12;
  return `${h12}:${mm} ${suffix}`;
}

export function formatTimeSpan(start?: string, end?: string, use12Hour = false): string {
  const s = (start || "").trim();
  const e = (end || "").trim();
  if (!s) return "";
  if (!e) return formatClockTime(s, use12Hour);
  if (!use12Hour) {
    return `${formatClockTime(s, false)}–${formatClockTime(e, false)}`;
  }
  const ps = parseClockTime(s);
  const pe = parseClockTime(e);
  if (!ps || !pe) {
    return `${formatClockTime(s, true)}–${formatClockTime(e, true)}`;
  }
  const sSuffix = ps.hour24 >= 12 ? "PM" : "AM";
  const eSuffix = pe.hour24 >= 12 ? "PM" : "AM";
  const sh12 = ps.hour24 % 12 || 12;
  const eh12 = pe.hour24 % 12 || 12;
  const smm = String(ps.minute).padStart(2, "0");
  const emm = String(pe.minute).padStart(2, "0");
  if (sSuffix === eSuffix) {
    return `${sh12}:${smm}–${eh12}:${emm} ${eSuffix}`;
  }
  return `${sh12}:${smm} ${sSuffix}–${eh12}:${emm} ${eSuffix}`;
}

export function describeTimeMode(start?: string, end?: string): "Time range" | "Timestamp" | "All day" {
  const s = (start || "").trim();
  const e = (end || "").trim();
  if (s && e) return "Time range";
  if (s) return "Timestamp";
  return "All day";
}

export function formatRepeatBadge(
  days: readonly number[],
  weekStart: CalendarWeekStart = "monday"
): string {
  const uniq = Array.from(new Set(days.filter((d) => d >= 0 && d <= 6)));
  if (uniq.length === 7) return "Daily";
  const sorted = [...uniq].sort((a, b) => a - b).join(",");
  if (sorted === "1,2,3,4,5") return "Mon–Fri";
  return getDayOrder(weekStart)
    .filter((d) => uniq.includes(d))
    .map((d) => SHORT_DAYS[d])
    .join(", ");
}

export interface CalendarOccurrence {
  item: CalendarItem;
  isRep: boolean;
  slotIdx: number;
  doneKey: string;
  start: string;
  end: string;
  note: string;
  repLabel: string;
}

export function getOccurrencesForDate(
  items: readonly CalendarItem[],
  dateKey: string,
  weekStart: CalendarWeekStart = "monday"
): CalendarOccurrence[] {
  const dow = parseDateKey(dateKey).getDay();
  const out: CalendarOccurrence[] = [];

  for (const item of items) {
    if (isRepeatingCalendarItem(item)) {
      const slots = item.slots ?? [];
      slots.forEach((slot: CalendarRepeatSlot, slotIdx: number) => {
        if (slot.days.includes(dow)) {
          out.push({
            item,
            isRep: true,
            slotIdx,
            doneKey: `${dateKey}:${slotIdx}`,
            start: slot.start || "",
            end: slot.end || "",
            note: slot.note || "",
            repLabel: formatRepeatBadge(slot.days, weekStart),
          });
        }
      });
    } else if (item.date === dateKey) {
      out.push({
        item,
        isRep: false,
        slotIdx: -1,
        doneKey: dateKey,
        start: item.start || "",
        end: item.end || "",
        note: item.note || "",
        repLabel: "",
      });
    }
  }

  return out.sort((a, b) => {
    const cmp = getTimeSortMinutes(a.start) - getTimeSortMinutes(b.start);
    if (cmp !== 0) return cmp;
    return a.item.title.localeCompare(b.item.title);
  });
}

export function hasDatedTaskOnDate(items: readonly CalendarItem[], dateKey: string): boolean {
  return items.some((it) => !isRepeatingCalendarItem(it) && it.date === dateKey);
}

/** Max dots rendered in a single row underneath a Month grid date number. */
export const MAX_CALENDAR_CELL_DOTS = 3;

export interface CalendarCellDot {
  color: string;
  done: boolean;
  isRep: boolean;
}

export function normalizeCalendarDotTags(
  raw: readonly string[] | null | undefined,
  validTags: readonly string[]
): string[] {
  if (!Array.isArray(raw) || raw.length === 0) return [];
  const validByLower = new Map<string, string>();
  for (const tag of validTags) {
    validByLower.set(tag.toLowerCase(), tag);
  }
  const seen = new Set<string>();
  const out: string[] = [];
  for (const entry of raw) {
    if (typeof entry !== "string") continue;
    const canonical = validByLower.get(entry.trim().toLowerCase());
    if (!canonical) continue;
    const key = canonical.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    out.push(canonical);
  }
  return out;
}

/**
 * Computes the colored dot indicators shown underneath a Month grid date:
 * - All normal (dated) tasks on `dateKey` always count.
 * - Repeating tasks on `dateKey` count iff their tag is toggled on in `countedRepeatTags`.
 * - Capped at `maxDots` (default 6 = 2 rows × 3 dots) so cells stay crisp even on busy days.
 */
export function getCalendarDotsForDate(
  items: readonly CalendarItem[],
  dateKey: string,
  countedRepeatTags: readonly string[],
  validTags: readonly string[],
  maxDots: number = MAX_CALENDAR_CELL_DOTS
): CalendarCellDot[] {
  if (maxDots <= 0) return [];
  const countedSet = new Set(countedRepeatTags.map((t) => t.toLowerCase()));
  const fallbackTag = validTags[0] || DEFAULT_CALENDAR_TAGS[0];
  const validSet = new Set(validTags.map((t) => t.toLowerCase()));
  const occs = getOccurrencesForDate(items, dateKey);
  const out: CalendarCellDot[] = [];

  for (const occ of occs) {
    if (occ.isRep) {
      const rawTag = occ.item.tag?.trim() || "";
      const resolvedTag =
        rawTag && validSet.has(rawTag.toLowerCase()) ? rawTag : fallbackTag;
      if (!countedSet.has(resolvedTag.toLowerCase())) continue;
    }
    out.push({
      color: occ.item.color || CALENDAR_COLORS[0],
      done: Boolean(occ.item.doneDates?.[occ.doneKey]),
      isRep: occ.isRep,
    });
    if (out.length >= maxDots) break;
  }

  return out;
}

export function extractNoteUrl(note?: string): string | null {
  const trimmed = (note || "").trim();
  if (!trimmed) return null;
  const match = trimmed.match(/https?:\/\/[^\s]+/i);
  if (match) return match[0];
  if (/^(meet\.google\.com|zoom\.us|teams\.microsoft\.com)\/\S+/i.test(trimmed)) {
    return `https://${trimmed}`;
  }
  return null;
}

export function normalizeCalendarTags(raw?: readonly string[] | null): string[] {
  const list = Array.isArray(raw) ? raw : [];
  const seen = new Set<string>();
  const out: string[] = [];
  for (const entry of list) {
    const clean = String(entry || "").trim().slice(0, 28);
    if (!clean) continue;
    const key = clean.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    out.push(clean);
  }
  return out.length > 0 ? out : [...DEFAULT_CALENDAR_TAGS];
}

export function loadCachedCalendarItems(): CalendarItem[] {
  if (typeof window === "undefined") return [];
  try {
    const raw = window.localStorage.getItem(CALENDAR_STORAGE_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? (parsed as CalendarItem[]) : [];
  } catch {
    return [];
  }
}

export function saveCachedCalendarItems(items: CalendarItem[]): void {
  if (typeof window === "undefined") return;
  try {
    window.localStorage.setItem(CALENDAR_STORAGE_KEY, JSON.stringify(items));
  } catch {
    // ignore storage errors
  }
}
