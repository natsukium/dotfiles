# Fireworks Nexus Lucky drop switch

A Host-only DeepSeek Harness plugin that watches the Fireworks Nexus Lucky drop status and switches the `fireworks-nexus` model between DeepSeek V4.1 Flash 1214 base and ultrafast.

## Behavior

- While the Lucky drop is active, select `accounts/fireworks/routers/deepseek-v4p1-flash-1214-ultrafast`.
- When the drop is inactive, expired, `featureAvailable` is false, the status request fails, or the credential is missing, fall back to `accounts/fireworks/models/deepseek-v4p1-flash-1214`.
- Existing live sessions switch at the next model step through `agent.model.select()`.
- Resumed sessions are corrected through `agent/created`.
- The plugin manages only selections whose provider is `fireworks-nexus` and whose model is base or ultrafast. It leaves other models and providers untouched.
- `reasoningEffort` is preserved from the current selection.
- The default model for new sessions is updated through `agentDefaultModel.saveSelection()` only when the current default is already base or ultrafast. If the default is `self-hosted`, `auto`, or another model, the plugin leaves it alone. To make base or ultrafast the default, select one of them once; DSH saves the selection as the default.

## Configuration

There is no settings UI. Override the `fireworks-nexus-lucky-drop` row in `cordis.patch.yml`. Values are validated when the plugin starts. Time values are in milliseconds.

| field                 | default                                                         | meaning                                                      |
| --------------------- | --------------------------------------------------------------- | ------------------------------------------------------------ |
| `provider`            | `fireworks-nexus`                                               | Provider whose selections are managed                        |
| `baseModel`           | `accounts/fireworks/models/deepseek-v4p1-flash-1214`            | Normal and fallback model                                    |
| `ultrafastModel`      | `accounts/fireworks/routers/deepseek-v4p1-flash-1214-ultrafast` | Model used during a Lucky drop                               |
| `credentialRef`       | `FIREWORKS_NEXUS_API_KEY`                                       | Credential reference for the Fireworks API key               |
| `apiBaseUrl`          | `https://api.fireworks.ai`                                      | Fireworks API base URL                                       |
| `pollIntervalMs`      | `60000`                                                         | Status polling interval                                      |
| `requestTimeoutMs`    | `5000`                                                          | Status API request timeout                                   |
| `turnEndCheckDelayMs` | `10000`                                                         | Delay after `turn/end` for an extra check; `0` disables it   |
| `accountId`           | unset                                                           | When set, normally skips `/verifyApiKey`; re-read on 401/404 |

Example:

```yaml
- id: fireworks-nexus-lucky-drop
  name: "@local/dsh-fireworks-nexus-lucky-drop"
  config:
    pollIntervalMs: 30000
    turnEndCheckDelayMs: 5000
```

Default model persistence rewrites `agent-default-model` in the profile patch through `agentDefaultModel.saveSelection()`. A save failure is logged as a warning.

## Checking behavior

- Plugin Manager's active state only means the plugin is running. Check the model selector or DSH logs to see whether the Lucky drop is active.
- When the model changes, DSH records a `model changed` notice in the session.
- Plugin logs start with `fireworks-nexus-lucky-drop:` and report state transitions and failures.
- API failures fall back to base, so managed sessions do not keep billing at the ultrafast rate.

## Network and credentials

- The plugin calls `https://api.fireworks.ai/verifyApiKey` and `/v1/accounts/{accountId}/nexusUltrafastStatus` every 60 seconds, 10 seconds after `turn/end`, and at the Lucky drop end time.
- It sends the credential `FIREWORKS_NEXUS_API_KEY` as a Bearer token. The key is never logged.
- Changing `apiBaseUrl` sends the key to that host. The default is https; http is allowed only for loopback hosts (`localhost`, `127.0.0.1`, `::1`).
- Polling continues even when there is no managed selection.

## Disabling and overriding

- Manually selecting base or ultrafast is overwritten with the plugin's target on the next check.
- Selecting another model or provider opts that selection out.
- Disabling or removing the plugin stops automatic switching. The last selected model remains, so switch back to base before removing the plugin while ultrafast is active.

## Notes

- The plugin does not start a Lucky drop. It observes the status after a DSH request starts the drop.
- Switching takes effect at the next model step. A step already in progress keeps its model.
- The switch to ultrafast can be delayed by the polling interval.
- Default model persistence requires `configEditor` in the profile.

## Development

The source is TypeScript in `src/`. The package entry is the compiled `dist/index.js`.

```sh
pnpm install
pnpm build
pnpm test
```

`pnpm build` runs `tsc -p tsconfig.json` with TypeScript 7. The tests import the compiled files, so build before testing. The plugin targets DSH 0.3.0-rc.4 and Node.js 24 (it uses `AbortSignal.any` and `AbortSignal.timeout`).
