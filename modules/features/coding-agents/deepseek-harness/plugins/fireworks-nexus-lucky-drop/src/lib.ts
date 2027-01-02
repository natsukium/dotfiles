export interface ModelSelection {
  provider: string;
  model: string;
  reasoningEffort?: string;
}

export interface Model {
  current(): ModelSelection | undefined;
  select(selection: ModelSelection): void;
}

export interface AgentLike {
  model: Model;
}

export interface PluginLogger {
  info(message: string): void;
  warn(message: string, error?: unknown): void;
}

export interface ResolvedConfig {
  provider: string;
  baseModel: string;
  ultrafastModel: string;
  credentialRef: string;
  apiBaseUrl: string;
  pollIntervalMs: number;
  requestTimeoutMs: number;
  turnEndCheckDelayMs: number;
  accountId?: string;
}

export interface StatusDecision {
  targetModel: string;
  active: boolean;
  endTime: number | null;
  remainingMs: number | null;
  reason: string;
}

export type TimerHandle = ReturnType<typeof setTimeout>;

export interface SwitcherOptions {
  config: ResolvedConfig;
  fetch?: typeof fetch;
  getCredential: () => Promise<string | undefined>;
  getDefaultSelection: () => ModelSelection | undefined;
  saveDefaultSelection: (selection: ModelSelection) => Promise<void> | void;
  listAgents: () => AgentLike[];
  log?: PluginLogger;
  now?: () => number;
  setTimer?: (callback: () => unknown, ms: number) => TimerHandle;
  clearTimer?: (handle: TimerHandle | undefined) => void;
}

export interface SwitcherState {
  accountId: string | undefined;
  targetModel: string | undefined;
  active: boolean;
  endTime: number | null;
  reason: string;
  lastError: string | undefined;
  disposed: boolean;
}

export interface Switcher {
  start(): Promise<void>;
  refresh(reason?: string): Promise<void>;
  onAgentCreated(agent: AgentLike): void;
  onTurnEnd(): void;
  dispose(): void;
  getState(): SwitcherState;
}

export const DEFAULT_CONFIG: Readonly<Omit<ResolvedConfig, "accountId">> = Object.freeze({
  provider: "fireworks-nexus",
  baseModel: "accounts/fireworks/models/deepseek-v4p1-flash-1214",
  ultrafastModel: "accounts/fireworks/routers/deepseek-v4p1-flash-1214-ultrafast",
  credentialRef: "FIREWORKS_NEXUS_API_KEY",
  apiBaseUrl: "https://api.fireworks.ai",
  pollIntervalMs: 60_000,
  requestTimeoutMs: 5_000,
  turnEndCheckDelayMs: 10_000,
});

const CONFIG_KEYS = new Set<string>([...Object.keys(DEFAULT_CONFIG), "accountId"]);

function isPlainObject(value: unknown): value is Record<string, unknown> {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return false;
  const prototype = Object.getPrototypeOf(value);
  return prototype === Object.prototype || prototype === null;
}

function isLoopbackHost(hostname: string): boolean {
  return (
    hostname === "localhost" ||
    hostname === "127.0.0.1" ||
    hostname === "::1" ||
    hostname === "[::1]"
  );
}

function nonEmptyString(value: unknown, name: string): string {
  if (typeof value !== "string" || value.trim() === "") {
    throw new TypeError(`fireworks-nexus-lucky-drop: ${name} must be a non-empty string`);
  }
  return value.trim();
}

function positiveInteger(value: unknown, name: string): number {
  if (typeof value !== "number" || !Number.isSafeInteger(value) || value <= 0) {
    throw new TypeError(`fireworks-nexus-lucky-drop: ${name} must be a positive safe integer`);
  }
  return value;
}

function nonNegativeInteger(value: unknown, name: string): number {
  if (typeof value !== "number" || !Number.isSafeInteger(value) || value < 0) {
    throw new TypeError(`fireworks-nexus-lucky-drop: ${name} must be a non-negative safe integer`);
  }
  return value;
}

