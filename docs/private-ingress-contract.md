# Private voice ingress contract

What a human-owned HTTPS/WSS ingress must provide so two browsers can reach
the Wayfolk voice listener, and the cold deployment steps for the jar that
contains it. The qualified jar and loopback listener are already installed;
the cold installation below must not be repeated just to try the local page.
The remote origin remains
**unassigned**, with no confirmed ingress route or remote test URL.

## Listener

| Setting | Value |
|---|---|
| Bind | `127.0.0.1:25597` (`WAYFOLK_VOICE_PORT=25597`, `WAYFOLK_VOICE_ADDRESS=127.0.0.1`) |
| Allowed origin | `WAYFOLK_VOICE_ORIGINS=<exact chosen origin>`, still unassigned |
| Speech backend | `http://10.11.2.16:8001/v1`, LFM3-Audio-2B, trusted LAN only |

Voice is off unless `WAYFOLK_VOICE_PORT` is set. The browser never reaches the
speech backend and receives no API key.

## Routes the ingress forwards

Serve every route at one HTTPS origin and forward it unchanged to the listener,
including the `Origin` and `Authorization` headers and WebSocket upgrades.

| Method and path | Purpose | Origin check |
|---|---|---|
| `GET /` | page | no |
| `GET /app.js` | page script | no |
| `GET /healthz` | returns `ok` | no |
| `GET /ws` | WebSocket for audio, transcript and replies | exact allowed `Origin` |
| `POST /api/sessions` | new session and single-use pairing code | exact allowed `Origin` |
| `GET /api/session` | session state, `Authorization: Bearer <token>` | no |
| `DELETE /api/session` | unpair, `Authorization: Bearer <token>` | exact allowed `Origin` |

A missing, `null` or different `Origin` gets 403. Until
`WAYFOLK_VOICE_ORIGINS` names the ingress origin, remote browsers are refused
and only loopback pages work. Request bodies are limited to 4096 bytes and the
listener accepts at most 128 sockets. Responses are `no-store`; the ingress
should not cache them.

Authority does not come from the ingress. A browser session is bound to a
player only by that player's authenticated `/wayfolk pair <code>` command in
Minecraft, and every turn rechecks the player's owner or delegate authority.

## Cold deployment

The new jar changes Java and JNI, so it needs one clean stop, a new jar and
one start. Never replace the jar while the server runs.

1. Read the running build and health with `./control status` in
   `wayfolk-server/`. An authorized private test update can restart with
   players online.
2. Stop the server once, cleanly: `systemctl --user stop wayfolk-server`.
   Confirm it has exited: `systemctl --user is-active wayfolk-server` reports
   `inactive` and no server Java process remains.
3. With the server stopped, run `./backup`. It archives world, players, bot
   memory, jobs, `wayfolk/ownership.json` and `wayfolk/voice/` and leaves the
   server stopped. (Run against a running server, `./backup` stops and then
   restarts it, which would add a second interruption.)
4. Keep the current jar outside `server/mods/` for rollback, then install the
   qualified jar as `server/mods/wayfolk-0.1.0-dev.jar`.
5. Publish the same source's native library and complete four-file Lua bundle
   through the existing reload manifest of the `wayfolk` checkout named in
   `start`. Keep the previous generation for rollback.
6. For the local preview, set `WAYFOLK_VOICE_PORT=25597` and
   `WAYFOLK_VOICE_ADDRESS=127.0.0.1`. To enable the remote HTTPS/WSS route,
   also set `WAYFOLK_VOICE_ORIGINS=<exact assigned origin>` in the server
   environment. Apply later environment changes with a clean stop and start.
   They use the same jar.
7. Start the server once and check the log for the native generation, the
   default Wayfarer (UUID `a44001ee-6471-32c4-b628-70325d0bc0b6`) spawned once
   and, with voice on, `voice: listening on http://127.0.0.1:25597/`.
8. Assign owners with the server's own commands. `/wayfolk owner` accepts only
   an online player and records that player's authenticated UUID; it reports
   success only after the ownership file is written.
   - Monofuel (UUID `42608fe9-04b1-4a05-a918-dcf0f792ae1a`), online:
     `/wayfolk owner Wayfarer monofuel`.
   - Treeform (UUID `b295befa-6919-4161-a29f-f3baf7b7cb77`): spawn a distinct
     bot with `/wayfolk spawn <BotName>`, run `/wayfolk list` to check the bot
     exists under that name, then, while Treeform is online,
     `/wayfolk owner <BotName> treeform`. Check the bot name carefully: the
     command does not reject a name that is not a spawned bot, and one bot per
     player then refuses the correct name. Undo a mistyped name with
     `/wayfolk owner <mistyped name> clear` before assigning again.
   No operator grant to players, no ownership for offline players and no
   edits to state files.
9. Each player opens the page and runs the shown `/wayfolk pair <code>`
   command in Minecraft themselves; nobody can pair on another player's
   behalf. Voice turns currently also require that player to be online in
   Minecraft; a turn from an offline player is refused with a notice in the
   browser. Real requests from both players are the acceptance check.

## Rollback

Rollback replaces code only: the jar, the native library, the Lua bundle and
the voice environment variables. Stop the server once, put back the previous
jar and native/Lua generation, unset `WAYFOLK_VOICE_PORT` and
`WAYFOLK_VOICE_ORIGINS` if the previous jar had no voice, and start again.

Keep the current world, players, jobs, bot memory, `wayfolk/ownership.json`
and `wayfolk/voice/sessions.json` in place. Never restore an older world
backup or delete ownership or session files to undo a code change; that
discards play, jobs and owner decisions made since the backup. The step 3
archive is for disaster recovery, not for code rollback. An owner who wants
to end pairings uses Unpair or `/wayfolk unpair`; an operator clears a bot's
owner with `/wayfolk owner <bot> clear`.
