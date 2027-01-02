import test from "node:test";
import assert from "node:assert/strict";
import {
  DEFAULT_CONFIG,
  createSwitcher,
  evaluateStatus,
  isManagedSelection,
  nextSelection,
  normalizeAccountId,
  resolveConfig,
} from "../dist/lib.js";

function response(status, body, headers = {}) {
  return {
    ok: status >= 200 && status < 300,
    status,
    headers: new Headers(headers),
    async json() {
      return body;
    },
  };
}

function createTimers() {
  let nextId = 1;
  const timers = new Map();
  return {
    setTimer(fn, ms) {
      const id = nextId++;
      timers.set(id, { id, fn, ms });
      return id;
    },
    clearTimer(id) {
      timers.delete(id);
    },
    pending() {
      return [...timers.values()];
    },
  };
}

const STATUS_ACTIVE = {
  active: true,
  featureAvailable: true,
  readTime: "2027-01-02T08:00:00Z",
  windowEndTime: "2027-01-02T09:00:00Z",
};

test("active status switches managed selections to ultrafast and preserves reasoning effort", async () => {
  const saved = [];
  const selected = [];
  const logs = [];
  const timers = createTimers();
  const agents = [
    {
      model: {
        current: () => ({
          provider: "fireworks-nexus",
          model: DEFAULT_CONFIG.baseModel,
          reasoningEffort: "low",
        }),
        select: (selection) => selected.push(selection),
      },
    },
    {
      model: {
        current: () => ({
          provider: "fireworks-nexus",
          model: "accounts/fireworks/routers/deepseek-v4p1-flash-1214-flex",
        }),
        select: (selection) => selected.push(selection),
      },
    },
    {
      model: {
        current: () => ({ provider: "openai-codex", model: "gpt-6-luna" }),
        select: (selection) => selected.push(selection),
      },
    },
  ];
  const switcher = createSwitcher({
    config: resolveConfig({}),
    fetch: async (url) => {
      if (String(url).endsWith("/verifyApiKey")) {
        return response(200, {}, { "x-fireworks-account-id": "accounts/test" });
      }
      return response(200, STATUS_ACTIVE);
    },
    getCredential: async () => "fw_test",
    getDefaultSelection: () => ({
      provider: "fireworks-nexus",
      model: DEFAULT_CONFIG.baseModel,
      reasoningEffort: "high",
    }),
    saveDefaultSelection: async (selection) => saved.push(selection),
    listAgents: () => agents,
    log: {
      info: (message) => logs.push(["info", message]),
      warn: (message) => logs.push(["warn", message]),
    },
    now: () => Date.parse("2027-01-02T08:00:00Z"),
    setTimer: timers.setTimer,
    clearTimer: timers.clearTimer,
  });

  await switcher.start();

  assert.deepEqual(saved, [
    {
      provider: "fireworks-nexus",
      model: DEFAULT_CONFIG.ultrafastModel,
      reasoningEffort: "high",
    },
  ]);
  assert.deepEqual(selected, [
    {
      provider: "fireworks-nexus",
      model: DEFAULT_CONFIG.ultrafastModel,
      reasoningEffort: "low",
    },
  ]);
  assert.equal(switcher.getState().targetModel, DEFAULT_CONFIG.ultrafastModel);
  assert.equal(switcher.getState().reason, "active");
  assert.ok(timers.pending().some((timer) => timer.ms === 60_000));
  assert.ok(timers.pending().some((timer) => timer.ms === 3_600_000));
  assert.equal(logs.filter(([level]) => level === "info").length, 1);
  switcher.dispose();
});

test("inactive status switches managed selections to base", async () => {
  const saved = [];
  const timers = createTimers();
  const switcher = createSwitcher({
    config: resolveConfig({}),
    fetch: async (url) => {
      if (String(url).endsWith("/verifyApiKey")) {
        return response(200, {}, { "x-fireworks-account-id": "accounts/test" });
      }
      return response(200, { active: false, featureAvailable: true });
    },
    getCredential: async () => "fw_test",
    getDefaultSelection: () => ({
      provider: "fireworks-nexus",
      model: DEFAULT_CONFIG.ultrafastModel,
    }),
    saveDefaultSelection: async (selection) => saved.push(selection),
    listAgents: () => [],
    now: () => Date.parse("2027-01-02T08:00:00Z"),
    setTimer: timers.setTimer,
    clearTimer: timers.clearTimer,
  });

  await switcher.start();

  assert.deepEqual(saved, [
    {
      provider: "fireworks-nexus",
      model: DEFAULT_CONFIG.baseModel,
    },
  ]);
  assert.equal(switcher.getState().targetModel, DEFAULT_CONFIG.baseModel);
  assert.equal(switcher.getState().reason, "inactive");
  switcher.dispose();
});

