import React from "react";
import { AlertCircle, CheckCircle2, Info, X } from "lucide-react";

interface NovaSwitchProps {
  checked: boolean;
  disabled?: boolean;
  ariaLabel?: string;
  onChange: (checked: boolean) => void;
}

/** Crisp monochrome Obsidian toggle switch replacing raw native browser checkboxes. */
export const NovaSwitch: React.FC<NovaSwitchProps> = ({
  checked,
  disabled = false,
  ariaLabel,
  onChange,
}) => (
  <button
    type="button"
    role="switch"
    aria-checked={checked}
    aria-label={ariaLabel}
    disabled={disabled}
    className={`nova-switch ${checked ? "is-on" : ""}`}
    onClick={() => {
      if (!disabled) onChange(!checked);
    }}
  >
    <span className="nova-switch-thumb" aria-hidden="true" />
  </button>
);

interface SettingRowProps {
  title: React.ReactNode;
  description?: React.ReactNode;
  disabled?: boolean;
  children: React.ReactNode;
}

/** Standardized horizontal settings row (title + description on left, control on right). */
export const SettingRow: React.FC<SettingRowProps> = ({
  title,
  description,
  disabled = false,
  children,
}) => (
  <div className={`setting-row ${disabled ? "is-disabled" : ""}`}>
    <div className="setting-row-copy">
      <div className="setting-row-title">{title}</div>
      {description && <div className="setting-row-desc">{description}</div>}
    </div>
    <div className="setting-row-control">{children}</div>
  </div>
);

interface StatusBannerProps {
  tone?: "info" | "success" | "error";
  message: string;
  onDismiss?: () => void;
}

/** Clean inline callout banner that wraps safely without ever overflowing the Settings viewport. */
export const StatusBanner: React.FC<StatusBannerProps> = ({
  tone = "info",
  message,
  onDismiss,
}) => {
  const Icon = tone === "error" ? AlertCircle : tone === "success" ? CheckCircle2 : Info;
  return (
    <div className={`nova-banner is-${tone}`} role={tone === "error" ? "alert" : "status"}>
      <Icon size={14} className="nova-banner-icon" />
      <span className="nova-banner-text">{message}</span>
      {onDismiss && (
        <button
          type="button"
          className="nova-banner-close"
          aria-label="Dismiss notice"
          onClick={onDismiss}
        >
          <X size={12} />
        </button>
      )}
    </div>
  );
};

export {
  NovaSelect,
  type NovaSelectOption,
  type NovaSelectProps,
} from "./NovaSelect";
