# Source delivery

The canonical checkout is `wayfolk/`, branch `master`, with the configured
`gitea` remote. Finished changes belong there, with the relevant build and
headless tests verified before publication. Preserve unrelated local edits
with a coherent checkpoint. Use short-lived branches when needed and integrate
finished work before reporting delivery; deploying from a worktree alone is
not source delivery.

Source integration does not deploy a running server. Native/Java/Lua activation
still follows the existing server workflow and then-current gameplay, human,
voice, ownership and durable-job safeguards. Never overwrite a loaded jar or
use a repository update to replay accepted world orders.

## December 2026 consolidation

The accumulated primary checkout was committed first. Later development had
started from a separate R18 snapshot repository. Its qualified R101 content was
merged using that initial snapshot as the logical base, preserving primary-only
changes and the original Git history. The original Lua submodule is retained;
its 102 files matched the snapshot's dependency bytes.

The combined source includes the finished diamond/Nether and ranged-recovery
branches and the cold movement/owner-stop regression. R72 recovery coverage and
R60 startup-custody behavior were already incorporated into later qualified
versions; older branches do not replace those newer implementations. The
worktree inventory is recorded in `source-consolidation.tsv`.

R102 obsidian extraction remains unfinished and is not included in active
master: its isolated native/physical checks passed, but the full required run
was stopped by the human. The R35 dirty draft is also retained separately.
Neither is silently promoted by this consolidation. Earlier snapshots are
superseded by the cumulative qualified source; their unique historical
source-only diagnostics are retained under `archive/legacy-diagnostics`,
clearly separated from current runnable acceptance tests. Original worktrees,
worlds and failure evidence are not deleted.

The captured R4 regression fixture retains receipt geometry and quantities
with player identifiers and original request text anonymized. Its private
original remains local. Build outputs, live worlds and credentials are not
published.
