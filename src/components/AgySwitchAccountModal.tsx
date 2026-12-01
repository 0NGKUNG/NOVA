import React, { useEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import {
  AlertCircle,
  ArrowRight,
  Check,
  CheckCircle2,
  ClipboardCheck,
  Copy,
  ExternalLink,
  Info,
  KeyRound,
  Plus,
  RefreshCw,
  Sparkles,
  X,
} from "lucide-react";
import { AgentUsageSnapshot } from "../types";
import { novaApi } from "../lib/novaClient";
import {
  AgySavedAccountSlot,
  AgySwitchCommitAction,
  AgySwitchComparison,
  computeSlotLowestRemaining,
  formatSnapshotAge,
  isDefaultAgySlotLabel,
} from "../agents/agyAccountSnapshots";
import { formatUsageWindowDisplay, getUsageTone } from "./AgentUsagePopover";

export type AgySwitchModalPhase =
  | "idle"
  | "starting"
  | "awaiting_code"
  | "completing"
  | "fetching_usage"
  | "confirm_account"
  | "error";

export interface AgySwitchConfirmContext {
  frozenPrevious: AgySavedAccountSlot;
  otherSlots: AgySavedAccountSlot[];
  nextUsage: AgentUsageSnapshot | null;
  nextTier: string | null;
  detectedEmail: string | null;
  comparison: AgySwitchComparison;
}

interface AgySwitchAccountModalProps {
  phase: AgySwitchModalPhase;
  authUrl: string | null;
  authCodeInput: string;
  clipboardDetected: boolean;
  errorMessage: string | null;
  confirmContext: AgySwitchConfirmContext | null;
  onAuthCodeChange: (value: string) => void;
  onSubmitAuthCode: () => void;
  onCancel: () => void;
  onRetry: () => void;
  onCommitAccount: (action: AgySwitchCommitAction, renamePreviousLabel?: string | null) => void;
}

function shortGroupPrefix(group?: string | null): string | null {
  const g = (group ?? "").trim().toLowerCase();
  if (!g) return null;
  if (g.includes("gemini")) return "Gemini";
  if (g.includes("claude") || g.includes("gpt")) return "Claude / GPT";
  return group!.trim();
}

export const AgySwitchAccountModal: React.FC<AgySwitchAccountModalProps> = ({
  phase,
  authUrl,
  authCodeInput,
  clipboardDetected,
  errorMessage,
  confirmContext,
  onAuthCodeChange,
  onSubmitAuthCode,
  onCancel,
  onRetry,
  onCommitAccount,
}) => {
  const [copiedUrl, setCopiedUrl] = useState(false);
  const [newAccountLabel, setNewAccountLabel] = useState("");
  const [prevRenameLabel, setPrevRenameLabel] = useState("");
  const newLabelInputRef = useRef<HTMLInputElement | null>(null);

  // Reset form fields whenever we enter the confirm step
  useEffect(() => {
    if (phase === "confirm_account" && confirmContext) {
      setNewAccountLabel(confirmContext.detectedEmail ?? "");
      setPrevRenameLabel("");
      if (confirmContext.otherSlots.length === 0) {
        window.setTimeout(() => newLabelInputRef.current?.focus(), 20);
      }
    }
    if (phase === "idle" || phase === "starting") {
      setCopiedUrl(false);
    }
  }, [phase, confirmContext]);

  // Escape key cancels during step 1 or error state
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

  const sortedOtherSlots = useMemo(() => {
    if (!confirmContext) return [];
    const matchedId = confirmContext.comparison.matchedOtherSlotId;
    return [...confirmContext.otherSlots].sort((a, b) => {
      if (matchedId && a.id === matchedId) return -1;
      if (matchedId && b.id === matchedId) return 1;
      return (b.capturedAt || 0) - (a.capturedAt || 0);
    });
  }, [confirmContext]);

  if (phase === "idle" || typeof document === "undefined") return null;

  const isStep1 =
    phase === "starting" ||
    phase === "awaiting_code" ||
    phase === "completing" ||
    phase === "fetching_usage";
  const isBusyStep1 =
    phase === "starting" || phase === "completing" || phase === "fetching_usage";
  const canDismissBackdrop = phase === "awaiting_code" || phase === "error";

  const previousLowest = confirmContext
    ? computeSlotLowestRemaining(confirmContext.frozenPrevious, false)
    : null;
  const previousHasDefaultName = confirmContext
    ? isDefaultAgySlotLabel(confirmContext.frozenPrevious.label)
    : false;
  const nextDefaultLabel = confirmContext
    ? `Account ${confirmContext.otherSlots.length + 2}`
    : "Account 2";

  const handleSaveNew = () => {
    if (!confirmContext) return;
    const cleanNew = newAccountLabel.trim() || nextDefaultLabel;
    const cleanPrev = prevRenameLabel.trim() || null;
    onCommitAccount({ kind: "new", label: cleanNew }, cleanPrev);
  };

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
              className={`agy-switch-modal-icon ${
                phase === "confirm_account"
                  ? "is-success"
                  : phase === "error"
                    ? "is-error"
                    : ""
              }`}
              aria-hidden="true"
            >
              {phase === "confirm_account" ? (
                <CheckCircle2 size={15} />
              ) : phase === "error" ? (
                <AlertCircle size={15} />
              ) : (
                <KeyRound size={15} />
              )}
            </span>
            <div>
              <h4 id="agy-switch-modal-title">
                {phase === "confirm_account"
                  ? "Signed in with Google"
                  : phase === "error"
                    ? "Sign-in didn’t complete"
                    : "Switch Google account"}
              </h4>
              {phase === "confirm_account" && (
                <p className="agy-switch-modal-subtitle">
                  Confirm which account this is so NOVA keeps your quota history accurate.
                </p>
              )}
            </div>
          </div>

          {phase !== "confirm_account" && (
            <button
              type="button"
              className="agy-switch-modal-close"
              aria-label="Close"
              disabled={phase === "completing" || phase === "fetching_usage"}
              onClick={onCancel}
            >
              <X size={14} />
            </button>
          )}
        </div>

        {phase !== "error" && (
          <div className="agy-switch-steps" aria-label="Sign-in progress">
            <div className={`agy-switch-step ${isStep1 ? "is-active" : "is-done"}`}>
              <span className="agy-switch-step-dot">
                {phase === "confirm_account" ? <Check size={10} /> : "1"}
              </span>
              <span>Google Sign-In</span>
            </div>
            <span className="agy-switch-step-sep" aria-hidden="true" />
            <div className={`agy-switch-step ${phase === "confirm_account" ? "is-active" : ""}`}>
              <span className="agy-switch-step-dot">2</span>
              <span>Confirm account</span>
            </div>
          </div>
        )}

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
                  <span>Signed in! Checking new account quota…</span>
                </>
              )}
            </div>

            <div className="agy-switch-manual-row">
              <input
                type="text"
                className="nova-input"
                autoFocus
                disabled={isBusyStep1}
                placeholder="Or paste code / callback URL manually"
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
                {phase === "completing"
                  ? "Signing in…"
                  : phase === "fetching_usage"
                    ? "Checking…"
                    : "Continue"}
              </button>
            </div>
          </div>
        )}

        {phase === "error" && (
          <div className="agy-switch-body">
            <div className="agy-switch-error-box">
              {errorMessage || "Google sign-in did not complete. Please try again."}
            </div>
          </div>
        )}

        {phase === "confirm_account" && confirmContext && (
          <div className="agy-switch-body">
            {(confirmContext.nextUsage?.windows.length || confirmContext.nextTier) && (
              <div className="agy-switch-quota-preview">
                <div className="agy-switch-quota-preview-head">
                  <span>New session quota</span>
                  {confirmContext.nextTier && (
                    <span className="agy-switch-tier-badge">{confirmContext.nextTier}</span>
                  )}
                </div>
                {confirmContext.nextUsage && confirmContext.nextUsage.windows.length > 0 && (
                  <div className="agy-switch-quota-chips">
                    {confirmContext.nextUsage.windows.map((win) => {
                      const pct = Math.max(0, Math.min(100, Math.round(win.remainingPercent)));
                      const tone = getUsageTone(pct);
                      const disp = formatUsageWindowDisplay(win.name, win.window);
                      const grp = shortGroupPrefix(win.group);
                      return (
                        <div key={win.id} className="agy-switch-quota-chip">
                          <span className="agy-switch-quota-chip-label">
                            {grp ? `${grp} · ` : ""}
                            {disp.label.replace(/ limit$/i, "")}
                          </span>
                          <b className={`tone-${tone}`}>{pct}%</b>
                        </div>
                      );
                    })}
                  </div>
                )}
              </div>
            )}

            {confirmContext.comparison.reason && (
              <div
                className={`agy-switch-hint-banner ${
                  confirmContext.comparison.verdict === "likely_same"
                    ? "is-warn"
                    : "is-info"
                }`}
              >
                {confirmContext.comparison.verdict === "likely_same" ? (
                  <Info size={13} />
                ) : (
                  <Sparkles size={13} />
                )}
                <span>{confirmContext.comparison.reason}</span>
              </div>
            )}

            {sortedOtherSlots.length > 0 ? (
              <>
                <div className="agy-switch-choice-group">
                  <span className="agy-switch-choice-label">Switch to a saved account</span>
                  <div className="agy-switch-saved-list">
                    {sortedOtherSlots.map((slot) => {
                      const isMatch = confirmContext.comparison.matchedOtherSlotId === slot.id;
                      const summary = computeSlotLowestRemaining(slot, true);
                      const age = formatSnapshotAge(slot.capturedAt);
                      return (
                        <button
                          key={slot.id}
                          type="button"
                          className={`agy-switch-saved-option ${isMatch ? "is-recommended" : ""}`}
                          onClick={() => onCommitAccount({ kind: "existing", slotId: slot.id })}
                        >
                          <div className="agy-switch-saved-option-main">
                            <div className="agy-switch-saved-option-name">
                              <strong>{slot.label}</strong>
                              {isMatch && (
                                <span className="agy-switch-match-pill">Likely match</span>
                              )}
                            </div>
                            <span className="agy-switch-saved-option-meta">
                              Checked {age}
                              {summary.lowest !== null
                                ? ` · ${
                                    summary.anyResetPassed && summary.lowest === 100
                                      ? "~100% (reset)"
                                      : `${summary.lowest}% left`
                                  }`
                                : ""}
                            </span>
                          </div>
                          <ArrowRight size={13} className="agy-switch-saved-option-arrow" />
                        </button>
                      );
                    })}
                  </div>
                </div>

                <div className="agy-switch-choice-group">
                  <span className="agy-switch-choice-label">Or save as a new account</span>
                  <div className="agy-switch-new-row">
                    <input
                      ref={newLabelInputRef}
                      type="text"
                      className="nova-input"
                      maxLength={40}
                      placeholder={`Email or label (e.g. work@gmail.com)`}
                      value={newAccountLabel}
                      onChange={(e) => setNewAccountLabel(e.target.value)}
                      onKeyDown={(e) => {
                        if (e.key === "Enter" && newAccountLabel.trim()) {
                          handleSaveNew();
                        }
                      }}
                    />
                    <button
                      type="button"
                      className="nova-btn nova-btn-primary nova-btn-xs"
                      onClick={handleSaveNew}
                    >
                      <Plus size={11} />
                      <span>Save new</span>
                    </button>
                  </div>
                </div>
              </>
            ) : (
              <div className="agy-switch-choice-group">
                <label className="agy-switch-choice-label" htmlFor="agy-new-account-label">
                  Name this new account
                </label>
                <div className="agy-switch-new-row">
                  <input
                    id="agy-new-account-label"
                    ref={newLabelInputRef}
                    type="text"
                    className="nova-input"
                    maxLength={40}
                    placeholder={`e.g. work@gmail.com (defaults to ${nextDefaultLabel})`}
                    value={newAccountLabel}
                    onChange={(e) => setNewAccountLabel(e.target.value)}
                    onKeyDown={(e) => {
                      if (e.key === "Enter") {
                        handleSaveNew();
                      }
                    }}
                  />
                  <button
                    type="button"
                    className="nova-btn nova-btn-primary nova-btn-xs"
                    onClick={handleSaveNew}
                  >
                    <span>Save &amp; switch</span>
                  </button>
                </div>

                {previousHasDefaultName && (
                  <div className="agy-switch-prev-rename">
                    <label
                      className="agy-switch-choice-sublabel"
                      htmlFor="agy-prev-account-label"
                    >
                      Optional: name previous account moving to Other accounts
                    </label>
                    <input
                      id="agy-prev-account-label"
                      type="text"
                      className="nova-input"
                      maxLength={40}
                      placeholder={confirmContext.frozenPrevious.label}
                      value={prevRenameLabel}
                      onChange={(e) => setPrevRenameLabel(e.target.value)}
                      onKeyDown={(e) => {
                        if (e.key === "Enter") {
                          handleSaveNew();
                        }
                      }}
                    />
                  </div>
                )}

                <p className="agy-switch-archive-note">
                  <strong>{prevRenameLabel.trim() || confirmContext.frozenPrevious.label}</strong>
                  {previousLowest?.lowest !== null && previousLowest
                    ? ` (${previousLowest.lowest}% left)`
                    : ""}{" "}
                  will move to <strong>Other accounts</strong> as a read-only quota snapshot.
                </p>
              </div>
            )}
          </div>
        )}

        <div className="agy-switch-modal-footer">
          {phase === "confirm_account" && confirmContext ? (
            <button
              type="button"
              className={`nova-btn nova-btn-xs ${
                confirmContext.comparison.verdict === "likely_same"
                  ? "nova-btn-primary"
                  : "nova-btn-ghost"
              }`}
              title="Keep your current account active without adding a copy to Other accounts"
              onClick={() => onCommitAccount({ kind: "same" })}
            >
              <Check size={11} />
              <span>Same account ({confirmContext.frozenPrevious.label})</span>
            </button>
          ) : phase === "error" ? (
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
