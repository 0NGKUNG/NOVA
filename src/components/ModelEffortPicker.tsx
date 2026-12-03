import React, { useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import {
  Check,
  ChevronDown,
  ChevronRight,
  Compass,
  Cpu,
  Zap,
} from "lucide-react";
import { AgentDescriptor } from "../types";
import {
  formatEffortLong,
  formatEffortShort,
  formatModelTriggerLabel,
  isOrchestratorModelId,
  joinRoleSlug,
  splitRoleSlug,
} from "../agents/registry";
import { notifyIslandPopoverSelect } from "../lib/islandHover";
import { useIslandPopover } from "./IslandPopover";
import { NovaSelect } from "./NovaSelect";

const MODEL_MENU_WIDTH = 236;
const EFFORT_MENU_WIDTH = 168;
const ORCH_MENU_WIDTH = 248;
const MODEL_EFFORT_GAP = 3;

export interface ModelPickerChangeExtras {
  serviceTier?: string;
  orchestratorPlanner?: string;
  orchestratorExecutor?: string;
}

export interface ModelEffortPickerProps {
  descriptor: AgentDescriptor;
  modelId: string;
  effort: string;
  serviceTier?: string;
  orchestratorPlanner?: string;
  orchestratorExecutor?: string;
  defaultOptionLabel: string;
  defaultMetaLabel: string;
  triggerFallbackLabel: string;
  onOpen?: () => void;
  onChange: (modelId: string, effort: string, extras?: ModelPickerChangeExtras) => void;
}

/**
 * Single unified Model + Reasoning Effort picker driven by any `AgentDescriptor`.
 * Works identically for AGY, Codex CLI, and any future registered coding agent.
 */
export const ModelEffortPicker: React.FC<ModelEffortPickerProps> = ({
  descriptor,
  modelId,
  effort,
  serviceTier = "",
  orchestratorPlanner = "",
  orchestratorExecutor = "",
  defaultOptionLabel,
  defaultMetaLabel,
  triggerFallbackLabel,
  onOpen,
  onChange,
}) => {
  const [open, setOpen] = useState(false);
  const [focusedModelId, setFocusedModelId] = useState<string | null>(null);
  const [draftServiceTier, setDraftServiceTier] = useState<string>(serviceTier);
  const [draftPlanner, setDraftPlanner] = useState<string>(orchestratorPlanner);
  const [draftExecutor, setDraftExecutor] = useState<string>(orchestratorExecutor);
  const pickerRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);

  const models = descriptor.models;
  const selectedModel = useMemo(
    () =>
      models.find(
        (m) => m.id === modelId || (isOrchestratorModelId(modelId) && isOrchestratorModelId(m.id))
      ) ?? null,
    [models, modelId]
  );
  const focusedModel = useMemo(
    () =>
      models.find(
        (m) =>
          m.id === focusedModelId &&
          (m.supportedEfforts.length > 0 ||
            Boolean(m.orchestrator) ||
            (m.serviceTiers?.length ?? 0) > 0)
      ) ?? null,
    [models, focusedModelId]
  );

  const effectiveEffort = effort || selectedModel?.defaultEffort || "";
  const triggerText = formatModelTriggerLabel(
    descriptor,
    modelId,
    effectiveEffort,
    triggerFallbackLabel,
    { serviceTier, orchestratorPlanner, orchestratorExecutor }
  );

  const orchCfg = focusedModel?.orchestrator ?? null;
  const focusedIsOrch = Boolean(orchCfg);
  const focusedHasTiers = (focusedModel?.serviceTiers?.length ?? 0) > 0;
  const subPanelWidth = focusedIsOrch ? ORCH_MENU_WIDTH : EFFORT_MENU_WIDTH;
  const baseDesiredHeight = Math.min(340, 42 + (models.length + 1) * 26);
  const orchPanelDesiredHeight = 212;
  const tierBlockExtra = focusedHasTiers ? 68 : 0;
  const effortPanelDesiredHeight = focusedModel
    ? 36 + focusedModel.supportedEfforts.length * 28 + tierBlockExtra
    : 0;
  const desiredHeight = focusedIsOrch
    ? Math.max(baseDesiredHeight, orchPanelDesiredHeight)
    : focusedHasTiers
      ? Math.min(380, Math.max(baseDesiredHeight, effortPanelDesiredHeight))
      : baseDesiredHeight;
  const panelWidth = focusedModel
    ? MODEL_MENU_WIDTH + MODEL_EFFORT_GAP + subPanelWidth
    : MODEL_MENU_WIDTH;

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
    preferMoreSpace: true,
    captureEscape: true,
    deps: [
      models.length,
      focusedModelId,
      Boolean(focusedModel),
      focusedIsOrch,
      focusedHasTiers,
    ],
  });

  const choose = (
    nextModelId: string,
    nextEffort: string,
    event?: React.MouseEvent,
    extras?: ModelPickerChangeExtras
  ) => {
    notifyIslandPopoverSelect(event);
    onChange(nextModelId, nextEffort, extras);
    setFocusedModelId(null);
    setOpen(false);
  };

  const maxHeight = position?.maxHeight ?? desiredHeight;
  const menuHeight = Math.min(maxHeight, desiredHeight);
  const focusedIndex = focusedModel
    ? models.findIndex((m) => m.id === focusedModel.id)
    : 0;
  const subPanelHeight = focusedModel
    ? Math.min(
        menuHeight,
        focusedIsOrch ? orchPanelDesiredHeight : Math.max(88, effortPanelDesiredHeight)
      )
    : 0;
  const effortTop = Math.min(
    30 + (focusedIndex + 1) * 26,
    Math.max(0, menuHeight - subPanelHeight)
  );
  const side = position?.side ?? "right";

  const plannerPair = orchCfg
    ? splitRoleSlug(
        draftPlanner || orchCfg.cliPlanner || orchCfg.defaultPlanner,
        orchCfg.planners
      )
    : null;
  const executorPair = orchCfg
    ? splitRoleSlug(
        draftExecutor || orchCfg.cliExecutor || orchCfg.defaultExecutor,
        orchCfg.executors
      )
    : null;
  const currentPlannerRole =
    orchCfg && plannerPair
      ? orchCfg.planners.find((p) => p.id === plannerPair.baseId) ?? orchCfg.planners[0]
      : undefined;
  const currentExecutorRole =
    orchCfg && executorPair
      ? orchCfg.executors.find((ex) => ex.id === executorPair.baseId) ?? orchCfg.executors[0]
      : undefined;
  const resolvedPlanner =
    currentPlannerRole && plannerPair
      ? joinRoleSlug(currentPlannerRole.id, plannerPair.effort)
      : draftPlanner;
  const resolvedExecutor =
    currentExecutorRole && executorPair
      ? joinRoleSlug(currentExecutorRole.id, executorPair.effort)
      : draftExecutor;

  const commitOrchestrator = (nextPlanner: string, nextExecutor: string) => {
    if (!focusedModel) return;
    setDraftPlanner(nextPlanner);
    setDraftExecutor(nextExecutor);
    onChange(focusedModel.id, "", {
      orchestratorPlanner: nextPlanner,
      orchestratorExecutor: nextExecutor,
    });
  };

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
            : `Choose ${descriptor.shortName} model and reasoning effort`
        }
        onClick={() => {
          setOpen((wasOpen) => {
            const next = !wasOpen;
            if (next) {
              onOpen?.();
              setDraftServiceTier(serviceTier);
              setDraftPlanner(orchestratorPlanner);
              setDraftExecutor(orchestratorExecutor);
              setFocusedModelId(
                selectedModel &&
                  (selectedModel.supportedEfforts.length > 0 ||
                    Boolean(selectedModel.orchestrator) ||
                    (selectedModel.serviceTiers?.length ?? 0) > 0)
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
            aria-label={`${descriptor.shortName} models`}
          >
            <div
              className={`model-effort-layout is-${side} ${focusedModel ? "has-effort-panel" : ""} ${focusedIsOrch ? "is-orch" : ""}`}
              style={{ height: `${menuHeight}px` }}
            >
              <div
                className="model-effort-main"
                data-nova-island-hover-region={position ? "true" : undefined}
                style={{
                  left:
                    side === "left" && focusedModel
                      ? `${subPanelWidth + MODEL_EFFORT_GAP}px`
                      : "0px",
                }}
              >
                <div className="model-effort-heading">Model</div>
                <div
                  className="model-effort-list"
                  style={{ maxHeight: `${Math.max(60, menuHeight - 30)}px` }}
                >
                  <button
                    type="button"
                    role="menuitemradio"
                    aria-checked={!modelId}
                    className={`model-effort-row ${!modelId ? "is-selected" : ""}`}
                    onClick={(event) => choose("", "", event, { serviceTier: "" })}
                  >
                    <span className="agy-row-check">
                      {!modelId ? <Check size={11} /> : <span className="agy-row-dot" />}
                    </span>
                    <span className="agy-row-name">{defaultOptionLabel}</span>
                    <span className="model-effort-meta">{defaultMetaLabel}</span>
                  </button>

                  {models.map((model) => {
                    const hasSubPanel =
                      model.supportedEfforts.length > 0 ||
                      Boolean(model.orchestrator) ||
                      (model.serviceTiers?.length ?? 0) > 0;
                    const isSelected =
                      modelId === model.id ||
                      (isOrchestratorModelId(modelId) && Boolean(model.orchestrator));
                    const isFocused = focusedModelId === model.id;
                    return (
                      <button
                        key={model.id}
                        type="button"
                        role={hasSubPanel ? "menuitem" : "menuitemradio"}
                        aria-haspopup={hasSubPanel ? "dialog" : undefined}
                        aria-expanded={hasSubPanel ? isFocused : undefined}
                        aria-checked={!hasSubPanel ? isSelected : undefined}
                        title={model.hint ?? undefined}
                        className={`model-effort-row ${isSelected ? "is-selected" : ""} ${isFocused ? "is-focused" : ""}`}
                        onClick={(event) => {
                          if (hasSubPanel) {
                            setFocusedModelId(model.id);
                            if (model.orchestrator && !isSelected) {
                              const pPair = splitRoleSlug(
                                draftPlanner ||
                                  model.orchestrator.cliPlanner ||
                                  model.orchestrator.defaultPlanner,
                                model.orchestrator.planners
                              );
                              const ePair = splitRoleSlug(
                                draftExecutor ||
                                  model.orchestrator.cliExecutor ||
                                  model.orchestrator.defaultExecutor,
                                model.orchestrator.executors
                              );
                              const nextP = joinRoleSlug(pPair.baseId, pPair.effort);
                              const nextE = joinRoleSlug(ePair.baseId, ePair.effort);
                              setDraftPlanner(nextP);
                              setDraftExecutor(nextE);
                              onChange(model.id, "", {
                                orchestratorPlanner: nextP,
                                orchestratorExecutor: nextE,
                              });
                            }
                          } else {
                            choose(model.id, "", event, { serviceTier: "" });
                          }
                        }}
                      >
                        <span className="agy-row-check">
                          {isSelected ? <Check size={11} /> : <span className="agy-row-dot" />}
                        </span>
                        <span className="agy-row-name">{model.name}</span>
                        {isSelected && model.supportedEfforts.length > 0 && effectiveEffort && (
                          <span className="model-effort-meta">
                            {formatEffortLong(effectiveEffort)}
                            {serviceTier ? " · Fast" : ""}
                          </span>
                        )}
                        {isSelected && model.orchestrator && (
                          <span className="model-effort-meta">Active</span>
                        )}
                        {hasSubPanel && (
                          <ChevronRight size={11} className="model-effort-chevron" />
                        )}
                      </button>
                    );
                  })}

                  {models.length === 0 && (
                    <div className="codex-model-empty">Model catalog is unavailable.</div>
                  )}
                </div>
              </div>

              {focusedModel && focusedModel.orchestrator && currentPlannerRole && currentExecutorRole && plannerPair && executorPair && (
                <div
                  className="model-effort-panel orch-config-panel"
                  data-nova-island-hover-region={position ? "true" : undefined}
                  style={{
                    top: `${effortTop}px`,
                    left: side === "left" ? "0px" : `${MODEL_MENU_WIDTH + MODEL_EFFORT_GAP}px`,
                    width: `${ORCH_MENU_WIDTH}px`,
                    maxHeight: `${menuHeight}px`,
                  }}
                  role="group"
                  aria-label="Orchestrator roles"
                >
                  <div className="orch-panel-header">
                    <span className="orch-panel-title">Orchestrator</span>
                    <button
                      type="button"
                      className="orch-done-btn"
                      onClick={(event) =>
                        choose(focusedModel.id, "", event, {
                          orchestratorPlanner: resolvedPlanner,
                          orchestratorExecutor: resolvedExecutor,
                        })
                      }
                    >
                      <Check size={11} />
                      <span>Done</span>
                    </button>
                  </div>

                  <div className="orch-role-section" role="group" aria-label="Planner role">
                    <div className="orch-role-head">
                      <span className="orch-role-tag">
                        <Compass size={11} />
                        <span>Planner</span>
                      </span>
                      <span className="orch-role-desc">Plans &amp; reviews</span>
                    </div>
                    <NovaSelect
                      compact
                      insideIslandPopover
                      className="orch-model-select"
                      menuClassName="orch-select-menu"
                      ariaLabel="Planner model"
                      value={currentPlannerRole.id}
                      options={focusedModel.orchestrator.planners.map((role) => ({
                        value: role.id,
                        label: role.name,
                      }))}
                      onChange={(nextId) => {
                        const role = focusedModel.orchestrator?.planners.find(
                          (p) => p.id === nextId
                        );
                        if (!role) return;
                        const nextEffort = role.supportedEfforts.includes(plannerPair.effort)
                          ? plannerPair.effort
                          : role.defaultEffort || role.supportedEfforts[0] || "";
                        commitOrchestrator(
                          joinRoleSlug(role.id, nextEffort),
                          resolvedExecutor
                        );
                      }}
                    />
                    <div className="orch-effort-track" role="radiogroup" aria-label="Planner effort">
                      {currentPlannerRole.supportedEfforts.map((lvl) => {
                        const active = plannerPair.effort === lvl;
                        return (
                          <button
                            key={lvl}
                            type="button"
                            role="radio"
                            aria-checked={active}
                            className={`orch-effort-seg ${active ? "is-active" : ""}`}
                            onClick={() =>
                              commitOrchestrator(
                                joinRoleSlug(currentPlannerRole.id, lvl),
                                resolvedExecutor
                              )
                            }
                          >
                            {formatEffortShort(lvl)}
                          </button>
                        );
                      })}
                    </div>
                  </div>

                  <div className="orch-divider" aria-hidden="true" />

                  <div className="orch-role-section" role="group" aria-label="Executor role">
                    <div className="orch-role-head">
                      <span className="orch-role-tag">
                        <Zap size={11} />
                        <span>Executor</span>
                      </span>
                      <span className="orch-role-desc">Writes &amp; runs</span>
                    </div>
                    <NovaSelect
                      compact
                      insideIslandPopover
                      className="orch-model-select"
                      menuClassName="orch-select-menu"
                      ariaLabel="Executor model"
                      value={currentExecutorRole.id}
                      options={focusedModel.orchestrator.executors.map((role) => ({
                        value: role.id,
                        label: role.name,
                      }))}
                      onChange={(nextId) => {
                        const role = focusedModel.orchestrator?.executors.find(
                          (ex) => ex.id === nextId
                        );
                        if (!role) return;
                        const nextEffort = role.supportedEfforts.includes(executorPair.effort)
                          ? executorPair.effort
                          : role.defaultEffort || role.supportedEfforts[0] || "";
                        commitOrchestrator(
                          resolvedPlanner,
                          joinRoleSlug(role.id, nextEffort)
                        );
                      }}
                    />
                    <div className="orch-effort-track" role="radiogroup" aria-label="Executor effort">
                      {currentExecutorRole.supportedEfforts.map((lvl) => {
                        const active = executorPair.effort === lvl;
                        return (
                          <button
                            key={lvl}
                            type="button"
                            role="radio"
                            aria-checked={active}
                            className={`orch-effort-seg ${active ? "is-active" : ""}`}
                            onClick={() =>
                              commitOrchestrator(
                                resolvedPlanner,
                                joinRoleSlug(currentExecutorRole.id, lvl)
                              )
                            }
                          >
                            {formatEffortShort(lvl)}
                          </button>
                        );
                      })}
                    </div>
                  </div>
                </div>
              )}

              {focusedModel && !focusedModel.orchestrator && (
                <div
                  className="model-effort-panel"
                  data-nova-island-hover-region={position ? "true" : undefined}
                  style={{
                    top: `${effortTop}px`,
                    left: side === "left" ? "0px" : "239px",
                    width: `${EFFORT_MENU_WIDTH}px`,
                    maxHeight: `${menuHeight}px`,
                  }}
                  role="listbox"
                  aria-label="Thinking effort"
                >
                  <div className="model-effort-heading">Thinking effort</div>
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
                        onClick={(event) =>
                          choose(focusedModel.id, level, event, {
                            serviceTier: focusedHasTiers ? draftServiceTier : "",
                          })
                        }
                      >
                        <span>{formatEffortLong(level)}</span>
                        {isChoiceSelected && <Check size={12} />}
                      </button>
                    );
                  })}

                  {focusedHasTiers && focusedModel.serviceTiers && (
                    <div className="model-tier-section">
                      <div className="model-tier-heading">
                        <Zap size={10} />
                        <span>Performance</span>
                      </div>
                      <div className="model-tier-pills" role="radiogroup" aria-label="Performance tier">
                        <button
                          type="button"
                          role="radio"
                          aria-checked={!draftServiceTier}
                          className={`model-tier-pill ${!draftServiceTier ? "is-active" : ""}`}
                          title="Standard throughput"
                          onClick={() => {
                            setDraftServiceTier("");
                            if (modelId === focusedModel.id) {
                              onChange(focusedModel.id, effectiveEffort, { serviceTier: "" });
                            }
                          }}
                        >
                          Standard
                        </button>
                        {focusedModel.serviceTiers.map((tier) => {
                          const active = draftServiceTier === tier.id;
                          return (
                            <button
                              key={tier.id}
                              type="button"
                              role="radio"
                              aria-checked={active}
                              className={`model-tier-pill ${active ? "is-active" : ""}`}
                              title={tier.description || tier.name}
                              onClick={() => {
                                setDraftServiceTier(tier.id);
                                if (modelId === focusedModel.id) {
                                  onChange(focusedModel.id, effectiveEffort, {
                                    serviceTier: tier.id,
                                  });
                                }
                              }}
                            >
                              {tier.name}
                            </button>
                          );
                        })}
                      </div>
                    </div>
                  )}
                </div>
              )}
            </div>
          </div>,
          document.body
        )}
    </div>
  );
};
