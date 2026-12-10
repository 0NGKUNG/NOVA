import React from "react";
import { NovaSettings } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { NovaSelect } from "../../components/NovaSelect";
import { SettingRow } from "../../components/NovaSwitch";

interface HubFocusSectionProps {
  settings: NovaSettings;
}

export const HubFocusSection: React.FC<HubFocusSectionProps> = ({ settings }) => (
  <div className="hub-section">
    <header className="hub-page-header">
      <h2>Focus</h2>
    </header>

    <section className="hub-card settings-group-card general-v5-card">
      <div className="general-v5-card-head">
        <h3>Novadoro Timer</h3>
      </div>
      <div className="settings-rows agent-rail-settings-rows">
        <SettingRow title="Focus block" description="Duration of each deep work block.">
          <NovaSelect
            className="settings-compact-select"
            ariaLabel="Focus block duration"
            value={String(settings.focusMinutes ?? 25)}
            options={[15, 20, 25, 30, 45, 50, 60].map((m) => ({
              value: String(m),
              label: `${m} min`,
            }))}
            onChange={(val) =>
              void novaApi.saveSettings({
                ...settings,
                focusMinutes: Number(val),
              })
            }
          />
        </SettingRow>

        <SettingRow title="Short break" description="Rest interval between focus blocks.">
          <NovaSelect
            className="settings-compact-select"
            ariaLabel="Short break duration"
            value={String(settings.focusShortBreakMinutes ?? 5)}
            options={[3, 5, 10, 15].map((m) => ({
              value: String(m),
              label: `${m} min`,
            }))}
            onChange={(val) =>
              void novaApi.saveSettings({
                ...settings,
                focusShortBreakMinutes: Number(val),
              })
            }
          />
        </SettingRow>

        <SettingRow title="Long break" description="Extended break after four focus blocks.">
          <NovaSelect
            className="settings-compact-select"
            ariaLabel="Long break duration"
            value={String(settings.focusLongBreakMinutes ?? 15)}
            options={[10, 15, 20, 30].map((m) => ({
              value: String(m),
              label: `${m} min`,
            }))}
            onChange={(val) =>
              void novaApi.saveSettings({
                ...settings,
                focusLongBreakMinutes: Number(val),
              })
            }
          />
        </SettingRow>
      </div>
    </section>
  </div>
);
