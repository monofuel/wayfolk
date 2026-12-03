# Minecraft knowledgebase

[`knowledge/`](../knowledge/) is Wayfolk's checked-in reference for generic
Minecraft Java Edition 1.20.1 mechanics and practical play. Start with
[Playing Minecraft](../knowledge/playing-minecraft.md). Developer documentation
stays in `docs/`. Player facts, world observations, memories, and job history
are not part of the knowledgebase.

## How the bot uses it

`lookup_minecraft_fact` searches short Markdown sections by topic and returns
the best matches with their source paths and headings. Local companion chat
and remote controller chat can use the read tool. Local, remote, and Autopilot
action planning on the structured decision route can make one optional lookup
before choosing an existing action. The rest of the handbook is not sent.

A note can explain which pickaxe harvests diamond ore. It cannot tell the bot
which pickaxe it has, replace the live recipe or world reads, or grant a skill.
An empty lookup is not evidence that something is absent from the world.

Builds embed the flat `.md` files in the native libraries and the remote
controller executable. This needs no server-side folder, wiki dump, network
lookup, or file access during play. Rebuild the relevant binaries to include
edits to the reference.

## Adding knowledge

- Update the relevant section first. Add a short Markdown file directly under
  `knowledge/` only when the topic is easier to find and use on its own. Keep
  one copy of each explanation. Use descriptive `##` or `###` headings;
  each section body is limited to 2 KiB so lookups stay small.
- Separate game mechanics from practical advice. Use a concrete example that
  shows what to do differently or what to check before calling the task done.
- Verify uncertain mechanics against Java Edition 1.20.1. Link a source when
  it helps someone verify the claim. The gitignored `minecraft-wiki/` dump is
  a research source, not something to copy wholesale or ship with the mod.
