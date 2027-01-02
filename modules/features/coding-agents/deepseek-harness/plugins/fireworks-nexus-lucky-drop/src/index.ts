import { createSwitcher, resolveConfig } from "./lib.js";
import type { AgentLike, ModelSelection, PluginLogger, ResolvedConfig } from "./lib.js";

interface CredentialHit {
  value?: string;
}

interface PluginContext {
  credentials: {
    resolve(ref: string): Promise<CredentialHit | undefined>;
  };
  agentDefaultModel: {
    currentSelection(): ModelSelection | undefined;
    saveSelection(selection: ModelSelection): Promise<void>;
  };
  agents: {
    list(): AgentLike[];
  };
  logger: PluginLogger;
  effect(fn: () => () => void, label?: string): void;
  on(event: "agent/created", listener: (payload: { agent: AgentLike }) => void): () => void;
  on(
    event: "session/event",
    listener: (session: unknown, event: { type?: string } | undefined) => void,
  ): () => void;
}

export const name = "fireworks-nexus-lucky-drop";
export const inject = ["agents", "agentDefaultModel", "credentials"];

export const Config = {
  "~standard": {
    version: 1,
    vendor: "fireworks-nexus-lucky-drop",
    validate(value: unknown): { value: ResolvedConfig } | { issues: { message: string }[] } {
      try {
        return { value: resolveConfig(value ?? {}) };
      } catch (error) {
        return { issues: [{ message: error instanceof Error ? error.message : String(error) }] };
      }
    },
  },
};

export async function apply(ctx: PluginContext, config: unknown): Promise<void> {
  const resolved = resolveConfig(config);
  const switcher = createSwitcher({
    config: resolved,
    fetch: globalThis.fetch,
    getCredential: async () => {
      const hit = await ctx.credentials.resolve(resolved.credentialRef);
      return hit?.value;
    },
    getDefaultSelection: () => ctx.agentDefaultModel.currentSelection(),
    saveDefaultSelection: (selection) => ctx.agentDefaultModel.saveSelection(selection),
    listAgents: () => ctx.agents.list(),
    log: {
      info: (message) => ctx.logger.info(message),
      warn: (message, error) => ctx.logger.warn(message, error),
    },
  });
  ctx.effect(() => () => switcher.dispose(), "fireworks-nexus-lucky-drop: lifecycle");
  ctx.on("agent/created", ({ agent }) => {
    switcher.onAgentCreated(agent);
  });
  ctx.on("session/event", (_session, event) => {
    if (event?.type === "turn/end") switcher.onTurnEnd();
  });
  await switcher.start();
}
