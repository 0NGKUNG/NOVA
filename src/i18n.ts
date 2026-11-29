export type Lang = "en" | "th";

const STRINGS: Record<string, { en: string; th: string }> = {
  readyWhenYouAre: { en: "READY WHEN YOU ARE", th: "พร้อมเมื่อคุณเริ่ม" },
  activeAgents: { en: "active", th: "กำลังทำงาน" },
  waitingApproval: { en: "approval waiting", th: "รออนุมัติ" },
  waitingQuestion: { en: "question waiting", th: "รอคำตอบ" },
  idleReady: { en: "NOVA Ready", th: "NOVA พร้อมทำงาน" },
  allowOnce: { en: "Allow Once", th: "อนุญาตครั้งนี้" },
  allowSession: { en: "Allow Session", th: "อนุญาตตลอดเซสชัน" },
  allowRepo: { en: "Always in Repo", th: "อนุญาตในโปรเจกต์นี้เสมอ" },
  deny: { en: "Deny", th: "ปฏิเสธ" },
  askTerminal: { en: "Reply in IDE", th: "ตอบใน IDE" },
  openHub: { en: "Settings", th: "ตั้งค่า" },
  foldIsland: { en: "Fold Island", th: "พับเก็บ" },
  hooksAndRules: { en: "Antigravity Hooks & Rules", th: "ตั้งค่า Hook & กฎอนุมัติอัตโนมัติ" },
  agentsSettings: { en: "Agents", th: "เอเจนต์" },
  tabAgents: { en: "Agents", th: "เอเจนต์" },
  alertApprovalTitle: { en: "Approval Needed", th: "ขออนุมัติ" },
  alertQuestionTitle: { en: "Needs Your Choice", th: "รอเลือกคำตอบ" },
  openFullIsland: { en: "Open Island", th: "เปิด Island เต็ม" },
};

export function t(lang: Lang, key: keyof typeof STRINGS | string): string {
  const entry = STRINGS[key];
  if (!entry) return String(key);
  return entry[lang] ?? entry.en;
}
