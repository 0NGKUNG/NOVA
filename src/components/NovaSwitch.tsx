import React, { useCallback, useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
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
  durationMs?: number;
  onDismiss?: () => void;
}

const TOAST_EXIT_MS = 170;

function getToastPortalHost(): HTMLElement | null {
  if (typeof document === "undefined") return null;
  let host = document.getElementById("nova-toast-root");
  if (!host) {
    host = document.createElement("div");
    host.id = "nova-toast-root";
    host.className = "nova-toast-stack";
    document.body.appendChild(host);
  }
  return host;
}

/**
 * Floating top-center overlay notification toast rendered in a portal above the page.
 * Never shifts underlying layout, pauses auto-dismiss on hover, and fades out automatically.
 */
export const StatusBanner: React.FC<StatusBannerProps> = ({
  tone = "info",
  message,
  durationMs,
  onDismiss,
}) => {
  const [exiting, setExiting] = useState(false);
  const [dismissed, setDismissed] = useState(false);
  const [paused, setPaused] = useState(false);

  const onDismissRef = useRef(onDismiss);
  onDismissRef.current = onDismiss;
  const exitTimerRef = useRef<number | null>(null);

  const effectiveDurationMs =
    durationMs ?? (tone === "error" ? 5500 : 3600);

  const triggerDismiss = useCallback(() => {
    if (exitTimerRef.current !== null) return;
    setExiting(true);
    exitTimerRef.current = window.setTimeout(() => {
      exitTimerRef.current = null;
      setDismissed(true);
      onDismissRef.current?.();
    }, TOAST_EXIT_MS);
  }, []);

  useEffect(() => {
    setExiting(false);
    setDismissed(false);
    if (exitTimerRef.current !== null) {
      window.clearTimeout(exitTimerRef.current);
      exitTimerRef.current = null;
    }
  }, [message, tone]);

  useEffect(() => {
    if (dismissed || exiting || paused || effectiveDurationMs <= 0) return;
    const timer = window.setTimeout(() => {
      triggerDismiss();
    }, effectiveDurationMs);
    return () => window.clearTimeout(timer);
  }, [message, tone, effectiveDurationMs, paused, dismissed, exiting, triggerDismiss]);

  useEffect(
    () => () => {
      if (exitTimerRef.current !== null) {
        window.clearTimeout(exitTimerRef.current);
      }
    },
    []
  );

  if (dismissed) return null;

  const Icon = tone === "error" ? AlertCircle : tone === "success" ? CheckCircle2 : Info;
  const content = (
    <div
      className={`nova-banner nova-toast-banner is-${tone} ${exiting ? "is-exiting" : ""}`}
      role={tone === "error" ? "alert" : "status"}
      aria-live={tone === "error" ? "assertive" : "polite"}
      onMouseEnter={() => setPaused(true)}
      onMouseLeave={() => setPaused(false)}
    >
      <Icon size={14} className="nova-banner-icon" />
      <span className="nova-banner-text">{message}</span>
      <button
        type="button"
        className="nova-banner-close"
        aria-label="Dismiss notice"
        onClick={triggerDismiss}
      >
        <X size={12} />
      </button>
    </div>
  );

  const portalHost = getToastPortalHost();
  return portalHost ? createPortal(content, portalHost) : content;
};

export {
  NovaSelect,
  type NovaSelectOption,
  type NovaSelectProps,
} from "./NovaSelect";
