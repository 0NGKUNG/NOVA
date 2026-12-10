import React, { useMemo, useState } from "react";
import { Plus, X } from "lucide-react";
import { CalendarWeekStart, NovaSettings } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { normalizeCalendarDotTags, normalizeCalendarTags } from "../../lib/calendarStore";
import { NovaSelect } from "../../components/NovaSelect";
import { SettingRow } from "../../components/NovaSwitch";

interface HubCalendarSectionProps {
  settings: NovaSettings;
}

export const HubCalendarSection: React.FC<HubCalendarSectionProps> = ({ settings }) => {
  const [newCalendarTag, setNewCalendarTag] = useState("");
  const calendarTags = useMemo(
    () => normalizeCalendarTags(settings.calendarTags),
    [settings.calendarTags]
  );
  const calendarDotTags = useMemo(
    () => normalizeCalendarDotTags(settings.calendarDotTags, calendarTags),
    [settings.calendarDotTags, calendarTags]
  );

  const handleToggleCalendarDotTag = (tag: string) => {
    const lower = tag.toLowerCase();
    const exists = calendarDotTags.some((t) => t.toLowerCase() === lower);
    const nextDotTags = exists
      ? calendarDotTags.filter((t) => t.toLowerCase() !== lower)
      : [...calendarDotTags, tag];
    void novaApi.saveSettings({ ...settings, calendarDotTags: nextDotTags });
  };

  const handleAddCalendarTag = () => {
    const clean = newCalendarTag.trim().slice(0, 28);
    if (!clean) return;
    if (calendarTags.some((t) => t.toLowerCase() === clean.toLowerCase())) {
      setNewCalendarTag("");
      return;
    }
    void novaApi.saveSettings({ ...settings, calendarTags: [...calendarTags, clean] });
    setNewCalendarTag("");
  };

  const handleRemoveCalendarTag = (tagToRemove: string) => {
    if (calendarTags.length <= 1) return;
    void novaApi.saveSettings({
      ...settings,
      calendarTags: calendarTags.filter((t) => t !== tagToRemove),
      calendarDotTags: calendarDotTags.filter(
        (t) => t.toLowerCase() !== tagToRemove.toLowerCase()
      ),
    });
  };

  return (
    <div className="hub-section">
      <header className="hub-page-header">
        <h2>Calendar</h2>
      </header>

      <section className="hub-card settings-group-card general-v5-card">
        <div className="general-v5-card-head">
          <h3>Schedule &amp; Reminders</h3>
        </div>
        <div className="settings-rows agent-rail-settings-rows">
          <SettingRow
            title="Week starts on"
            description="First day of the week in the Calendar grid."
          >
            <NovaSelect
              className="settings-compact-select"
              ariaLabel="Calendar week start day"
              value={settings.calendarWeekStart === "sunday" ? "sunday" : "monday"}
              options={[
                { value: "monday", label: "Monday" },
                { value: "sunday", label: "Sunday" },
              ]}
              onChange={(next) =>
                void novaApi.saveSettings({
                  ...settings,
                  calendarWeekStart: next as CalendarWeekStart,
                })
              }
            />
          </SettingRow>

          <SettingRow
            title="Event reminders"
            description="Show upcoming events in the pill and inbox."
          >
            <NovaSelect
              className="settings-compact-select"
              ariaLabel="Calendar event reminders"
              value={String(settings.calendarReminderMinutes ?? 15)}
              options={[
                { value: "0", label: "Off" },
                { value: "5", label: "5 minutes before" },
                { value: "10", label: "10 minutes before" },
                { value: "15", label: "15 minutes before" },
                { value: "30", label: "30 minutes before" },
              ]}
              onChange={(next) =>
                void novaApi.saveSettings({
                  ...settings,
                  calendarReminderMinutes: Number(next),
                })
              }
            />
          </SettingRow>
        </div>
      </section>

      <section className="hub-card settings-group-card general-v5-card">
        <div className="general-v5-card-head general-v5-card-head-row">
          <div>
            <h3>Repeat Tags</h3>
            <p className="agent-rail-panel-desc">
              Click a tag to show or hide its dots on Month view.
            </p>
          </div>
          <div className="nova-cal-settings-tag-add">
            <input
              type="text"
              className="nova-input"
              placeholder="Tag name"
              value={newCalendarTag}
              maxLength={28}
              onChange={(e) => setNewCalendarTag(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === "Enter") handleAddCalendarTag();
              }}
            />
            <button
              type="button"
              className="nova-btn nova-btn-primary nova-btn-xs"
              disabled={!newCalendarTag.trim()}
              onClick={handleAddCalendarTag}
            >
              <Plus size={12} /> Add
            </button>
          </div>
        </div>
        <div className="nova-cal-settings-tags-body">
          <div className="nova-cal-settings-tag-chips">
            {calendarTags.map((tg) => {
              const isCounted = calendarDotTags.some((t) => t.toLowerCase() === tg.toLowerCase());
              return (
                <span
                  key={tg}
                  className={`nova-cal-settings-tag-chip ${isCounted ? "is-counted" : ""}`}
                >
                  <button
                    type="button"
                    role="switch"
                    aria-checked={isCounted}
                    className="nova-cal-settings-tag-toggle"
                    title={
                      isCounted
                        ? `${tg}: counted on Calendar view (click to hide dots)`
                        : `${tg}: hidden on Calendar view (click to count dots)`
                    }
                    onClick={() => handleToggleCalendarDotTag(tg)}
                  >
                    <span
                      className={`nova-cal-settings-tag-dot ${isCounted ? "is-on" : ""}`}
                      aria-hidden="true"
                    />
                    <span>{tg}</span>
                  </button>
                  {calendarTags.length > 1 && (
                    <button
                      type="button"
                      className="nova-cal-settings-tag-remove"
                      aria-label={`Remove tag ${tg}`}
                      onClick={() => handleRemoveCalendarTag(tg)}
                    >
                      <X size={11} />
                    </button>
                  )}
                </span>
              );
            })}
          </div>
        </div>
      </section>
    </div>
  );
};
