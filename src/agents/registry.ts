import {
  AgentDefaultConfig,
  AgentDescriptor,
  AgentModelOption,
  AgentProvider,
  AgentSession,
  AgentUsageWindow,
  NovaSnapshot,
} from "../types";
import { Lang } from "../i18n";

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
  defaultMode: null,
  lastUsedModel: null,
  lastUsedEffort: null,
  lastUsedPermission: null,
  lastUsedMode: null,
};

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
        modes: true,
        hostPermissionControls: true,
        ideHookObservation: true,
        imageAttachments: true,
        usageTracking: true,
      },
      models: [],
      permissionPresets: [
        { id: "follow_agy", label: "Follow AGY", hint: "Follow Antigravity IDE's Turbo / Auto / Review setting" },
        { id: "turbo", label: "Turbo", hint: "Auto-approve commands without prompts" },
        { id: "smart_auto", label: "Smart", hint: "Auto-approve safe actions; ask on risky commands" },
        { id: "request_review", label: "Review", hint: "Ask in NOVA before running commands" },
      ],
      defaultPermissionPreset: "follow_agy",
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
        modes: false,
        hostPermissionControls: false,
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
        { id: "ask", label: "Ask for approval", hint: "Read and edit workspace files; ask before leaving the workspace." },
        { id: "smart", label: "Approve for me", hint: "Codex automatically reviews approval requests." },
        { id: "full_access", label: "Full Access", hint: "Disable sandboxing and command approvals." },
        { id: "review", label: "Read Only", hint: "Read workspace files without making changes." },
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

/** Resolves initial `(modelId, effort, permissionPreset, mode)` for a new chat or existing session. */
export function resolveInitialComposerState(
  snapshot: NovaSnapshot,
  provider: AgentProvider,
  session?: AgentSession | null
): {
  modelId: string;
  effort: string;
  permissionPreset: string;
  mode: "auto" | "accept-edits" | "plan";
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

  let permissionPreset = descriptor.defaultPermissionPreset;
  if (session) {
    if (session.runtimePermissionPreset) {
      permissionPreset = session.runtimePermissionPreset;
    } else if (session.runtimeSandbox === "read-only") {
      permissionPreset = "review";
    } else if (
      session.runtimeSandbox === "danger-full-access" ||
      session.runtimeApproval === "never"
    ) {
      permissionPreset = "full_access";
    } else if (session.runtimeApproval === "approve-for-me") {
      permissionPreset = "smart";
    }
  } else {
    permissionPreset =
      cfg.defaultPermission || cfg.lastUsedPermission || descriptor.defaultPermissionPreset;
  }

  const rawMode = session?.runtimeMode || cfg.defaultMode || cfg.lastUsedMode || "auto";
  const mode: "auto" | "accept-edits" | "plan" =
    rawMode === "accept-edits" || rawMode === "plan" ? rawMode : "auto";

  return {
    modelId: pair.modelId,
    effort: pair.effort,
    permissionPreset,
    mode,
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
  const compact = modelId
    .replace(/^gemini-/i, "")
    .replace(/^claude-/i, "")
    .slice(0, 22);
  return effort ? `${compact} · ${formatEffortShort(effort)}` : compact;
}

export function formatLocalizedPermission(
  preset: { label: string; hint: string; labelTh?: string | null; hintTh?: string | null },
  lang: Lang
): { label: string; hint: string } {
  return {
    label: lang === "th" && preset.labelTh ? preset.labelTh : preset.label,
    hint: lang === "th" && preset.hintTh ? preset.hintTh : preset.hint,
  };
}

/** Single shared check identifying NOVA-managed CLI sessions vs observed Antigravity IDE sessions. */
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
