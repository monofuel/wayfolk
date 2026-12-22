# Model configuration

Wayfolk uses **`local` through Switchyard** by default. This is a model alias:
Switchyard selects its current backend. Companion messages go to one agent
with conversation history and tools; there is no separate chat intent model.
The authenticated player can ask the companion to act, teach a fact, or recall
one in ordinary chat. Game tools validate their arguments and return the
actual result to the same conversation before the agent replies. Facts taught
in a whisper stay with that player. Stock replies use the inventories of
chests in loaded server chunks. The read leaves inventories untouched.
Homestead upkeep and road materials are selected from game observations
without model calls.
Slow reasoning is acceptable during testing; preserve its debug traces rather
than changing models or reasoning settings solely to shorten the wait.

Nim types represent chat replies, game-action arguments, conversation
checkpoints and remembered facts. Jsony handles their wire and saved formats.
Open-ended Lua values and tool schemas are passed through as JSON at their
boundaries.

Models and endpoints are configured on the Minecraft/server process. The
repository defaults use the author's infrastructure; another installation
needs access to those services or explicit configuration for its own backend.
Wayfolk does not load models or change shared serving profiles.

## Defaults and overrides

| Setting | Default |
| --- | --- |
| `WAYFOLK_LLM_BASE_URL` | `https://switchyard.mle.monofuel.dev/v1` |
| `WAYFOLK_LLM_MODEL` | `local` on Switchyard |
| `WAYFOLK_LLM_API_KEY` | Placeholder; set your service's key if required |
| `WAYFOLK_TOKEN_BROKER_SCOPE` | Unset (disabled); set `openrouter` for Softmax in-process lease rotation |

For Softmax-hosted OpenRouter instances that rotate short-lived or 169-hour
keys automatically via the Softmax token broker (zero disk secrets, zero server
restarts), see [Softmax token broker automation](softmax-token-broker.md).

For the standard profile:

```sh
export WAYFOLK_LLM_BASE_URL=https://switchyard.mle.monofuel.dev/v1
export WAYFOLK_LLM_MODEL=local
```

`WAYFOLK_LLM_MODEL` selects the model for conversation and tool use. For
example, set it to `local-max` to use that Switchyard alias.

The model defaults to `local` for every endpoint. For an isolated fixture or
custom endpoint that exposes a different model ID, set `WAYFOLK_LLM_MODEL`
explicitly. Companion chat, Autopilot goals and the reference remote
controller all use the Responses API.

## Budgets and reasoning

Switchyard aliases, including `local`, retain the existing 32,768-token
output allowance and 120-second inactivity limit. Each received output,
reasoning or tool-argument token refreshes that limit. A response can continue
for longer than the limit while it produces tokens. Direct routes default to
30 seconds of inactivity.

`WAYFOLK_LLM_MAX_OUTPUT_TOKENS` and `WAYFOLK_LLM_TIMEOUT_SECONDS` explicitly
override those allowances. `WAYFOLK_LLM_REASONING` sets the reasoning effort
for the tool-calling agent. The router may apply its own policy.

## Applying configuration and inspecting replies

Settings are read when native workers start. A supported compatible native
reload recreates those workers; process environment changes require the usual
server startup workflow. Follow [the development workflow](dev-mcp.md) and
preserve current human use, voice sessions and accepted work.

Install this release's native and Lua code together when upgrading from the old
decision worker. The complete package can reopen the existing world and its
saved work.

Chat traces live in `<gameDir>/wayfolk/chat-dumps/` unless
`WAYFOLK_CHAT_DUMP_DIR` overrides it. They include requests, responses and
returned router identifiers when available. These are private captures: keep
them out of Git. A requested route alias alone does not prove which physical
model served a particular reply.
