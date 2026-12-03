# Minecraft Wiki dump for Codex

Use the local dump as an offline reference for Minecraft Java Edition 1.20.1
questions. It is a snapshot of the wiki, not a copy of the game or an account
of what happened in our world. For general learning resources, see
[learning Minecraft](learning-minecraft.md). For Wayfolk's curated play
reference, see [Playing Minecraft](../knowledge/playing-minecraft.md).

## Get the dump if it is missing

From the Wayfolk repo root, use the text-only file from the [2026-07-03
Internet Archive snapshot](https://archive.org/details/wiki-minecraft.wiki-20260703).
Do not download the separate images archive. The `minecraft-wiki/` directory is
Git-ignored; keep the dump and any extracted reference files there.

```sh
(
  set -e
  dump=./minecraft-wiki/minecraft.wiki-20260703-history.xml.zst
  sha1=123c756ab87a4cad10a45d528d04250ce5d15cb8
  git check-ignore -q -- "$dump"
  if [ ! -f "$dump" ]; then
    mkdir -p ./minecraft-wiki
    url=https://archive.org/download/wiki-minecraft.wiki-20260703/minecraft.wiki-20260703-history.xml.zst
    curl --fail --location --continue-at - --output "$dump.part" "$url"
    printf '%s  %s\n' "$sha1" "$dump.part" | sha1sum --check
    mv -n -- "$dump.part" "$dump"
  fi
  printf '%s  %s\n' "$sha1" "$dump" | sha1sum --check
)
```

If the transfer is interrupted, rerun the block to resume the `.part` file.
Do not use it as an archive until the checksum passes. The complete file is
358 MiB compressed and expands to 46.4 GiB. Stream it with the `zstd` command
below; do not unpack the full XML to disk. The
`--long=31` option is needed for this archive's decoder window.

## Look up a game mechanic

1. Start with a specific question and a short list of page titles. For example,
   for “What does a compass point to in Java 1.20.1?”, start with `Compass` and
   `Tutorial:Navigation`. If the titles are uncertain, this probe finds spellings
   without printing article text:

   ```sh
   zstd -dc --long=31 -- ./minecraft-wiki/minecraft.wiki-20260703-history.xml.zst |
     rg -o '<title>(Compass|Tutorial:Navigation)</title>' | sort -u
   ```

   This scans the compressed snapshot once. A title hit alone does not identify
   a page record; the XML also has titles in other records.
2. For article text, pipe the same `zstd` command into a streaming XML parser
   such as Nim's `std/parsexml`. Match `mediawiki/page/title` exactly and read
   the direct `revision` children of the selected pages. Keep only the revision
   you need (choose the latest by timestamp for a first pass), with its ID,
   date, and `text`. The dump is revision history: do not take the first text
   match, load the whole XML, or feed all revisions into the model. If fetching
   several pages, handle them in one pass and keep only those extracts locally.
3. Read the relevant sections, including any Java/Bedrock distinctions or
   version history. A snapshot or revision date does not prove that the mechanic
   applies to 1.20.1. Cross-check important details with version-matched game
   data or an in-game test. Report uncertainty if the evidence is inconclusive.
   Link the article and record the revision ID (`https://minecraft.wiki/w/Special:PermanentLink/<id>`)
   so someone else can check the same source.

Use the dump for targeted Codex research, not in the running bot's decision
loop. An index can wait until repeated lookups make it worthwhile. The wiki can
explain mechanics; observations and playtests establish what is possible and
what actually worked in a particular world.
