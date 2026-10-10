# wayfolk

Minecraft mod that spawns AI-controlled fake players into the world.

## Scope

- The AI controls fake players only. It never controls the human player's
  character.
- Standalone: no dependencies on other mods. Only the mod loader.
- Do not use Mineflayer or any external protocol-level bot client.
- First target is Minecraft 1.20.1 on Forge. Fabric and newer versions come
  after it works there.
- Test in a dedicated modpack on a peaceful world, not in other modpacks.

## Working rules

- Avoid making changes without being directed by the user.
- Do not assume design decisions. If something is not written here or in
  `README.md`, ask.
- Keep this file and `README.md` current as decisions are made.
