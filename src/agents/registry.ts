import {
  AgentDefaultConfig,
  AgentDescriptor,
  AgentModelOption,
  AgentOrchestratorRoleOption,
  AgentProvider,
  AgentSession,
  AgentUsageWindow,
  NovaSnapshot,
} from "../types";

export const AGENT_BRAND_LOGO_PATHS: Record<AgentProvider, string> = {
  agy: "/agent-agy.svg",
  codex_cli: "/agent-codex.png",
  claude_cli: "/agent-claude.svg",
};

export const ORCHESTRATOR_MODEL_ID = "gemini-pro-orchestrator";

export function isOrchestratorModelId(id?: string | null): boolean {
  const lower = (id ?? "").trim().toLowerCase();
  return (
    lower === "gemini-pro-orchestrator" ||
    lower === "gemini-pro-orchestrator-neon" ||
    lower === "gemini-pro-orchestrator-argon" ||
    lower === "orchestrator"
  );
}

export interface ModelEffortPair {
  modelId: string;
  effort: string;
}

export interface UsageWindowGroup {
  group: string | null;
  windows: AgentUsageWindow[];
}

export const DEFAULT_AGENT_CONFIG: AgentDefaultConfig = {
  enabled: true,
  defaultModelMode: "last_used",
  defaultModel: null,
  defaultEffort: null,
  defaultPermission: null,
  lastUsedModel: null,
  lastUsedEffort: null,
  lastUsedPermission: null,
};

/** Maps legacy AGY permission IDs (`smart`, `accept_edits`, `review`, `turbo`, etc.) onto native `agy acp` modes. */
export function normalizeAgyPermissionPreset(raw?: string | null): string {
  switch ((raw ?? "").trim().toLowerCase()) {
    case "accept_edits":
    case "accept-edits":
      return "accept-edits";
    case "default":
    case "review":
    case "request_review":
    case "ask":
      return "default";
    case "plan":
      return "plan";
    case "full_access":
    case "full-access":
    case "turbo":
      return "full_access";
    case "auto":
    case "smart":
    case "smart_auto":
    case "follow_agy":
    default:
      return "auto";
  }
}

export function normalizeAgentPermissionPreset(
  descriptor: AgentDescriptor,
  raw?: string | null
): string {
  if (descriptor.id === "agy") {
    return normalizeAgyPermissionPreset(raw);
  }
  const trimmed = (raw ?? "").trim();
  if (trimmed && descriptor.permissionPresets.some((p) => p.id === trimmed)) {
    return trimmed;
  }
  return descriptor.defaultPermissionPreset;
}

/** Fallback descriptors used only if an older core snapshot lacks `snapshot.agents`. */
function fallbackDescriptors(snapshot: NovaSnapshot): AgentDescriptor[] {
  return [
    {
      id: "agy",
      displayName: "Antigravity CLI",
      shortName: "AGY",
      iconPath: AGENT_BRAND_LOGO_PATHS.agy,
      available: snapshot.agyCliAvailable !== false,
      cliPath: null,
      capabilities: {
        persistentStream: true,
        resume: true,
        modelSelection: true,
        effortSelection: true,
        ideHookObservation: true,
        imageAttachments: true,
        usageTracking: true,
      },
      models: [],
      permissionPresets: [
        {
          id: "auto",
          label: "Auto",
          hint: "Approve edits and safe commands; ask before irreversible actions.",
        },
        {
          id: "accept-edits",
          label: "Accept edits",
          hint: "Approve file edits in the workspace without asking.",
        },
        {
          id: "default",
          label: "Default",
          hint: "Ask before edits and commands, per your permission settings.",
        },
        {
          id: "plan",
          label: "Plan",
          hint: "Plan carefully before executing a task.",
        },
        {
          id: "full_access",
          label: "Full Access",
          hint: "Bypass all CLI permission prompts (--dangerously-skip-permissions).",
        },
      ],
      defaultPermissionPreset: "auto",
    },
    {
      id: "codex_cli",
      displayName: "Codex CLI",
      shortName: "Codex",
      iconPath: AGENT_BRAND_LOGO_PATHS.codex_cli,
      available: snapshot.codexCliAvailable === true,
      cliPath: null,
      capabilities: {
        persistentStream: false,
        resume: true,
        modelSelection: true,
        effortSelection: true,
        ideHookObservation: false,
        imageAttachments: true,
        usageTracking: true,
      },
      models: (snapshot.codexModels ?? []).map((m) => ({
        id: m.id,
        name: m.name,
        supportedEfforts: m.supportedEfforts,
        defaultEffort: m.defaultEffort,
        effortInSlug: false,
      })),
      permissionPresets: [
        {
          id: "ask",
          label: "Ask for approval",
          hint: "Read and edit workspace files; ask before leaving the workspace.",
        },
        {
          id: "smart",
          label: "Approve for me",
          hint: "Codex automatically reviews approval requests.",
        },
        {
          id: "full_access",
          label: "Full Access",
          hint: "Disable sandboxing and command approvals.",
        },
        {
          id: "review",
          label: "Read Only",
          hint: "Read workspace files without making changes.",
        },
      ],
      defaultPermissionPreset: "ask",
    },
    {
      id: "claude_cli", displayName: "Claude Code", shortName: "Claude", iconPath: AGENT_BRAND_LOGO_PATHS.claude_cli,
      available: false, cliPath: null,
      capabilities: { persistentStream: false, resume: true, modelSelection: true, effortSelection: true, ideHookObservation: true, imageAttachments: true, usageTracking: false },
      models: [], permissionPresets: [
        {id:"default",label:"Default",hint:"Claude Code permission prompts."},
        {id:"acceptEdits",label:"Accept edits",hint:"Allow file edits automatically."},
        {id:"plan",label:"Plan",hint:"Plan without applying changes."},
        {id:"bypassPermissions",label:"Bypass permissions",hint:"Skip permission prompts."},
      ], defaultPermissionPreset: "default",
    },
  ];
}