test("status failures fall back to base and warn once for the same failure", async () => {
  const saved = [];
  const warnings = [];
  const timers = createTimers();
  let defaultSelection = {
    provider: "fireworks-nexus",
    model: DEFAULT_CONFIG.ultrafastModel,
  };
  const switcher = createSwitcher({
    config: resolveConfig({}),
    fetch: async () => {
      throw new Error("network down");
    },
    getCredential: async () => "fw_test",
    getDefaultSelection: () => defaultSelection,
    saveDefaultSelection: async (selection) => {
      saved.push(selection);
      defaultSelection = selection;
    },
    listAgents: () => [],
    log: {
      info() {},
      warn: (message) => warnings.push(message),
    },
    now: () => Date.parse("2027-01-02T08:00:00Z"),
    setTimer: timers.setTimer,
    clearTimer: timers.clearTimer,
  });

  await switcher.start();
  await switcher.refresh("manual");

  assert.deepEqual(saved, [
    {
      provider: "fireworks-nexus",
      model: DEFAULT_CONFIG.baseModel,
    },
  ]);
  assert.equal(switcher.getState().targetModel, DEFAULT_CONFIG.baseModel);
  assert.equal(switcher.getState().reason, "error");
  assert.equal(warnings.length, 1);
  assert.match(warnings[0], /network down/);
  switcher.dispose();
});

test("the window-end timer refreshes and returns to base", async () => {
  const saved = [];
  const timers = createTimers();
  let active = true;
  const switcher = createSwitcher({
    config: resolveConfig({}),
    fetch: async (url) => {
      if (String(url).endsWith("/verifyApiKey")) {
        return response(200, {}, { "x-fireworks-account-id": "accounts/test" });
      }
      return response(200, active ? STATUS_ACTIVE : { active: false });
    },
    getCredential: async () => "fw_test",
    getDefaultSelection: () => ({
      provider: "fireworks-nexus",
      model: saved.at(-1)?.model ?? DEFAULT_CONFIG.baseModel,
    }),
    saveDefaultSelection: async (selection) => saved.push(selection),
    listAgents: () => [],
    now: () => Date.parse("2027-01-02T08:00:00Z"),
    setTimer: timers.setTimer,
    clearTimer: timers.clearTimer,
  });

  await switcher.start();
  assert.equal(switcher.getState().targetModel, DEFAULT_CONFIG.ultrafastModel);
  const endTimer = timers.pending().find((timer) => timer.ms === 3_600_000);
  assert.ok(endTimer);
  active = false;
  await endTimer.fn();
  assert.equal(switcher.getState().targetModel, DEFAULT_CONFIG.baseModel);
  assert.equal(saved.at(-1).model, DEFAULT_CONFIG.baseModel);
  switcher.dispose();
});

test("turn-end checks are scheduled once and can be disabled", async () => {
  const timers = createTimers();
  const switcher = createSwitcher({
    config: resolveConfig({}),
    fetch: async (url) => {
      if (String(url).endsWith("/verifyApiKey")) {
        return response(200, {}, { "x-fireworks-account-id": "accounts/test" });
      }
      return response(200, { active: false });
    },
    getCredential: async () => "fw_test",
    getDefaultSelection: () => undefined,
    saveDefaultSelection: async () => {},
    listAgents: () => [],
    now: () => Date.parse("2027-01-02T08:00:00Z"),
    setTimer: timers.setTimer,
    clearTimer: timers.clearTimer,
  });

  await switcher.start();
  switcher.onTurnEnd();
  switcher.onTurnEnd();
  assert.equal(timers.pending().filter((timer) => timer.ms === 10_000).length, 1);
  switcher.dispose();
});

test("turn-end checks are not scheduled when disabled", async () => {
  const timers = createTimers();
  const switcher = createSwitcher({
    config: resolveConfig({ turnEndCheckDelayMs: 0 }),
    fetch: async (url) => {
      if (String(url).endsWith("/verifyApiKey")) {
        return response(200, {}, { "x-fireworks-account-id": "accounts/test" });
      }
      return response(200, { active: false });
    },
    getCredential: async () => "fw_test",
    getDefaultSelection: () => undefined,
    saveDefaultSelection: async () => {},
    listAgents: () => [],
    now: () => Date.parse("2027-01-02T08:00:00Z"),
    setTimer: timers.setTimer,
    clearTimer: timers.clearTimer,
  });

  await switcher.start();
  switcher.onTurnEnd();
  assert.equal(timers.pending().filter((timer) => timer.ms === 10_000).length, 0);
  switcher.dispose();
});

