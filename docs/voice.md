# Browser voice and bot ownership

Players can talk to their bot, or to a bot whose owner allows them, from a
browser. Speech goes through the same private request path as `/tell`, so
voice requests get the same durable jobs, receipts, ownership checks and
grounded replies as typed ones.

```
browser mic ──WSS──> ingress ──> libwayfolk_voice (Mummy, 127.0.0.1)
                                   ├─ STT worker ──> speech service /chat/completions
                                   └─ turn queue ──> server tick ──> authority check ──> private chat to the paired bot
bot private reply ──> server tick ──> libwayfolk_voice ──> transcript + TTS audio
```

The speech service only transcribes and speaks. Deciding what to do, world
reads, memory and replies stay in Wayfolk's existing request loop and models.
Browser replies are shown before synthesis finishes. Developer timing records
separate recognition, handoff, first private reply and first generated audio;
reply matching is approximate because private replies carry no originating turn
ID. These records do not establish browser playback or successful delivery.

## Ownership

- Authenticated players automatically receive their own persistent bot when
  joining an online-mode server. Existing owners keep the same bot through
  reconnects, renames and restarts. New names use the first four letters of the
  player's name plus "farer", with a number if that name is already in use.
  Treeform receives Treefarer when that name is free. Ordinary in-game chat and
  `/tell <bot>` work without browser setup or operator commands.
- An operator assigns a bot: `/wayfolk owner <bot> <online player>`; clear it
  with `/wayfolk owner <bot> clear`. One bot per player. Records live in
  `<gameDir>/wayfolk/ownership.json`, keyed by the bot's stable identity, so
  renames, respawns and restarts keep the owner. On server start the default
  Wayfarer and every owned bot are spawned once through the normal spawn path,
  keeping each bot's UUID, chosen name, equipment and memory.
- For an owned bot, the owner's and delegates' requests are accepted. Others
  can still chat and ask read-only questions (status, activity, recalled
  shared facts, listing routines) and get a plain explanation for anything else.
