import React, { useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Check, ChevronDown, ChevronRight, Cpu } from "lucide-react";
import { AgentDescriptor } from "../types";
import { Lang } from "../i18n";
import {
  formatEffortLong,
  formatModelTriggerLabel,
} from "../agents/registry";
import { notifyIslandPopoverSelect } from "../lib/islandHover";
import { useIslandPopover } from "./IslandPopover";

const MODEL_MENU_WIDTH = 236;
const EFFORT_MENU_WIDTH = 168;
const MODEL_EFFORT_GAP = 3;
const MODEL_EFFORT_TOTAL_WIDTH = MODEL_MENU_WIDTH + MODEL_EFFORT_GAP + EFFORT_MENU_WIDTH;

export interface ModelEffortPickerProps {
  descriptor: AgentDescriptor;
  modelId: string;
  effort: string;
  defaultOptionLabel: string;
  defaultMetaLabel: string;
  triggerFallbackLabel: string;
  lang: Lang;
  onOpen?: () => void;
  onChange: (modelId: string, effort: string) => void;
}

/**
 * Single unified Model + Reasoning Effort picker driven by any `AgentDescriptor`.
 * Works identically for AGY, Codex CLI, and any future registered coding agent.
 */
export const ModelEffortPicker: React.FC<ModelEffortPickerProps> = ({
  descriptor,
  modelId,
  effort,
  defaultOptionLabel,
  defaultMetaLabel,
  triggerFallbackLabel,
  lang,
  onOpen,
  onChange,
}) => {
  const [open, setOpen] = useState(false);
  const [focusedModelId, setFocusedModelId] = useState<string | null>(null);
  const pickerRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);

  const models = descriptor.models;
  const selectedModel = useMemo(
    () => models.find((m) => m.id === modelId) ?? null,
    [models, modelId]
  );
  const focusedModel = useMemo(
    () =>
      models.find(
        (m) => m.id === focusedModelId && m.supportedEfforts.length > 0
      ) ?? null,
    [models, focusedModelId]
  );

  const effectiveEffort = effort || selectedModel?.defaultEffort || "";
  const triggerText = formatModelTriggerLabel(
    descriptor,
    modelId,
    effectiveEffort,
    triggerFallbackLabel
  );

  const desiredHeight = Math.min(340, 42 + (models.length + 1) * 26);
  const panelWidth = focusedModel ? MODEL_EFFORT_TOTAL_WIDTH : MODEL_MENU_WIDTH;

  const position = useIslandPopover({
    open,
    onClose: () => setOpen(false),
    containerRef: pickerRef,
    menuRef,
    triggerSelector: ".agy-model-trigger",
    measureWidth: () => panelWidth,
    measureHeight: () => desiredHeight,
    minHeight: 110,
    gap: 6,
    margin: 8,
    captureEscape: true,
    deps: [models.length, focusedModelId, Boolean(focusedModel)],
  });

  const choose = (
    nextModelId: string,
    nextEffort: string,
    event?: React.MouseEvent
  ) => {
    notifyIslandPopoverSelect(event);
    onChange(nextModelId, nextEffort);
    setFocusedModelId(null);
    setOpen(false);
  };

  const maxHeight = position?.maxHeight ?? desiredHeight;
  const menuHeight = Math.min(maxHeight, desiredHeight);
  const focusedIndex = focusedModel
    ? models.findIndex((m) => m.id === focusedModel.id)
    : 0;
  const effortHeight = focusedModel
    ? Math.min(menuHeight, 32 + focusedModel.supportedEfforts.length * 28)
    : 0;
  const effortTop = Math.min(
    30 + (focusedIndex + 1) * 26,
    Math.max(0, menuHeight - effortHeight)
  );
  const side = position?.side ?? "right";

  return (
    <div className="agy-model-picker" ref={pickerRef}>
      <button
        type="button"
        className={`agy-model-trigger ${open ? "is-open" : ""} ${modelId ? "has-selection" : ""}`}
        aria-haspopup="dialog"
        aria-expanded={open}
        title={
          selectedModel?.hint
            ? `${selectedModel.name} — ${selectedModel.hint}`
            : lang === "th"
              ? `เลือกโมเดลและระดับการคิดของ ${descriptor.shortName}`
              : `Choose ${descriptor.shortName} model and reasoning effort`
        }
        onClick={() => {
          setOpen((wasOpen) => {
            const next = !wasOpen;
            if (next) {
              onOpen?.();
              setFocusedModelId(
                selectedModel && selectedModel.supportedEfforts.length > 0
                  ? selectedModel.id
                  : null
              );
            }
            return next;
          });
        }}
      >
        <Cpu size={12} />
        <span>{triggerText}</span>
        <ChevronDown className={`agy-trigger-chev ${open ? "is-open" : ""}`} size={11} />
      </button>

      {open &&
        createPortal(
          <div
            ref={menuRef}
            className={`agy-model-menu is-portaled ${focusedModel ? "has-effort-panel" : ""} is-${side}`}
            style={{
              top: `${position?.top ?? -10000}px`,
              left: `${position?.left ?? 8}px`,
              width: `${panelWidth}px`,
              height: `${menuHeight}px`,
              visibility: position ? "visible" : "hidden",
            }}
            role="dialog"
            aria-label={
              lang === "th"
                ? `โมเดล ${descriptor.shortName}`
                : `${descriptor.shortName} models`
            }
          >
            <div
              className={`model-effort-layout is-${side} ${focusedModel ? "has-effort-panel" : ""}`}
              style={{ height: `${menuHeight}px` }}
            >
              <div
                className="model-effort-main"
                data-nova-island-hover-region={position ? "true" : undefined}
              >
                <div className="model-effort-heading">
                  {lang === "th" ? "โมเดล" : "Model"}
                </div>
                <div
                  className="model-effort-list"
                  style={{ maxHeight: `${Math.max(60, menuHeight - 30)}px` }}
                >
                  <button
                    type="button"
                    role="menuitemradio"
                    aria-checked={!modelId}
                    className={`model-effort-row ${!modelId ? "is-selected" : ""}`}
                    onClick={(event) => choose("", "", event)}
                  >
                    <span className="agy-row-check">
                      {!modelId ? <Check size={11} /> : <span className="agy-row-dot" />}
                    </span>
                    <span className="agy-row-name">{defaultOptionLabel}</span>
                    <span className="model-effort-meta">{defaultMetaLabel}</span>
                  </button>

                  {models.map((model) => {
                    const hasEfforts = model.supportedEfforts.length > 0;
                    const isSelected = modelId === model.id;
                    const isFocused = focusedModelId === model.id;
                    return (
                      <button
                        key={model.id}
                        type="button"
                        role={hasEfforts ? "menuitem" : "menuitemradio"}
                        aria-haspopup={hasEfforts ? "listbox" : undefined}
                        aria-expanded={hasEfforts ? isFocused : undefined}
                        aria-checked={!hasEfforts ? isSelected : undefined}
                        title={model.hint ?? undefined}
                        className={`model-effort-row ${isSelected ? "is-selected" : ""} ${isFocused ? "is-focused" : ""}`}
                        onClick={(event) => {
                          if (hasEfforts) {
                            setFocusedModelId(model.id);
                          } else {
                            choose(model.id, "", event);
                          }
                        }}
                      >
                        <span className="agy-row-check">
                          {isSelected ? <Check size={11} /> : <span className="agy-row-dot" />}
                        </span>
                        <span className="agy-row-name">{model.name}</span>
                        {isSelected && hasEfforts && effectiveEffort && (
                          <span className="model-effort-meta">
                            {formatEffortLong(effectiveEffort)}
                          </span>
                        )}
                        {hasEfforts && (
                          <ChevronRight size={11} className="model-effort-chevron" />
                        )}
                      </button>
                    );
                  })}

                  {models.length === 0 && (
                    <div className="codex-model-empty">
                      {lang === "th"
                        ? "ไม่พบแคตตาล็อกโมเดล"
                        : "Model catalog is unavailable."}
                    </div>
                  )}
                </div>
              </div>

              {focusedModel && (
                <div
                  className="model-effort-panel"
                  data-nova-island-hover-region={position ? "true" : undefined}
                  style={{ top: `${effortTop}px`, maxHeight: `${menuHeight}px` }}
                  role="listbox"
                  aria-label={lang === "th" ? "ระดับการคิด" : "Thinking effort"}
                >
                  <div className="model-effort-heading">
                    {lang === "th" ? "ระดับการคิด" : "Thinking effort"}
                  </div>
                  {focusedModel.supportedEfforts.map((level) => {
                    const isChoiceSelected =
                      modelId === focusedModel.id && effectiveEffort === level;
                    return (
                      <button
                        key={level}
                        type="button"
                        role="option"
                        aria-selected={isChoiceSelected}
                        className={`model-effort-choice ${isChoiceSelected ? "is-selected" : ""}`}
                        onClick={(event) => choose(focusedModel.id, level, event)}
                      >
                        <span>{formatEffortLong(level)}</span>
                        {isChoiceSelected && <Check size={12} />}
                      </button>
                    );
                  })}
                </div>
              )}
            </div>
          </div>,
          document.body
        )}
    </div>
  );
};