export function getAgentDescriptors(snapshot: NovaSnapshot): AgentDescriptor[] {
  if (snapshot.agents && snapshot.agents.length > 0) {
    return snapshot.agents;
  }
  return fallbackDescriptors(snapshot);
}

export function getAgentConfig(
  snapshot: NovaSnapshot,
  provider: AgentProvider
): AgentDefaultConfig {
  const saved = snapshot.settings.agentConfigs?.[provider];
  return saved ? { ...DEFAULT_AGENT_CONFIG, ...saved } : { ...DEFAULT_AGENT_CONFIG };
}

export function getEnabledAgentDescriptors(snapshot: NovaSnapshot): AgentDescriptor[] {
  const all = getAgentDescriptors(snapshot);
  const enabled = all.filter((agent) => getAgentConfig(snapshot, agent.id).enabled);
  return enabled.length > 0 ? enabled : all;
}

export function getAgentDescriptor(
  snapshot: NovaSnapshot,
  provider: AgentProvider
): AgentDescriptor {
  const all = getAgentDescriptors(snapshot);
  return all.find((a) => a.id === provider) ?? all[0];
}

/** Resolves which coding agent a new chat should start with based on Settings -> Agents. */
export function resolveDefaultAgentProvider(snapshot: NovaSnapshot): AgentProvider {
  const enabled = getEnabledAgentDescriptors(snapshot);
  const setting = snapshot.settings.defaultAgentProvider ?? "last_used";

  const pickIfUsable = (id?: string | null): AgentProvider | null => {
    if (!id) return null;
    const found = enabled.find((a) => a.id === id && a.available);
    return found ? found.id : null;
  };

  if (setting === "last_used") {
    const last = pickIfUsable(snapshot.settings.lastUsedAgentProvider);
    if (last) return last;
  } else {
    const pinned = pickIfUsable(setting);
    if (pinned) return pinned;
  }

  return enabled.find((a) => a.available)?.id ?? enabled[0]?.id ?? "agy";
}

export function formatEffortShort(effort: string): string {
  const e = effort.trim().toLowerCase();
  if (e === "low") return "Low";
  if (e === "medium") return "Med";
  if (e === "high") return "High";
  if (e === "xhigh") return "XHigh";
  if (e === "max") return "Max";
  if (e === "ultra") return "Ultra";
  return effort;
}

export function formatEffortLong(effort: string): string {
  const e = effort.trim().toLowerCase();
  if (e === "xhigh") return "Extra High";
  if (!e) return "";
  return e[0].toUpperCase() + e.slice(1);
}

