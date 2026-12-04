# Model configuration

Wayfolk uses **`local` through Switchyard** by default. This is a model alias:
Switchyard selects its current backend. Companion messages go to one agent
with conversation history and tools; there is no separate chat intent model.
The authenticated player can ask the companion to act, teach a fact, or recall
one in ordinary chat. Game tools validate their arguments and return the
actual result to the same conversation before the agent replies. Facts taught
in a whisper stay with that player. Stock replies use the inventories of
chests in loaded server chunks. The read leaves inventories untouched.
Background planning such as homestead and road choices does not route chat.
Slow reasoning is acceptable during testing; preserve its debug traces rather
than changing models or reasoning settings solely to shorten the wait.

Nim types represent the chat replies, game-action arguments, decision and chat
checkpoints, and remembered facts. Jsony handles their wire and saved formats.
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

For the standard profile:

```sh
export WAYFOLK_LLM_BASE_URL=https://switchyard.mle.monofuel.dev/v1
export WAYFOLK_LLM_MODEL=local
```

`WAYFOLK_LLM_MODEL` selects the same model for conversation and all structured
decisions. For example, set it to `local-max` to use that Switchyard alias for
both.

For a custom endpoint, set the base URL and a model ID it supports. If the
model is unset on a direct endpoint, it defaults to Lightning; that ID may
not be available on your server. Conversations use the Responses API;
structured decisions use Chat Completions. Both request streamed responses
from the configured endpoint.

## Budgets and reasoning

Switchyard aliases, including `local`, retain the existing 32,768-token
output allowance and 120-second inactivity limit. Each received output,
reasoning or tool-argument token refreshes that limit. A response can continue
for longer than the limit while it produces tokens. Direct routes default to
30 seconds of inactivity.

`WAYFOLK_LLM_MAX_OUTPUT_TOKENS` and `WAYFOLK_LLM_TIMEOUT_SECONDS` explicitly
override those allowances. Casual replies and typed choices retain their
existing reasoning settings. `WAYFOLK_DECIDE_REASONING` and
`WAYFOLK_INTENT_REASONING` control decision reasoning; factual tool exchanges
leave reasoning unspecified by default. The router may apply its own policy.

## Applying configuration and inspecting replies

Settings are read when native workers start. A supported compatible native
reload recreates those workers; process environment changes require the usual
server startup workflow. Follow [the development workflow](dev-mcp.md) and
preserve current human use, voice sessions and accepted work.

Chat traces live in `<gameDir>/wayfolk/chat-dumps/` unless
`WAYFOLK_CHAT_DUMP_DIR` overrides it. They include requests, responses and
returned router identifiers when available. These are private captures: keep
them out of Git. A requested route alias alone does not prove which physical
model served a particular reply.
