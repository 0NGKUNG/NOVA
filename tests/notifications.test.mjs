import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import ts from "typescript";

function transpileToDataUrl(tsRelativePath, rewrites = {}) {
  const tsPath = path.resolve(tsRelativePath);
  let source = fs.readFileSync(tsPath, "utf8");
  for (const [from, to] of Object.entries(rewrites)) {
    source = source.replaceAll(`"${from}"`, `"${to}"`).replaceAll(`'${from}'`, `'${to}'`);
  }
  const transpiled = ts.transpileModule(source, {
    compilerOptions: {
      module: ts.ModuleKind.ESNext,
      target: ts.ScriptTarget.ES2022,
    },
  });
  return `data:text/javascript;base64,${Buffer.from(
    transpiled.outputText,
    "utf8"
  ).toString("base64")}`;
}

async function loadNotificationsModule() {
  const calendarUrl = transpileToDataUrl("src/lib/calendarStore.ts");
  const notificationsUrl = transpileToDataUrl("src/lib/notifications.ts", {
    "./calendarStore": calendarUrl,
  });
  return import(notificationsUrl);
}

test("computeCalendarNotifications filters by lead window, end time, done, dismissed, snoozed, and midnight rollover", async () => {
  const { computeCalendarNotifications } = await loadNotificationsModule();

  const items = [
    {
      id: "standup",
      title: "Daily Standup",
      color: "#a78bfa",
      gcal: false,
      date: "2026-12-02",
      start: "19:20",
      end: "19:50",
      note: "Join https://meet.google.com/abc-defg-hij",
      doneDates: {},
    },
    {
      id: "ping",
      title: "Quick Ping (no end)",
      color: "#34d399",
      gcal: false,
      date: "2026-12-02",
      start: "19:00",
      end: "",
      note: "",
      doneDates: {},
    },
    {
      id: "expired-ping",
      title: "Expired Ping",
      color: "#34d399",
      gcal: false,
      date: "2026-12-02",
      start: "18:45",
      end: "",
      note: "",
      doneDates: {},
    },
    {
      id: "all-day",
      title: "All Day Errand",
      color: "#60a5fa",
      gcal: false,
      date: "2026-12-02",
      start: "",
      end: "",
      note: "",
      doneDates: {},
    },
    {
      id: "done-item",
      title: "Completed Review",
      color: "#fbbf24",
      gcal: false,
      date: "2026-12-02",
      start: "19:15",
      end: "19:45",
      note: "",
      doneDates: { "2026-12-02": true },
    },
    {
      id: "rep-evening",
      title: "Evening Wrap",
      color: "#fb7185",
      gcal: false,
      tag: "Work",
      slots: [{ days: [3], start: "19:25", end: "19:40", note: "zoom.us/j/12345" }],
      doneDates: {},
    },
  ];

  // Wed Dec 2, 2026 19:10:00 local
  const now = new Date(2026, 11, 2, 19, 10, 0, 0);

  const active = computeCalendarNotifications({
    items,
    now,
    leadMinutes: 15,
    weekStart: "monday",
    dismissedIds: new Set(["cal:rep-evening:2026-12-02:0"]),
    snoozedUntilMs: { "cal:ping:2026-12-02": now.getTime() + 60_000 },
  });

  assert.equal(active.length, 1);
  assert.equal(active[0].itemId, "standup");
  assert.equal(active[0].status, "upcoming");
  assert.equal(active[0].minutesUntilStart, 10);
  assert.equal(active[0].url, "https://meet.google.com/abc-defg-hij");

  // Once snooze expires, `ping` (started at 19:00, no end -> valid until 19:15) surfaces as "now"
  const afterSnooze = computeCalendarNotifications({
    items,
    now: new Date(2026, 11, 2, 19, 12, 0, 0),
    leadMinutes: 15,
    weekStart: "monday",
    dismissedIds: new Set(["cal:rep-evening:2026-12-02:0"]),
    snoozedUntilMs: { "cal:ping:2026-12-02": now.getTime() + 60_000 },
  });
  assert.deepEqual(
    afterSnooze.map((x) => [x.itemId, x.status]),
    [
      ["ping", "now"],
      ["standup", "upcoming"],
    ]
  );

  // At 19:15:00, timestamp-only `ping` (19:00 + 15m) auto-expires
  const afterPingWindow = computeCalendarNotifications({
    items,
    now: new Date(2026, 11, 2, 19, 15, 0, 0),
    leadMinutes: 15,
    weekStart: "monday",
  });
  assert.equal(afterPingWindow.some((x) => x.itemId === "ping"), false);

  // leadMinutes = 0 turns reminders completely off
  assert.deepEqual(
    computeCalendarNotifications({ items, now, leadMinutes: 0 }),
    []
  );

  // Midnight rollover: 23:55 on Dec 2 catches 00:05 on Dec 3 within 15m lead
  const midnightItems = [
    {
      id: "midnight-deploy",
      title: "Midnight Deploy",
      color: "#a78bfa",
      gcal: false,
      date: "2026-12-03",
      start: "00:05",
      end: "00:25",
      note: "",
      doneDates: {},
    },
  ];
  const nearMidnight = computeCalendarNotifications({
    items: midnightItems,
    now: new Date(2026, 11, 2, 23, 55, 0, 0),
    leadMinutes: 15,
  });
  assert.equal(nearMidnight.length, 1);
  assert.equal(nearMidnight[0].dateKey, "2026-12-03");
  assert.equal(nearMidnight[0].minutesUntilStart, 10);
});

