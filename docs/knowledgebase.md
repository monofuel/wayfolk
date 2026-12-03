# Minecraft knowledgebase

[`knowledge/`](../knowledge/) is Wayfolk's checked-in reference for generic
Minecraft Java Edition 1.20.1 mechanics and practical play. Start with
[Playing Minecraft](../knowledge/playing-minecraft.md). Developer documentation
stays in `docs/`. Player facts, world observations, memories, and job history
are not part of the knowledgebase.

## How the bot would use it

The pages are checked in, but Wayfolk does not load them at runtime yet. The
intended use is a read-only lookup during planning or when a task gets stuck:
read the relevant section instead of sending the whole collection with every
request. A page can tell the bot which pickaxe can harvest diamond ore; the
bot still has to check its inventory and verify what it actually picked up.

## Adding knowledge

- Update the relevant section first. Add a short Markdown file directly under
  `knowledge/` only when the topic is easier to find and use on its own. Keep
  one copy of each explanation.
- Separate game mechanics from practical advice. Use a concrete example that
  shows what to do differently or what to check before calling the task done.
- Verify uncertain mechanics against Java Edition 1.20.1. Link a source when
  it helps someone verify the claim. The gitignored `minecraft-wiki/` dump is
  a research source, not something to copy wholesale or ship with the mod.