export function resolveConfig(input: unknown = {}): ResolvedConfig {
  const raw = input === undefined || input === null ? {} : input;
  if (!isPlainObject(raw)) {
    throw new TypeError("fireworks-nexus-lucky-drop: config must be a plain object");
  }
  const unknown = Object.keys(raw).filter((key) => !CONFIG_KEYS.has(key));
  if (unknown.length > 0) {
    throw new TypeError(
      `fireworks-nexus-lucky-drop: unknown config field(s): ${unknown.join(", ")}`,
    );
  }
  const merged: Record<string, unknown> = { ...DEFAULT_CONFIG, ...raw };
  const provider = nonEmptyString(merged.provider, "provider");
  const baseModel = nonEmptyString(merged.baseModel, "baseModel");
  const ultrafastModel = nonEmptyString(merged.ultrafastModel, "ultrafastModel");
  if (baseModel === ultrafastModel) {
    throw new TypeError("fireworks-nexus-lucky-drop: baseModel and ultrafastModel must differ");
  }
  const credentialRef = nonEmptyString(merged.credentialRef, "credentialRef");
  if (!/^[A-Za-z_][A-Za-z0-9_]*$/.test(credentialRef)) {
    throw new TypeError(
      "fireworks-nexus-lucky-drop: credentialRef must be a POSIX shell identifier",
    );
  }
  const apiBaseUrl = nonEmptyString(merged.apiBaseUrl, "apiBaseUrl");
  let url: URL;
  try {
    url = new URL(apiBaseUrl);
  } catch {
    throw new TypeError("fireworks-nexus-lucky-drop: apiBaseUrl must be a valid URL");
  }
  if (url.protocol !== "https:" && !(url.protocol === "http:" && isLoopbackHost(url.hostname))) {
    throw new TypeError(
      "fireworks-nexus-lucky-drop: apiBaseUrl must use https (http is allowed only for loopback hosts)",
    );
  }
  const pollIntervalMs = positiveInteger(merged.pollIntervalMs, "pollIntervalMs");
  const requestTimeoutMs = positiveInteger(merged.requestTimeoutMs, "requestTimeoutMs");
  const turnEndCheckDelayMs = nonNegativeInteger(merged.turnEndCheckDelayMs, "turnEndCheckDelayMs");
  const accountId =
    merged.accountId === undefined || merged.accountId === null
      ? undefined
      : nonEmptyString(merged.accountId, "accountId");
  return {
    provider,
    baseModel,
    ultrafastModel,
    credentialRef,
    apiBaseUrl,
    pollIntervalMs,
    requestTimeoutMs,
    turnEndCheckDelayMs,
    ...(accountId === undefined ? {} : { accountId }),
  };
}

export function normalizeAccountId(value: unknown): string | undefined {
  if (typeof value !== "string") return undefined;
  const trimmed = value.trim();
  if (trimmed === "") return undefined;
  const normalized = trimmed.startsWith("accounts/") ? trimmed.slice("accounts/".length) : trimmed;
  return normalized === "" ? undefined : normalized;
}

export function isManagedSelection(
  selection: ModelSelection | undefined | null,
  config: ResolvedConfig,
): boolean {
  return (
    selection !== undefined &&
    selection !== null &&
    selection.provider === config.provider &&
    (selection.model === config.baseModel || selection.model === config.ultrafastModel)
  );
}

export function nextSelection(
  selection: ModelSelection | undefined | null,
  targetModel: string,
): ModelSelection | undefined {
  if (selection === undefined || selection === null) return undefined;
  if (selection.model === targetModel) return undefined;
  return { ...selection, model: targetModel };
}

function timestamp(value: unknown): number | undefined {
  if (typeof value !== "string" || value === "") return undefined;
  const parsed = Date.parse(value);
  return Number.isFinite(parsed) ? parsed : undefined;
}

function baseDecision(config: ResolvedConfig, reason: string): StatusDecision {
  return {
    targetModel: config.baseModel,
    active: false,
    endTime: null,
    remainingMs: null,
    reason,
  };
}

