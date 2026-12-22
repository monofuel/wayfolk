# Softmax Token Broker Automation

Wayfolk supports direct, in-process credential acquisition and rotation against
the Softmax token broker (spec 0083 / 0151) for cloud-hosted LLM and voice
backends such as OpenRouter (`wayfolk-softmax`).

Local servers that talk to Switchyard / vLLM (such as Snowhaven) leave
`WAYFOLK_TOKEN_BROKER_SCOPE` unset; the broker client is a zero-overhead no-op
unless that variable is configured.

## Why in-process rotation exists

Softmax's `openrouter` entitlement issues a `$100` OpenRouter API key valid for
**169 hours (7 days + 1 hour)** and **reuses the same active lease** across
repeated broker requests until expiry.

Earlier wrapper automation ran `token_broker_client.py exec` once at JVM launch
and checked JVM process uptime (`started_at < 475200s`). That broke whenever
the server restarted mid-lease: a restart 159 hours into a lease inherited the
same aging key with only 10 hours remaining, reset `started_at` to `0`, hid the
real expiry from the daily timer, and left the server stuck on `HTTP 401` until
manually restarted.

## How Wayfolk automates leases

`native/token_broker.nim` implements the Softmax token broker HTTP client
directly in Nim (shared by both `libwayfolk.so` LLM workers and
`libwayfolk_voice.so` speech workers):

1. **Opt-in by environment:** Enabled only when `WAYFOLK_TOKEN_BROKER_SCOPE` is
   non-empty (for example `openrouter`).
2. **Enrolled client identity:** Reads the host's enrolled client token from
   `TOKEN_BROKER_TOKEN` or `WAYFOLK_TOKEN_BROKER_TOKEN_FILE` (default
   `~/.config/token-broker/token`).
3. **Session binding:** Loads or creates a 256-bit hex session capability in
   `WAYFOLK_TOKEN_BROKER_SESSION_DIR` (default
   `~/.config/token-broker/sessions/<sha256(label)>`, mode `0600`) and sends
   `session_id = "s2-" & sha256(capability)[0..<60]` plus the
   `X-Token-Broker-Session` header, matching `token_broker_client.py`.
4. **Retryable lease contention (`HTTP 409`):** Retries `HTTP 409` responses
   carrying `Retry-After` with bounded exponential backoff (up to 30 seconds).
5. **Proactive pre-expiry refresh:** Before every LLM or voice request,
   `currentBrokerApiKey()` checks `now + WAYFOLK_TOKEN_BROKER_REFRESH_MARGIN_SECONDS`
   against `expires_at` (and `ttl_seconds`) and fetches a fresh lease before the
   current key expires — **without restarting Minecraft**.
6. **Reactive HTTP 401 self-healing:** If an upstream `/responses`,
   `/chat/completions`, or `/audio/speech` call ever fails with `HTTP 401`
   (early revocation, rollover, or clock drift), `folks.nim`, `voice/speech.nim`,
   and `voice/service.nim` call `refreshBrokerApiKeyOnUnauthorized(failedGen)`,
   rotate the in-memory key once under `brokerLock` (deduplicating concurrent
   workers and enforcing `WAYFOLK_TOKEN_BROKER_MIN_RETRY_SECONDS`), reconnect,
   and retry the failed request transparently.
7. **Zero vended secrets on disk:** Vended API keys stay strictly in RAM and
   are never written to disk, logs, or error strings. When
   `WAYFOLK_TOKEN_BROKER_STATE_FILE` is set (for example
   `/srv/wayfolk/state/lease.json`), Wayfolk atomically writes **only
   non-secret metadata**: `scope`, `expires_at`, `expires_at_unix`,
   `ttl_seconds`, `fetched_at`, `fetched_at_unix`, `trigger`, and `generation`.

## Environment variables

| Variable | Default | Description |
| --- | --- | --- |
| `WAYFOLK_TOKEN_BROKER_SCOPE` | *(unset / disabled)* | Broker scope to request (e.g. `openrouter`). Unset = broker disabled. |
| `WAYFOLK_TOKEN_BROKER_URL` | Softmax Lambda URL | Override broker base URL (`TOKEN_BROKER_URL` also accepted). |
| `WAYFOLK_TOKEN_BROKER_ENV_VAR` | `OPENROUTER_API_KEY` | Key name expected inside the broker response `env` object. |
| `WAYFOLK_TOKEN_BROKER_REASON` | `"wayfolk minecraft server"` | Audit reason included in `/request` payloads. |
| `WAYFOLK_TOKEN_BROKER_TOKEN_FILE` | `~/.config/token-broker/token` | Path to the enrolled `tbk_...` client token (`TOKEN_BROKER_TOKEN` overrides). |
| `WAYFOLK_TOKEN_BROKER_SESSION_DIR` | `~/.config/token-broker/sessions` | Directory storing the host's `0600` session capability file. |
| `WAYFOLK_TOKEN_BROKER_SESSION_LABEL` | `"wayfolk-server"` | Label hashed to select the session capability file. |
| `WAYFOLK_TOKEN_BROKER_REFRESH_MARGIN_SECONDS` | `300` | Seconds before `expires_at` to proactively refresh. |
| `WAYFOLK_TOKEN_BROKER_MIN_RETRY_SECONDS` | `15` | Minimum interval between repeated refresh attempts on transient failure. |
| `WAYFOLK_TOKEN_BROKER_STATE_FILE` | *(unset)* | Optional path for non-secret lease metadata JSON. |

## Verification & testing

- Unit + worker integration test: `native/tests/test_token_broker.nim` spins up
  a local mock token broker and mock `/v1/responses` server and drives the real
  `folks.nim` worker through:
  - disabled-mode pass-through (Snowhaven local path),
  - `HTTP 409` with `Retry-After` recovery,
  - `HTTP 401` reactive rotation (`lease-1 -> lease-2`) and transparent retry,
  - proactive pre-expiry rotation (`lease-2 -> lease-3`), and
  - verification that `WAYFOLK_TOKEN_BROKER_STATE_FILE` contains metadata only
    and zero vended keys.
- Run with `nix develop -c ./gradlew testNativeCore`.

## Softmax server operations

Enrollment is one-time per host (via `token_broker_client.py enroll` /
`entitlement create openrouter` / `save-token`); runtime OpenRouter key
rotation is fully automated afterward. See
`../wayfolk-softmax-instance/README.md` for EC2 paths, systemd units,
`scripts/deploy.nim` commands, and troubleshooting.