export function splitRoleSlug(
  slug: string | null | undefined,
  candidates: AgentOrchestratorRoleOption[]
): { baseId: string; effort: string } {
  const clean = (slug ?? "").trim().toLowerCase();
  const suffixMatch = clean.match(/^(.*)-(low|medium|high|xhigh|max|ultra)$/);
  if (suffixMatch) {
    const found = candidates.find((c) => c.id.toLowerCase() === suffixMatch[1]);
    if (found) {
      const eff = found.supportedEfforts.includes(suffixMatch[2])
        ? suffixMatch[2]
        : found.defaultEffort || found.supportedEfforts[0] || "";
      return { baseId: found.id, effort: eff };
    }
  }
  const exact = candidates.find((c) => c.id.toLowerCase() === clean);
  if (exact) {
    return {
      baseId: exact.id,
      effort: exact.defaultEffort || exact.supportedEfforts[0] || "",
    };
  }
  const fallback = candidates[0];
  if (!fallback) return { baseId: clean, effort: "" };
  return {
    baseId: fallback.id,
    effort: fallback.defaultEffort || fallback.supportedEfforts[0] || "",
  };
}

export function joinRoleSlug(baseId: string, effort?: string | null): string {
  const b = baseId.trim();
  const e = (effort ?? "").trim().toLowerCase();
  return b && e ? `${b}-${e}` : b;
}

function shortOrchestratorRoleName(
  baseId: string,
  candidates: AgentOrchestratorRoleOption[]
): string {
  const found = candidates.find((c) => c.id === baseId);
  const raw = found?.name || baseId;
  return raw
    .replace(/^Gemini\s+\d+(?:\.\d+)?\s+/i, "")
    .replace(/^Claude\s+/i, "");
}

/** Decodes a persisted/wire `(model, effort)` into UI `(modelId, effort)` for any agent descriptor. */
export function decodeModelSelection(
  descriptor: AgentDescriptor,
  rawModel?: string | null,
  rawEffort?: string | null
): ModelEffortPair {
  const cleanedModel = (rawModel ?? "").trim();
  const cleanedEffort = (rawEffort ?? "").trim();
  if (!cleanedModel || cleanedModel.toLowerCase() === "auto") {
    return { modelId: "", effort: "" };
  }

  if (isOrchestratorModelId(cleanedModel)) {
    const orchOpt = descriptor.models.find((m) => m.orchestrator || isOrchestratorModelId(m.id));
    if (orchOpt) {
      return { modelId: orchOpt.id, effort: "" };
    }
  }

  // Exact match on base model id
  const exact = descriptor.models.find((m) => m.id === cleanedModel);
  if (exact) {
    return {
      modelId: exact.id,
      effort:
        exact.supportedEfforts.length > 0
          ? cleanedEffort || exact.defaultEffort || exact.supportedEfforts[0] || ""
          : "",
    };
  }

  // Slug-encoded match (e.g. `gemini-4-carbon-low` -> family `gemini-4-carbon` + effort `low`)
  const suffixMatch = cleanedModel.match(/^(.*)-(low|medium|high|xhigh|max|ultra)$/i);
  if (suffixMatch) {
    const baseId = suffixMatch[1];
    const eff = suffixMatch[2].toLowerCase();
    const family = descriptor.models.find((m) => m.id === baseId);
    if (family) {
      return { modelId: family.id, effort: eff };
    }
  }

  return { modelId: cleanedModel, effort: cleanedEffort };
}

/** Encodes UI `(modelId, effort)` back to the wire `(model, effort)` expected by the backend adapter. */
export function encodeModelSelection(
  descriptor: AgentDescriptor,
  modelId: string,
  effort: string
): { model: string | null; effort: string | null } {
  const cleanedId = modelId.trim();
  const cleanedEffort = effort.trim();
  if (!cleanedId) {
    return { model: null, effort: null };
  }
  if (isOrchestratorModelId(cleanedId)) {
    return { model: ORCHESTRATOR_MODEL_ID, effort: null };
  }
  const opt = descriptor.models.find((m) => m.id === cleanedId);
  if (opt?.effortInSlug && opt.supportedEfforts.length > 0) {
    const chosenEffort = cleanedEffort || opt.defaultEffort || opt.supportedEfforts[0];
    return {
      model: chosenEffort ? `${opt.id}-${chosenEffort}` : opt.id,
      effort: null,
    };
  }
  return {
    model: cleanedId,
    effort: cleanedEffort || opt?.defaultEffort || null,
  };
}

