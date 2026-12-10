import React, { useMemo, useState } from "react";
import {
  ChevronDown,
  ChevronRight,
  ExternalLink,
  FileText,
  HelpCircle,
  Loader2,
  Play,
  Send,
  XCircle,
} from "lucide-react";
import { AgentSession, QuestionExchange, SessionArtifact } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { AgentEmbedWidget, normalizeEmbedSrcPath } from "../AgentEmbedWidget";
import { IdeMarkdown } from "../IdeMarkdown";
import { openAt } from "./telemetryFormat";

export const AnsweredQuestionExchangeCard: React.FC<{
  exchange: QuestionExchange;
}> = ({ exchange }) => {
  return (
    <div className="ide-qexchange-card">
      <div className="ide-qexchange-header">
        <HelpCircle size={12.5} className="ide-qexchange-icon" />
        <span>
          {exchange.skipped
            ? "Questions skipped (used recommended defaults)"
            : "Questions answered"}
        </span>
      </div>
      <div className="ide-qexchange-list">
        {exchange.questions.map((q, idx) => {
          const ans = exchange.answers[idx]?.trim() || "";
          return (
            <div key={`${exchange.id}-${idx}`} className="ide-qexchange-row">
              <div className="ide-qexchange-q">
                <span className="ide-qexchange-idx">{idx + 1}</span>
                <span>{q.question}</span>
              </div>
              <div className={`ide-qexchange-a ${!ans || exchange.skipped ? "is-skipped" : ""}`}>
                {exchange.skipped || !ans ? "Skipped" : ans}
              </div>
            </div>
          );
        })}
      </div>
    </div>
  );
};

