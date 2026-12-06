import React, { useEffect, useState } from "react";
import { createPortal } from "react-dom";
import {
  AlertCircle,
  Check,
  ClipboardCheck,
  Copy,
  ExternalLink,
  KeyRound,
  RefreshCw,
  X,
} from "lucide-react";
import { novaApi } from "../lib/novaClient";

export type AgySwitchModalPhase =
  | "idle"
  | "starting"
  | "awaiting_code"
  | "completing"
  | "fetching_usage"
  | "error";

interface AgySwitchAccountModalProps {
  phase: AgySwitchModalPhase;
  authUrl: string | null;
  authCodeInput: string;
  clipboardDetected: boolean;
  errorMessage: string | null;
  onAuthCodeChange: (value: string) => void;
  onSubmitAuthCode: () => void;
  onCancel: () => void;
  onRetry: () => void;
}

export const AgySwitchAccountModal: React.FC<AgySwitchAccountModalProps> = ({
  phase,
  authUrl,
  authCodeInput,
  clipboardDetected,
  errorMessage,
  onAuthCodeChange,
  onSubmitAuthCode,
  onCancel,
  onRetry,
}) => {
  const [copiedUrl, setCopiedUrl] = useState(false);

  useEffect(() => {
    if (phase === "idle" || phase === "starting") {
      setCopiedUrl(false);
    }
  }, [phase]);

  useEffect(() => {
    if (phase !== "awaiting_code" && phase !== "starting" && phase !== "error") return;
    const onKeyDown = (ev: KeyboardEvent) => {
      if (ev.key === "Escape") {
        ev.preventDefault();
        onCancel();
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [phase, onCancel]);

  if (phase === "idle" || typeof document === "undefined") return null;

  const isBusy = phase === "starting" || phase === "completing" || phase === "fetching_usage";
  const canDismissBackdrop = phase === "awaiting_code" || phase === "error";

  return createPortal(
    <div
      className="agy-switch-modal-backdrop"
      role="presentation"
      onMouseDown={(ev) => {
        if (ev.target === ev.currentTarget && canDismissBackdrop) {
          onCancel();
        }
      }}
    >
      <div
        className="agy-switch-modal"
        role="dialog"
        aria-modal="true"
        aria-labelledby="agy-switch-modal-title"
      >
        <div className="agy-switch-modal-header">
          <div className="agy-switch-modal-title-group">
            <span
              className={`agy-switch-modal-icon ${phase === "error" ? "is-error" : ""}`}
              aria-hidden="true"
            >
              {phase === "error" ? <AlertCircle size={15} /> : <KeyRound size={15} />}
            </span>
            <div>
              <h4 id="agy-switch-modal-title">
                {phase === "error" ? "Sign-in didn’t complete" : "Switch Google account"}
              </h4>
              {phase !== "error" && (
                <p className="agy-switch-modal-subtitle">
                  Sign in with Google and copy the code — NOVA finishes automatically.
                </p>
              )}
            </div>
          </div>

          <button
            type="button"
            className="agy-switch-modal-close"
            aria-label="Close"
            disabled={phase === "completing" || phase === "fetching_usage"}
            onClick={onCancel}
          >
            <X size={14} />
          </button>
        </div>

        {phase === "starting" && (
          <div className="agy-switch-starting">
            <RefreshCw size={16} className="spinning" />
            <span>Opening Google Sign-In in your browser…</span>
          </div>
        )}

        {(phase === "awaiting_code" ||
          phase === "completing" ||
          phase === "fetching_usage") && (
          <div className="agy-switch-body">
            <ol className="agy-switch-instructions">
              <li>
                <span className="agy-switch-instr-num">1</span>
                <div className="agy-switch-instr-text">
                  <span>Sign in to your Google account in the browser</span>
                </div>
                {authUrl && (
                  <div className="agy-switch-link-actions">
                    <button
                      type="button"
                      className="nova-btn nova-btn-ghost nova-btn-xs"
                      onClick={async () => {
                        await novaApi.copyToClipboard(authUrl);
                        setCopiedUrl(true);
                        window.setTimeout(() => setCopiedUrl(false), 1800);
                      }}
                    >
                      {copiedUrl ? <Check size={11} /> : <Copy size={11} />}
                      <span>{copiedUrl ? "Copied" : "Copy link"}</span>
                    </button>
                    <button
                      type="button"
                      className="nova-btn nova-btn-ghost nova-btn-xs"
                      onClick={() => void novaApi.openExternalUrl(authUrl)}
                    >
                      <ExternalLink size={11} />
                      <span>Open link</span>
                    </button>
                  </div>
                )}
              </li>
              <li>
                <span className="agy-switch-instr-num">2</span>
                <div className="agy-switch-instr-text">
                  <span>Copy the authorization code or callback URL</span>
                </div>
              </li>
            </ol>

            <div
              className={`agy-switch-status-pill ${
                phase === "awaiting_code"
                  ? "is-listening"
                  : phase === "fetching_usage"
                    ? "is-success"
                    : "is-working"
              }`}
            >
              {phase === "awaiting_code" ? (
                <>
                  <span className="agy-switch-pulse-dot" aria-hidden="true" />
                  <span>Listening to clipboard — NOVA will detect the code automatically</span>
                </>
              ) : phase === "completing" ? (
                <>
                  {clipboardDetected ? (
                    <ClipboardCheck size={13} />
                  ) : (
                    <RefreshCw size={12} className="spinning" />
                  )}
                  <span>
                    {clipboardDetected
                      ? "Code detected from clipboard — signing in…"
                      : "Completing Google sign-in…"}
                  </span>
                </>
              ) : (
                <>
                  <RefreshCw size={12} className="spinning" />
                  <span>Signed in! Refreshing account quota…</span>
                </>
              )}
            </div>

            <div className="agy-switch-manual-row">
              <input
                type="text"
                className="nova-input"
                autoFocus
                disabled={isBusy}
                placeholder="Paste authorization code or callback URL"
                value={authCodeInput}
                onChange={(e) => onAuthCodeChange(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === "Enter" && authCodeInput.trim() && phase === "awaiting_code") {
                    onSubmitAuthCode();
                  }
                }}
              />
              <button
                type="button"
                className="nova-btn nova-btn-primary nova-btn-xs"
                disabled={!authCodeInput.trim() || phase !== "awaiting_code"}
                onClick={onSubmitAuthCode}
              >
                {phase === "completing" ? "Signing in…" : "Complete sign-in"}
              </button>
            </div>
          </div>
        )}

        {phase === "error" && (
          <div className="agy-switch-error-box">
            {errorMessage || "Google sign-in failed. Please try again."}
          </div>
        )}

        <div className="agy-switch-modal-footer">
          {phase === "error" ? (
            <>
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                onClick={onCancel}
              >
                Close
              </button>
              <button
                type="button"
                className="nova-btn nova-btn-primary nova-btn-xs"
                onClick={onRetry}
              >
                Try again
              </button>
            </>
          ) : (
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={phase === "completing" || phase === "fetching_usage"}
              onClick={onCancel}
            >
              Cancel
            </button>
          )}
        </div>
      </div>
    </div>,
    document.body
  );
};