test("buildNotificationFeed prioritizes urgent items, caps completions at 12, and formats countdowns", async () => {
  const {
    buildNotificationFeed,
    formatCalendarCountdown,
    formatRelativeAgo,
    MAX_AGENT_COMPLETION_NOTIFICATIONS,
  } = await loadNotificationsModule();

  assert.equal(MAX_AGENT_COMPLETION_NOTIFICATIONS, 12);

  const completions = Array.from({ length: 15 }, (_, idx) => ({
    id: `agent_done:${idx}`,
    kind: "agent_done",
    conversationId: `conv-${idx}`,
    workspacePath: `C:\\proj\\${idx}`,
    workspaceName: `proj-${idx}`,
    title: `Task ${idx}`,
    summary: "1 file updated",
    completedAt: new Date(1_700_000_000_000 + idx * 1000).toISOString(),
    timestampMs: 1_700_000_000_000 + idx * 1000,
  }));

  const feed = buildNotificationFeed({
    pendingQuestions: [{ id: "q1" }],
    pendingApprovals: [{ id: "a1" }, { id: "a2" }],
    calendarNotifications: [
      {
        id: "cal:1:2026-12-02",
        kind: "calendar",
        itemId: "1",
        dateKey: "2026-12-02",
        doneKey: "2026-12-02",
        slotIdx: -1,
        title: "Sync",
        color: "#a78bfa",
        start: "19:30",
        end: "20:00",
        note: "",
        url: null,
        tag: null,
        isRep: false,
        minutesUntilStart: 0,
        status: "now",
        startMs: 1_700_000_050_000,
        endMs: 1_700_001_850_000,
      },
    ],
    agentCompletions: completions,
  });

  assert.equal(feed.urgentCount, 3);
  assert.equal(feed.dismissibleCount, 13);
  assert.equal(feed.totalCount, 16);
  assert.equal(feed.hasCalendarNow, true);
  assert.deepEqual(
    feed.items.slice(0, 5).map((item) => item.kind),
    ["question", "approval", "approval", "calendar", "agent_done"]
  );
  // Newest completion is first (idx 14)
  assert.equal(feed.items[4].conversationId, "conv-14");

  assert.equal(formatCalendarCountdown(0, "now"), "Now");
  assert.equal(formatCalendarCountdown(1, "upcoming"), "In 1m");
  assert.equal(formatCalendarCountdown(12, "upcoming"), "In 12m");

  const baseNow = 1_700_000_000_000;
  assert.equal(formatRelativeAgo(baseNow - 20_000, baseNow), "Just now");
  assert.equal(formatRelativeAgo(baseNow - 5 * 60_000, baseNow), "5m ago");
  assert.equal(formatRelativeAgo(baseNow - 3 * 3_600_000, baseNow), "3h ago");
  assert.equal(formatRelativeAgo(baseNow - 2 * 86_400_000, baseNow), "2d ago");
});