/** Resolves initial `(modelId, effort, permissionPreset, serviceTier, orchestratorPlanner, orchestratorExecutor)` for a new chat or existing session. */
export function resolveInitialComposerState(
  snapshot: NovaSnapshot,
  provider: AgentProvider,
  session?: AgentSession | null
): {
  modelId: string;
  effort: string;
  permissionPreset: string;
  serviceTier: string;
  orchestratorPlanner: string;
  orchestratorExecutor: string;
} {
  const descriptor = getAgentDescriptor(snapshot, provider);
  const cfg = getAgentConfig(snapshot, provider);
  const orchOpt = descriptor.models.find((m) => m.orchestrator);
  const orchMeta = orchOpt?.orchestrator;

  let pair: ModelEffortPair;
  let serviceTier = "";
  let orchestratorPlanner = "";
  let orchestratorExecutor = "";

  if (session) {
    pair = decodeModelSelection(descriptor, session.runtimeModel, session.runtimeEffort);
    serviceTier =
      (session.runtimeServiceTier ?? "").trim() ||
      (cfg.defaultServiceTier ?? "").trim() ||
      (cfg.lastUsedServiceTier ?? "").trim();
    orchestratorPlanner =
      (session.runtimeOrchestratorPlanner ?? "").trim() ||
      (cfg.orchestratorPlanner ?? "").trim() ||
      (cfg.lastUsedOrchestratorPlanner ?? "").trim() ||
      (orchMeta?.cliPlanner ?? "").trim() ||
      (orchMeta?.defaultPlanner ?? "").trim();
    orchestratorExecutor =
      (session.runtimeOrchestratorExecutor ?? "").trim() ||
      (cfg.orchestratorExecutor ?? "").trim() ||
      (cfg.lastUsedOrchestratorExecutor ?? "").trim() ||
      (orchMeta?.cliExecutor ?? "").trim() ||
      (orchMeta?.defaultExecutor ?? "").trim();
  } else if (cfg.defaultModelMode === "pinned") {
    pair = decodeModelSelection(descriptor, cfg.defaultModel, cfg.defaultEffort);
    serviceTier = (cfg.defaultServiceTier ?? "").trim();
    orchestratorPlanner =
      (cfg.orchestratorPlanner ?? "").trim() ||
      (orchMeta?.cliPlanner ?? "").trim() ||
      (orchMeta?.defaultPlanner ?? "").trim();
    orchestratorExecutor =
      (cfg.orchestratorExecutor ?? "").trim() ||
      (orchMeta?.cliExecutor ?? "").trim() ||
      (orchMeta?.defaultExecutor ?? "").trim();
  } else if (cfg.defaultModelMode === "last_used") {
    pair = decodeModelSelection(descriptor, cfg.lastUsedModel, cfg.lastUsedEffort);
    serviceTier =
      (cfg.lastUsedServiceTier ?? "").trim() || (cfg.defaultServiceTier ?? "").trim();
    orchestratorPlanner =
      (cfg.lastUsedOrchestratorPlanner ?? "").trim() ||
      (cfg.orchestratorPlanner ?? "").trim() ||
      (orchMeta?.cliPlanner ?? "").trim() ||
      (orchMeta?.defaultPlanner ?? "").trim();
    orchestratorExecutor =
      (cfg.lastUsedOrchestratorExecutor ?? "").trim() ||
      (cfg.orchestratorExecutor ?? "").trim() ||
      (orchMeta?.cliExecutor ?? "").trim() ||
      (orchMeta?.defaultExecutor ?? "").trim();
  } else {
    pair = { modelId: "", effort: "" };
    serviceTier = (cfg.defaultServiceTier ?? "").trim();
    orchestratorPlanner =
      (orchMeta?.cliPlanner ?? "").trim() || (orchMeta?.defaultPlanner ?? "").trim();
    orchestratorExecutor =
      (orchMeta?.cliExecutor ?? "").trim() || (orchMeta?.defaultExecutor ?? "").trim();
  }

  let rawPermission: string | null | undefined;
  if (session) {
    if (session.runtimePermissionPreset) {
      rawPermission = session.runtimePermissionPreset;
    } else if (session.runtimeSandbox === "read-only") {
      rawPermission = "review";
    } else if (
      session.runtimeSandbox === "danger-full-access" ||
      session.runtimeApproval === "never"
    ) {
      rawPermission = "full_access";
    } else if (session.runtimeApproval === "approve-for-me") {
      rawPermission = "smart";
    } else {
      rawPermission = cfg.defaultPermission || cfg.lastUsedPermission;
    }
  } else {
    rawPermission = cfg.defaultPermission || cfg.lastUsedPermission;
  }

  return {
    modelId: pair.modelId,
    effort: pair.effort,
    permissionPreset: normalizeAgentPermissionPreset(descriptor, rawPermission),
    serviceTier,
    orchestratorPlanner,
    orchestratorExecutor,
  };
}

