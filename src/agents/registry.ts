import {
  AgentDefaultConfig,
  AgentDescriptor,
  AgentModelOption,
  AgentProvider,
  AgentSession,
  AgentUsageWindow,
  NovaSnapshot,
} from "../types";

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
      iconPath: "/agent-agy.svg",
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
      iconPath: "/agent-codex.png",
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

/** Resolves initial `(modelId, effort, permissionPreset)` for a new chat or existing session. */
export function resolveInitialComposerState(
  snapshot: NovaSnapshot,
  provider: AgentProvider,
  session?: AgentSession | null
): {
  modelId: string;
  effort: string;
  permissionPreset: string;
} {
  const descriptor = getAgentDescriptor(snapshot, provider);
  const cfg = getAgentConfig(snapshot, provider);

  let pair: ModelEffortPair;
  if (session) {
    pair = decodeModelSelection(descriptor, session.runtimeModel, session.runtimeEffort);
  } else if (cfg.defaultModelMode === "pinned") {
    pair = decodeModelSelection(descriptor, cfg.defaultModel, cfg.defaultEffort);
  } else if (cfg.defaultModelMode === "last_used") {
    pair = decodeModelSelection(descriptor, cfg.lastUsedModel, cfg.lastUsedEffort);
  } else {
    pair = { modelId: "", effort: "" };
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
  };
}

export function formatModelTriggerLabel(
  descriptor: AgentDescriptor,
  modelId: string,
  effort: string,
  fallbackLabel: string
): string {
  if (!modelId) return fallbackLabel;
  const opt: AgentModelOption | undefined = descriptor.models.find((m) => m.id === modelId);
  if (opt) {
    if (opt.supportedEfforts.length > 0) {
      const eff = effort || opt.defaultEffort || "";
      return eff ? `${opt.name} · ${formatEffortShort(eff)}` : opt.name;
    }
    return opt.name;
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