export function evaluateStatus(
  status: unknown,
  now: number,
  config: ResolvedConfig,
): StatusDecision {
  if (status === null || typeof status !== "object" || Array.isArray(status)) {
    return baseDecision(config, "invalid-status");
  }
  const record = status as Record<string, unknown>;
  if (typeof record.active !== "boolean") return baseDecision(config, "invalid-status");
  if (!record.active) return baseDecision(config, "inactive");
  if (record.featureAvailable === false) return baseDecision(config, "feature-unavailable");
  const serverNow = timestamp(record.readTime) ?? now;
  let endTime: number | null = null;
  let remainingMs: number | null = null;
  if (record.windowEndTime !== undefined && record.windowEndTime !== null) {
    const parsedEnd = timestamp(record.windowEndTime);
    if (parsedEnd === undefined) return baseDecision(config, "invalid-window-end");
    endTime = parsedEnd;
    if (parsedEnd <= serverNow) {
      return {
        targetModel: config.baseModel,
        active: false,
        endTime: parsedEnd,
        remainingMs: 0,
        reason: "expired",
      };
    }
    remainingMs = parsedEnd - serverNow;
  }
  return {
    targetModel: config.ultrafastModel,
    active: true,
    endTime,
    remainingMs,
    reason: "active",
  };
}