export const SessionArtifactsList: React.FC<{
  artifacts: SessionArtifact[];
  session: AgentSession;
  compact: boolean;
  isLatestTurn: boolean;
  embeddedPaths?: Set<string>;
}> = ({ artifacts, session, compact, isLatestTurn, embeddedPaths }) => {
  const [expandedPaths, setExpandedPaths] = useState<Record<string, boolean>>({});
  const [loadedContent, setLoadedContent] = useState<Record<string, string>>({});
  const [loadingPaths, setLoadingPaths] = useState<Record<string, boolean>>({});
  const [loadErrors, setLoadErrors] = useState<Record<string, string>>({});
  const [feedbackOpenPaths, setFeedbackOpenPaths] = useState<Record<string, boolean>>({});
  const [feedbackDrafts, setFeedbackDrafts] = useState<Record<string, string>>({});
  const [sendingAction, setSendingAction] = useState<Record<string, boolean>>({});
  const [sentNotice, setSentNotice] = useState<Record<string, string>>({});

  const visibleArtifacts = useMemo(
    () =>
      artifacts.filter((a) => {
        if (a.requestFeedback) return true;
        if (a.userFacing === false) return false;
        if (embeddedPaths && embeddedPaths.size > 0) {
          const norm = normalizeEmbedSrcPath(a.path)
            .replace(/\\/g, "/")
            .replace(/\/+$/, "")
            .toLowerCase();
          if (embeddedPaths.has(norm)) return false;
        }
        return true;
      }),
    [artifacts, embeddedPaths]
  );

  if (visibleArtifacts.length === 0) return null;

  const isHtmlArtifact = (art: SessionArtifact) =>
    /\.(html|htm)$/i.test(art.fileName || art.path);

  const togglePreview = async (art: SessionArtifact) => {
    const key = art.path;
    const nextOpen = !expandedPaths[key];
    setExpandedPaths((prev) => ({ ...prev, [key]: nextOpen }));
    if (isHtmlArtifact(art)) {
      return;
    }
    if (nextOpen && loadedContent[key] === undefined && !loadingPaths[key]) {
      setLoadingPaths((prev) => ({ ...prev, [key]: true }));
      try {
        const res = await novaApi.readArtifact(art.path, session.conversationId);
        if (res.ok && typeof res.content === "string") {
          setLoadedContent((prev) => ({ ...prev, [key]: res.content! }));
          setLoadErrors((prev) => {
            const copy = { ...prev };
            delete copy[key];
            return copy;
          });
        } else {
          setLoadErrors((prev) => ({
            ...prev,
            [key]: res.error || "Unable to load artifact preview",
          }));
        }
      } catch (err) {
        setLoadErrors((prev) => ({ ...prev, [key]: String(err) }));
      } finally {
        setLoadingPaths((prev) => ({ ...prev, [key]: false }));
      }
    }
  };

  const sendArtifactReply = async (art: SessionArtifact, text: string, label: string) => {
    const key = art.path;
    if (!text.trim() || sendingAction[key]) return;
    setSendingAction((prev) => ({ ...prev, [key]: true }));
    try {
      const res = await novaApi.sendSessionPrompt({
        workspacePath: session.workspacePath,
        conversationId: session.conversationId,
        prompt: text.trim(),
      });
      if (res.ok) {
        setSentNotice((prev) => ({ ...prev, [key]: label }));
        setFeedbackOpenPaths((prev) => ({ ...prev, [key]: false }));
        setFeedbackDrafts((prev) => ({ ...prev, [key]: "" }));
      }
    } finally {
      setSendingAction((prev) => ({ ...prev, [key]: false }));
    }
  };

  return (
    <div className="ide-artifacts-stack">
      {visibleArtifacts.map((art) => {
        const key = art.path;
        const isHtml = isHtmlArtifact(art);
        const isOpen = Boolean(expandedPaths[key]);
        const isLoading = Boolean(loadingPaths[key]);
        const content = loadedContent[key];
        const err = loadErrors[key];
        const feedbackOpen = Boolean(feedbackOpenPaths[key]);
        const feedbackText = feedbackDrafts[key] ?? "";
        const isBusy = Boolean(sendingAction[key]);
        const notice = sentNotice[key];

        return (
          <div
            key={key}
            className={`ide-artifact-card ${art.requestFeedback ? "needs-feedback" : ""} ${
              isOpen ? "is-open" : ""
            }`}
          >
            <div className="ide-artifact-top" onClick={() => void togglePreview(art)}>
              <div className="ide-artifact-title-group">
                <span className="ide-artifact-badge">
                  <FileText size={12} />
                </span>
                <span className="ide-artifact-name">{art.fileName}</span>
                {art.requestFeedback && (
                  <span className="ide-artifact-review-pill">Review requested</span>
                )}
              </div>

              <div className="ide-artifact-actions" onClick={(e) => e.stopPropagation()}>
                <button
                  type="button"
                  className="fc-action-mini"
                  onClick={() => void togglePreview(art)}
                >
                  {isOpen ? <ChevronDown size={10} /> : <ChevronRight size={10} />}
                  <span>{isOpen ? "Hide" : isHtml ? "Preview" : "Read"}</span>
                </button>
                <button
                  type="button"
                  className="fc-action-mini"
                  onClick={() => openAt(art.path, undefined, session.workspacePath)}
                  title={art.path}
                >
                  <ExternalLink size={10} /> IDE
                </button>
                {art.requestFeedback && isLatestTurn && !notice && (
                  <>
                    <button
                      type="button"
                      className="fc-action-mini"
                      disabled={isBusy}
                      onClick={() =>
                        setFeedbackOpenPaths((prev) => ({ ...prev, [key]: !prev[key] }))
                      }
                    >
                      <span>Comment</span>
                    </button>
                    <button
                      type="button"
                      className="ide-artifact-proceed-btn"
                      disabled={isBusy}
                      onClick={() => void sendArtifactReply(art, "Proceed", "Proceed sent")}
                    >
                      <Play size={10} />
                      <span>Proceed</span>
                    </button>
                  </>
                )}
                {notice && <span className="ide-artifact-sent-pill">{notice}</span>}
              </div>
            </div>

            {art.summary && <div className="ide-artifact-summary">{art.summary}</div>}

            {feedbackOpen && (
              <div className="ide-artifact-feedback-bar">
                <input
                  type="text"
                  className="nova-input nova-input-xs"
                  value={feedbackText}
                  placeholder={`Add feedback on ${art.fileName}…`}
                  onChange={(e) =>
                    setFeedbackDrafts((prev) => ({ ...prev, [key]: e.target.value }))
                  }
                  onKeyDown={(e) => {
                    if (e.key === "Enter" && feedbackText.trim()) {
                      e.preventDefault();
                      void sendArtifactReply(
                        art,
                        `Feedback on ${art.fileName}: ${feedbackText.trim()}`,
                        "Feedback sent"
                      );
                    }
                  }}
                />
                <button
                  type="button"
                  className="ide-artifact-proceed-btn"
                  disabled={isBusy || !feedbackText.trim()}
                  onClick={() =>
                    void sendArtifactReply(
                      art,
                      `Feedback on ${art.fileName}: ${feedbackText.trim()}`,
                      "Feedback sent"
                    )
                  }
                >
                  <Send size={10} />
                  <span>Send</span>
                </button>
              </div>
            )}

            {isOpen && (
              <div className={`ide-artifact-body ${isHtml ? "is-html-embed" : ""}`}>
                {isHtml ? (
                  <AgentEmbedWidget
                    srcPath={art.path}
                    conversationId={session.conversationId}
                    compact={compact}
                    inline={false}
                    title={art.fileName}
                  />
                ) : (
                  <>
                    {isLoading && (
                      <div className="ide-live">
                        <Loader2 size={11} className="spin-icon" />
                        <span>Loading artifact…</span>
                      </div>
                    )}
                    {err && (
                      <div className="ide-error-box">
                        <XCircle size={12} />
                        <span>{err}</span>
                      </div>
                    )}
                    {!isLoading && !err && content !== undefined && (
                      <IdeMarkdown
                        markdown={content}
                        compact={compact}
                        conversationId={session.conversationId}
                      />
                    )}
                  </>
                )}
              </div>
            )}
          </div>
        );
      })}
    </div>
  );
};