test("a default from another provider is left untouched", async () => {
  const saved = [];
  const timers = createTimers();
  const switcher = createSwitcher({
    config: resolveConfig({}),
    fetch: async (url) => {
      if (String(url).endsWith("/verifyApiKey")) {
        return response(200, {}, { "x-fireworks-account-id": "accounts/test" });
      }
      return response(200, { active: false });
    },
    getCredential: async () => "fw_test",
    getDefaultSelection: () => ({
      provider: "self-hosted",
      model: "muse-glimmer-1-5-abliterated",
    }),
    saveDefaultSelection: async (selection) => saved.push(selection),
    listAgents: () => [],
    now: () => Date.parse("2027-01-02T08:00:00Z"),
    setTimer: timers.setTimer,
    clearTimer: timers.clearTimer,
  });

  await switcher.start();
  assert.deepEqual(saved, []);
  switcher.dispose();
});

test("status evaluation covers inactive, expired, unavailable, and invalid responses", () => {
  const config = resolveConfig({});
  const now = Date.parse("2027-01-02T08:00:00Z");
  assert.equal(
    evaluateStatus(STATUS_ACTIVE, now, config).targetModel,
    DEFAULT_CONFIG.ultrafastModel,
  );
  assert.equal(
    evaluateStatus({ active: false }, now, config).targetModel,
    DEFAULT_CONFIG.baseModel,
  );
  assert.equal(
    evaluateStatus({ ...STATUS_ACTIVE, featureAvailable: false }, now, config).targetModel,
    DEFAULT_CONFIG.baseModel,
  );
  assert.equal(
    evaluateStatus({ ...STATUS_ACTIVE, readTime: "2027-01-02T09:00:00Z" }, now, config).targetModel,
    DEFAULT_CONFIG.baseModel,
  );
  assert.equal(
    evaluateStatus({ active: true, windowEndTime: "not-a-date" }, now, config).targetModel,
    DEFAULT_CONFIG.baseModel,
  );
  assert.equal(evaluateStatus(null, now, config).targetModel, DEFAULT_CONFIG.baseModel);
});

test("only base and ultrafast selections from the configured provider are managed", () => {
  const config = resolveConfig({});
  assert.equal(
    isManagedSelection({ provider: "fireworks-nexus", model: config.baseModel }, config),
    true,
  );
  assert.equal(
    isManagedSelection({ provider: "fireworks-nexus", model: config.ultrafastModel }, config),
    true,
  );
  assert.equal(isManagedSelection({ provider: "fireworks-nexus", model: "auto" }, config), false);
  assert.equal(isManagedSelection({ provider: "fireworks-nexus", model: "flex" }, config), false);
  assert.equal(isManagedSelection({ provider: "other", model: config.baseModel }, config), false);
  assert.equal(isManagedSelection(undefined, config), false);
  assert.deepEqual(
    nextSelection(
      { provider: "fireworks-nexus", model: config.baseModel, reasoningEffort: "high" },
      config.ultrafastModel,
    ),
    { provider: "fireworks-nexus", model: config.ultrafastModel, reasoningEffort: "high" },
  );
  assert.equal(
    nextSelection({ provider: "fireworks-nexus", model: config.baseModel }, config.baseModel),
    undefined,
  );
});

test("config defaults and validation", () => {
  assert.deepEqual(resolveConfig({}), { ...DEFAULT_CONFIG });
  assert.throws(() => resolveConfig({ pollIntervalMs: 0 }), /pollIntervalMs/);
  assert.throws(() => resolveConfig({ baseModel: DEFAULT_CONFIG.ultrafastModel }), /must differ/);
  assert.throws(() => resolveConfig({ apiBaseUrl: "ftp://example.com" }), /https/);
  assert.throws(() => resolveConfig({ apiBaseUrl: "http://example.com" }), /https/);
  assert.equal(
    resolveConfig({ apiBaseUrl: "http://127.0.0.1:18765" }).apiBaseUrl,
    "http://127.0.0.1:18765",
  );
  assert.equal(
    resolveConfig({ apiBaseUrl: "http://localhost:18765" }).apiBaseUrl,
    "http://localhost:18765",
  );
  assert.throws(() => resolveConfig({ pollInterval: 30000 }), /unknown config field/);
  assert.throws(() => resolveConfig("oops"), /plain object/);
  assert.throws(() => resolveConfig([]), /plain object/);
  assert.throws(() => resolveConfig(42), /plain object/);
  assert.throws(() => resolveConfig({ credentialRef: "not a ref" }), /credentialRef/);
  assert.equal(normalizeAccountId("accounts/test"), "test");
  assert.equal(normalizeAccountId("test"), "test");
  assert.equal(normalizeAccountId(""), undefined);
});