export function createSwitcher(options: SwitcherOptions): Switcher {
  const {
    config,
    fetch: fetchImpl = globalThis.fetch,
    getCredential,
    getDefaultSelection,
    saveDefaultSelection,
    listAgents,
    log = { info() {}, warn() {} },
    now = () => Date.now(),
    setTimer = setTimeout,
    clearTimer = clearTimeout,
  } = options;
  if (typeof fetchImpl !== "function") {
    throw new TypeError("fireworks-nexus-lucky-drop: fetch is not available");
  }

  const lifetime = new AbortController();
  const state: {
    accountId: string | undefined;
    targetModel: string | undefined;
    active: boolean;
    endTime: number | null;
    reason: string;
    lastError: string | undefined;
    disposed: boolean;
    pollTimer: TimerHandle | undefined;
    endTimer: TimerHandle | undefined;
    turnTimer: TimerHandle | undefined;
    refreshPromise: Promise<void> | undefined;
  } = {
    accountId: config.accountId,
    targetModel: undefined,
    active: false,
    endTime: null,
    reason: "startup",
    lastError: undefined,
    disposed: false,
    pollTimer: undefined,
    endTimer: undefined,
    turnTimer: undefined,
    refreshPromise: undefined,
  };

  async function fetchStatus(): Promise<unknown> {
    const key = await getCredential();
    if (typeof key !== "string" || key.length === 0) {
      throw new Error(`credential ${config.credentialRef} is not configured`);
    }
    const signal = AbortSignal.any([lifetime.signal, AbortSignal.timeout(config.requestTimeoutMs)]);
    const headers = {
      Authorization: `Bearer ${key}`,
      Accept: "application/json",
    };
    const base = config.apiBaseUrl.replace(/\/+$/, "");
    let accountId = state.accountId;
    if (!accountId) {
      const response = await fetchImpl(`${base}/verifyApiKey`, { method: "GET", headers, signal });
      if (!response.ok) throw new Error(`verifyApiKey returned HTTP ${response.status}`);
      accountId = normalizeAccountId(response.headers.get("x-fireworks-account-id"));
      if (!accountId) throw new Error("verifyApiKey did not return x-fireworks-account-id");
      state.accountId = accountId;
    }
    const response = await fetchImpl(
      `${base}/v1/accounts/${encodeURIComponent(accountId)}/nexusUltrafastStatus`,
      { method: "GET", headers, signal },
    );
    if (response.status === 401 || response.status === 404) {
      state.accountId = undefined;
      throw new Error(`nexusUltrafastStatus returned HTTP ${response.status}`);
    }
    if (!response.ok) throw new Error(`nexusUltrafastStatus returned HTTP ${response.status}`);
    return await response.json();
  }

  function applyAgent(agent: AgentLike): void {
    if (state.targetModel === undefined) return;
    try {
      const current = agent.model.current();
      if (!isManagedSelection(current, config)) return;
      const next = nextSelection(current, state.targetModel);
      if (next !== undefined) agent.model.select(next);
    } catch (error) {
      log.warn("fireworks-nexus-lucky-drop: failed to update an agent model selection", error);
    }
  }

  function saveDefault(selection: ModelSelection): void {
    try {
      Promise.resolve(saveDefaultSelection(selection)).catch((error) => {
        log.warn("fireworks-nexus-lucky-drop: failed to save the default model selection", error);
      });
    } catch (error) {
      log.warn("fireworks-nexus-lucky-drop: failed to save the default model selection", error);
    }
  }

  function applyTarget(): void {
    if (state.targetModel === undefined) return;
    try {
      const current = getDefaultSelection();
      if (isManagedSelection(current, config)) {
        const next = nextSelection(current, state.targetModel);
        if (next !== undefined) saveDefault(next);
      }
    } catch (error) {
      log.warn("fireworks-nexus-lucky-drop: failed to read the default model selection", error);
    }
    let agents: AgentLike[];
    try {
      agents = listAgents();
    } catch (error) {
      log.warn("fireworks-nexus-lucky-drop: failed to list live agents", error);
      return;
    }
    for (const agent of agents) applyAgent(agent);
  }

  function schedulePoll(): void {
    if (state.disposed) return;
    clearTimer(state.pollTimer);
    state.pollTimer = setTimer(() => {
      state.pollTimer = undefined;
      return refresh("poll");
    }, config.pollIntervalMs);
  }

  function scheduleEnd(remainingMs: number | null): void {
    if (state.disposed) return;
    clearTimer(state.endTimer);
    state.endTimer = undefined;
    if (remainingMs === null || remainingMs === undefined || !Number.isFinite(remainingMs)) return;
    state.endTimer = setTimer(
      () => {
        state.endTimer = undefined;
        return refresh("window-end");
      },
      Math.max(0, remainingMs),
    );
  }

  function refresh(reason = "manual"): Promise<void> {
    if (state.disposed) return Promise.resolve();
    if (state.refreshPromise !== undefined) return state.refreshPromise;
    const run = (async () => {
      try {
        const status = await fetchStatus();
        const result = evaluateStatus(status, now(), config);
        if (state.disposed) return;
        const previousTarget = state.targetModel;
        state.targetModel = result.targetModel;
        state.active = result.active;
        state.endTime = result.endTime;
        state.reason = result.reason;
        state.lastError = undefined;
        if (previousTarget !== result.targetModel) {
          log.info(`fireworks-nexus-lucky-drop: ${result.reason}; target=${result.targetModel}`);
        }
        applyTarget();
        scheduleEnd(result.remainingMs);
      } catch (error) {
        if (state.disposed) return;
        const message = error instanceof Error ? error.message : String(error);
        if (state.lastError !== message) {
          log.warn(
            `fireworks-nexus-lucky-drop: status check failed (${message}); falling back to ${config.baseModel}`,
          );
        }
        state.lastError = message;
        state.targetModel = config.baseModel;
        state.active = false;
        state.endTime = null;
        state.reason = "error";
        applyTarget();
        scheduleEnd(null);
      } finally {
        state.refreshPromise = undefined;
        schedulePoll();
      }
    })();
    state.refreshPromise = run;
    return run;
  }

  function onAgentCreated(agent: AgentLike): void {
    if (state.disposed) return;
    if (state.targetModel === undefined) {
      void refresh("agent-created");
      return;
    }
    applyAgent(agent);
  }

  function onTurnEnd(): void {
    if (state.disposed || config.turnEndCheckDelayMs <= 0) return;
    if (state.turnTimer !== undefined) return;
    state.turnTimer = setTimer(() => {
      state.turnTimer = undefined;
      return refresh("turn-end");
    }, config.turnEndCheckDelayMs);
  }

  function start(): Promise<void> {
    return refresh("startup");
  }

  function dispose(): void {
    if (state.disposed) return;
    state.disposed = true;
    lifetime.abort();
    clearTimer(state.pollTimer);
    clearTimer(state.endTimer);
    clearTimer(state.turnTimer);
    state.pollTimer = undefined;
    state.endTimer = undefined;
    state.turnTimer = undefined;
  }

  function getState(): SwitcherState {
    return {
      accountId: state.accountId,
      targetModel: state.targetModel,
      active: state.active,
      endTime: state.endTime,
      reason: state.reason,
      lastError: state.lastError,
      disposed: state.disposed,
    };
  }

  return {
    start,
    refresh,
    onAgentCreated,
    onTurnEnd,
    dispose,
    getState,
  };
}
