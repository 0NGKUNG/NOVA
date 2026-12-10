import React from "react";
import { NovaSettings, TimeFormat } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { NovaSelect } from "../../components/NovaSelect";
import { NovaSwitch, SettingRow } from "../../components/NovaSwitch";

interface HubGeneralSectionProps {
  settings: NovaSettings;
}

export const HubGeneralSection: React.FC<HubGeneralSectionProps> = ({ settings }) => (
  <div className="hub-section">
    <header className="hub-page-header">
      <h2>General</h2>
    </header>

    <section className="hub-card settings-group-card general-v5-card">
      <div className="general-v5-card-head">
        <h3>Dynamic Island</h3>
      </div>
      <div className="settings-rows agent-rail-settings-rows">
        <SettingRow
          title="Collapse delay"
          description="Delay before folding after pointer leaves."
        >
          <NovaSelect
            className="settings-compact-select"
            ariaLabel="Island collapse delay"
            value={String(Math.round((settings.islandCollapseDelayMs ?? 0) / 1000))}
            options={[
              { value: "0", label: "Immediately (0s)" },
              { value: "1", label: "1 second" },
              { value: "2", label: "2 seconds" },
              { value: "3", label: "3 seconds" },
              { value: "5", label: "5 seconds" },
              { value: "10", label: "10 seconds" },
              { value: "30", label: "30 seconds" },
            ]}
            onChange={(next) =>
              void novaApi.saveSettings({
                ...settings,
                islandCollapseDelayMs: Number(next) * 1000,
              })
            }
          />
        </SettingRow>

        <SettingRow
          title="Time format"
          description="Clock format for the pill and Calendar."
        >
          <NovaSelect
            className="settings-compact-select"
            ariaLabel="Time display format"
            value={settings.timeFormat === "12h" ? "12h" : "24h"}
            options={[
              { value: "24h", label: "24-hour (14:30)" },
              { value: "12h", label: "12-hour (2:30 PM)" },
            ]}
            onChange={(next) =>
              void novaApi.saveSettings({
                ...settings,
                timeFormat: next as TimeFormat,
              })
            }
          />
        </SettingRow>

        <SettingRow
          title="Pause on fullscreen"
          description="Hide NOVA during fullscreen video or games."
        >
          <NovaSwitch
            ariaLabel="Suppress during fullscreen"
            checked={settings.suppressFullscreen}
            onChange={(checked) =>
              void novaApi.saveSettings({
                ...settings,
                suppressFullscreen: checked,
              })
            }
          />
        </SettingRow>

        <SettingRow
          title="Hide in screen shares"
          description="Exclude NOVA from Zoom, Discord, OBS, and screen captures."
        >
          <NovaSwitch
            ariaLabel="Hide in screen shares"
            checked={Boolean(settings.hideInScreenShares)}
            onChange={(checked) =>
              void novaApi.saveSettings({
                ...settings,
                hideInScreenShares: checked,
              })
            }
          />
        </SettingRow>

        <SettingRow
          title="Keep awake during runs"
          description="Prevent Windows sleep while an Agent or Dev script is running."
        >
          <NovaSwitch
            ariaLabel="Keep awake during runs"
            checked={Boolean(settings.autoKeepAwake)}
            onChange={(checked) =>
              void novaApi.saveSettings({
                ...settings,
                autoKeepAwake: checked,
              })
            }
          />
        </SettingRow>

        <SettingRow
          title="Clipboard history (Shelf)"
          description="Automatically capture copied text and images into Shelf."
        >
          <NovaSwitch
            ariaLabel="Clipboard history in Shelf"
            checked={settings.shelfClipboardMonitor !== false}
            onChange={(checked) =>
              void novaApi.saveSettings({
                ...settings,
                shelfClipboardMonitor: checked,
              })
            }
          />
        </SettingRow>

        <SettingRow
          title="Auto-clear Shelf selection"
          description="Clear selected Shelf items automatically after copying, sending, or dragging them out."
        >
          <NovaSwitch
            ariaLabel="Auto-clear Shelf selection"
            checked={settings.shelfAutoClearSelection !== false}
            onChange={(checked) =>
              void novaApi.saveSettings({
                ...settings,
                shelfAutoClearSelection: checked,
              })
            }
          />
        </SettingRow>
      </div>
    </section>

    <section className="hub-card settings-group-card general-v5-card">
      <div className="general-v5-card-head">
        <h3>Audio &amp; Chimes</h3>
      </div>
      <div className="settings-rows agent-rail-settings-rows">
        <SettingRow
          title="NOVA sounds"
          description="Subtle chimes for hovers, alerts, and completions."
        >
          <NovaSwitch
            ariaLabel="NOVA audio feedback"
            checked={settings.soundEnabled}
            onChange={(checked) =>
              void novaApi.saveSettings({
                ...settings,
                soundEnabled: checked,
              })
            }
          />
        </SettingRow>
      </div>
    </section>
  </div>
);