- The owner grants or removes a delegate in ordinary chat or voice ("let
  treeform give you tasks", "stop taking orders from treeform"). Authority
  comes from the authenticated sender UUID of that message, never from a name
  in the text, recalled memory or recognized speech. Delegates cannot grant,
  revoke or rename the bot, and private facts stay readable only by the player
  who taught them in a private conversation.
- Owner requests start before delegate requests. Authority is rechecked when
  the model's decision arrives and again whenever a request is selected to
  start, so a delegate request waiting on the model or in the queue does not
  run after revocation. The request already running finishes; at the next
  dispatch a removed delegate's queued or suspended requests are parked: kept
  with their outputs and receipts, and the requester is told on the original
  public or private route. Parked work is never resumed automatically, does not
  count toward the eight active requests and no longer reserves supplies; crafted
  output the bot was carrying is recorded and handled as ordinary inventory.
  Parked work that started or delivered anything stays recorded with its
  partial outputs, deliveries and building receipts; it is never removed to make
  room. Never-started parked records make room after finished ones. A delegate
  cannot override movement the owner asked for.
- Unowned bots keep the original open behavior for text chat: every player's
  requests are accepted, ranked like owner requests. Voice pairing is not
  offered for unowned bots.

### Saving changes

Servers can set `WAYFOLK_OWNER_ONLINE_ONLY` to a comma-separated list of stable
bot identities, such as `Treefarer`. Those bots leave when their owner account
is absent and return through normal onboarding when the owner rejoins. Other
bots keep their existing behavior. Ownership, inventory, saved work and browser
pairings remain intact. This server setting requires the updated Java JAR.

Ownership changes never write files on the server thread. A change is queued,
its whole-store document goes to the existing Wayfolk IO thread (the same one
that saves bot memory), and the result comes back on a later tick. Until then:

- removals (revoke, a new owner restricting other players) apply at once;
- additions (grant, clearing an owner) apply only after the write succeeds;
- the bot's reply, or the operator's command result, is sent only after the
  write is confirmed. A failed write is reported plainly and the saved state
  is kept; changes queued behind it are discarded and reported too.

Native reload and world shutdown wait for queued ownership writes to finish.

## Voice

Enable it by setting `WAYFOLK_VOICE_PORT` on the server process.

| Variable | Default |
|---|---|
| `WAYFOLK_VOICE_PORT` | unset: voice disabled (ingress handoff uses `25597`) |
| `WAYFOLK_VOICE_ADDRESS` | `127.0.0.1` |
| `WAYFOLK_VOICE_ORIGINS` | unset: only loopback pages served by the listener |
| `WAYFOLK_VOICE_BASE_URL` | `http://10.11.2.16:8001/v1` |
| `WAYFOLK_VOICE_MODEL` | `lfm3-audio-2b` |
| `WAYFOLK_VOICE_TTS_VOICE` | `female` |

The listener binds loopback. Browsers need HTTPS for the microphone, so publish
it through the HTTPS/WSS application ingress at the same origin for `/`,
`/app.js`, `/healthz`, `/ws`, `/api/sessions` and `/api/session`. Set
`WAYFOLK_VOICE_ORIGINS` to the exact public origin, for example
`https://voice.example.net` (comma-separated if several). Creating a session
(`POST /api/sessions`), ending one (`DELETE /api/session`) and opening `/ws`
require an exact allowed `Origin`; missing, `null` and other origins get 403.
`/healthz` and reading a session with its bearer token need no origin. The
browser never talks to the speech service and no API key reaches it.

### Pairing

1. Open the page. It shows a single-use code and a command such as
   `/wayfolk pair ABCD-EFGH` (expires after five minutes).
2. Run the command in Minecraft. It pairs with the bot you own. To pair with a
   bot whose owner allows you, add its name: `/wayfolk pair ABCD-EFGH Wayfarer`.
   The server checks your authenticated UUID against that bot's owner and
   delegates; the browser cannot choose or claim a bot or player.
3. The page shows "saving" until the pairing is written to disk, then
   "paired"; the game confirms "Voice paired with …". If saving fails, both
   say so and the code is spent; get a new code.
4. Reconnects and server restarts keep the pairing for 30 days.
   **Unpair** in the page or `/wayfolk unpair` ends it.

Every recognized turn checks the player's authority again before it reaches
the bot; voice needs an owner or delegate, so a revoked delegate's or an
unowned bot's browser is told and its session ends. Clearing a bot's owner
ends its voice sessions at once. A turn from an offline player, or for a bot
that is not in the world, is refused with a notice in the browser.

### Audio

The page detects turns from microphone energy with echo cancellation, a
pre-roll and a raised barge-in threshold while the bot is speaking. A turn is
committed after a pause and sent as 16 kHz mono PCM16; the server wraps it in
WAV for recognition. Replies are split into sentences; each sentence is
synthesized as a complete WAV and played in order as it arrives. This is
sentence-level streaming of finished clips, not streamed audio generation and
not native full duplex. Speaking or typing interrupts the bot's speech and
drops unsent audio; it never cancels or replays physical work, and never
discards what the player already said: every committed turn is recognized and
delivered once, in the order it was spoken. Muting mid-turn discards only the
turn not yet committed. Typed messages are limited to 500 bytes of UTF-8; a
longer one is refused with an error and the current speech state, so later
audio still plays. Mute stops the microphone; Unpair ends the session.
Stopping the server drops queued speech and recognition first and waits only
for speech-service calls already in flight.

Sessions are stored in `<gameDir>/wayfolk/voice/sessions.json` (token hashes
only), written by the voice library's own writer thread with fsync and an
atomic rename. The voice library is separate from `libwayfolk.so`, so native
and Lua hot reloads keep the listener and sessions; turns wait while native
code is being replaced. Changing the voice library or the Java bridge needs a
new jar and a cold restart.

## Checks

- `nix develop -c nim r native/tests/test_ownership.nim`
- `nix develop -c nim r native/tests/test_voice.nim`
- `nix develop -c ./gradlew testVoiceLifecycle` loads both libraries in a JVM.
- `nix develop -c nim r native/tests/test_voice_live.nim` makes one real
  TTS → STT → TTS round trip against the speech service (not part of `check`).

## Rollback

Unset `WAYFOLK_VOICE_PORT` and restart to disable voice. Rolling back a jar
or native/Lua generation keeps `ownership.json` and `voice/sessions.json`;
see [private-ingress-contract.md](private-ingress-contract.md#rollback).
Pairings end through Unpair or `/wayfolk unpair`, and owners are cleared with
`/wayfolk owner <bot> clear`.