export function formatModelTriggerLabel(
  descriptor: AgentDescriptor,
  modelId: string,
  effort: string,
  fallbackLabel: string,
  extras?: {
    serviceTier?: string | null;
    orchestratorPlanner?: string | null;
    orchestratorExecutor?: string | null;
  }
): string {
  if (!modelId) {
    if (extras?.serviceTier) {
      const matched = descriptor.models
        .flatMap((m) => m.serviceTiers ?? [])
        .find((t) => t.id === extras.serviceTier);
      if (matched) return `${fallbackLabel} · ${matched.name}`;
    }
    return fallbackLabel;
  }
  const opt: AgentModelOption | undefined = descriptor.models.find(
    (m) => m.id === modelId || (isOrchestratorModelId(modelId) && isOrchestratorModelId(m.id))
  );
  if (opt) {
    if (opt.orchestrator) {
      const p = splitRoleSlug(
        extras?.orchestratorPlanner || opt.orchestrator.cliPlanner || opt.orchestrator.defaultPlanner,
        opt.orchestrator.planners
      );
      const e = splitRoleSlug(
        extras?.orchestratorExecutor || opt.orchestrator.cliExecutor || opt.orchestrator.defaultExecutor,
        opt.orchestrator.executors
      );
      const pName = shortOrchestratorRoleName(p.baseId, opt.orchestrator.planners);
      const eName = shortOrchestratorRoleName(e.baseId, opt.orchestrator.executors);
      return pName && eName ? `${opt.name} · ${pName} → ${eName}` : opt.name;
    }
    const parts = [opt.name];
    if (opt.supportedEfforts.length > 0) {
      const eff = effort || opt.defaultEffort || "";
      if (eff) parts.push(formatEffortShort(eff));
    }
    if (extras?.serviceTier && (opt.serviceTiers?.length ?? 0) > 0) {
      const tier = opt.serviceTiers!.find((t) => t.id === extras.serviceTier);
      if (tier) parts.push(tier.name);
    }
    return parts.join(" · ");
  }
  const cleanModel = modelId.trim();
  return effort ? `${cleanModel} · ${formatEffortShort(effort)}` : cleanModel;
}

/** Single shared check identifying NOVA-managed CLI sessions vs observed Antigravity App sessions. */
export function isNovaCliSession(session: AgentSession): boolean {
  if (session.runtimeProvider) return true;
  const transcriptPath = session.transcriptPath?.replace(/\\/g, "/").toLowerCase() ?? "";
  const isAppTranscript =
    transcriptPath.includes("/.gemini/antigravity/") &&
    !transcriptPath.includes("/.gemini/antigravity-cli/");
  if (isAppTranscript) return false;
  return (
    transcriptPath.includes("/.gemini/antigravity-cli/") ||
    Boolean(session.cliConversationId) ||
    session.conversationId.startsWith("pending-")
  );
}

/**
 * Groups usage windows under their respective `group` heading while preserving
 * backend insertion order (fixes the flat-header + flat-cards visual bug).
 */
export function groupUsageWindows(windows: AgentUsageWindow[]): UsageWindowGroup[] {
  const byKey = new Map<string, UsageWindowGroup>();
  const ordered: UsageWindowGroup[] = [];
  for (const win of windows) {
    const groupLabel = win.group?.trim() || null;
    const key = groupLabel ?? "__ungrouped__";
    let bucket = byKey.get(key);
    if (!bucket) {
      bucket = { group: groupLabel, windows: [] };
      byKey.set(key, bucket);
      ordered.push(bucket);
    }
    bucket.windows.push(win);
  }
  return ordered;
}
