import test from "node:test";
import assert from "node:assert/strict";
import { apply, Config } from "../dist/index.js";
import { DEFAULT_CONFIG } from "../dist/lib.js";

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

function createFakeContext({ defaultSelection, agents = [], credential = "fw_test" }) {
  const effects = [];
  const listeners = new Map();
  const saved = [];
  let currentDefault = defaultSelection;
  const ctx = {
    effect(fn, label) {
      const cleanup = fn();
      effects.push({ cleanup, label });
    },
    on(event, listener) {
      const list = listeners.get(event) ?? [];
      list.push(listener);
      listeners.set(event, list);
      return () => {};
    },
    logger: {
      info() {},
      warn() {},
    },
    credentials: {
      resolve: async () => (credential === undefined ? undefined : { value: credential }),
    },
    agentDefaultModel: {
      currentSelection: () => currentDefault,
      saveSelection: async (selection) => {
        saved.push(selection);
        currentDefault = selection;
      },
    },
    agents: {
      list: () => agents,
    },
  };
  return {
    ctx,
    saved,
    listeners,
    dispose() {
      for (const { cleanup } of effects.reverse()) cleanup?.();
    },
  };
}

function fetchStatus(status) {
  return async (url) => {
    if (String(url).endsWith("/verifyApiKey")) {
      return response(200, {}, { "x-fireworks-account-id": "accounts/test" });
    }
    return response(200, status);
  };
}

test("apply wires the DSH services and switches managed selections", async () => {
  const originalFetch = globalThis.fetch;
  const selected = [];
  const agent = {
    model: {
      current: () => ({ provider: "fireworks-nexus", model: DEFAULT_CONFIG.baseModel }),
      select: (selection) => selected.push(selection),
    },
  };
  const fake = createFakeContext({
    defaultSelection: {
      provider: "fireworks-nexus",
      model: DEFAULT_CONFIG.baseModel,
      reasoningEffort: "high",
    },
    agents: [agent],
  });
  globalThis.fetch = fetchStatus({
    active: true,
    featureAvailable: true,
    readTime: "2027-01-02T08:00:00Z",
    windowEndTime: "2027-01-02T09:00:00Z",
  });
  try {
    await apply(fake.ctx, {});
    assert.deepEqual(fake.saved, [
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
      },
    ]);
    assert.ok(fake.listeners.has("agent/created"));
    assert.ok(fake.listeners.has("session/event"));

    const resumed = {
      model: {
        current: () => ({ provider: "fireworks-nexus", model: DEFAULT_CONFIG.baseModel }),
        select: (selection) => selected.push(selection),
      },
    };
    fake.listeners.get("agent/created")[0]({ agent: resumed });
    assert.deepEqual(selected.at(-1), {
      provider: "fireworks-nexus",
      model: DEFAULT_CONFIG.ultrafastModel,
    });
  } finally {
    fake.dispose();
    globalThis.fetch = originalFetch;
  }
});

test("apply falls back to base when the status is inactive or unavailable", async () => {
  const originalFetch = globalThis.fetch;
  for (const status of [{ active: false }, { active: true, featureAvailable: false }]) {
    const fake = createFakeContext({
      defaultSelection: {
        provider: "fireworks-nexus",
        model: DEFAULT_CONFIG.ultrafastModel,
      },
    });
    globalThis.fetch = fetchStatus(status);
    try {
      await apply(fake.ctx, {});
      assert.deepEqual(fake.saved, [
        {
          provider: "fireworks-nexus",
          model: DEFAULT_CONFIG.baseModel,
        },
      ]);
    } finally {
      fake.dispose();
    }
  }
  globalThis.fetch = originalFetch;
});

test("apply falls back to base when the credential is missing", async () => {
  const originalFetch = globalThis.fetch;
  const fake = createFakeContext({
    defaultSelection: {
      provider: "fireworks-nexus",
      model: DEFAULT_CONFIG.ultrafastModel,
    },
    credential: undefined,
  });
  globalThis.fetch = async () => {
    throw new Error("fetch must not run without a credential");
  };
  try {
    await apply(fake.ctx, {});
    assert.deepEqual(fake.saved, [
      {
        provider: "fireworks-nexus",
        model: DEFAULT_CONFIG.baseModel,
      },
    ]);
  } finally {
    fake.dispose();
    globalThis.fetch = originalFetch;
  }
});

test("Config validates and supplies defaults", () => {
  const valid = Config["~standard"].validate({});
  assert.equal(valid.issues, undefined);
  assert.equal(valid.value.provider, DEFAULT_CONFIG.provider);
  assert.equal(valid.value.baseModel, DEFAULT_CONFIG.baseModel);
  const invalid = Config["~standard"].validate({ pollIntervalMs: 0 });
  assert.match(invalid.issues[0].message, /pollIntervalMs/);
  const unknown = Config["~standard"].validate({ pollInterval: 30_000 });
  assert.match(unknown.issues[0].message, /unknown config field/);
  const primitive = Config["~standard"].validate("oops");
  assert.match(primitive.issues[0].message, /plain object/);
});
