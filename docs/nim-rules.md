# Wayfolk development reference

Required by [AGENTS.md](../AGENTS.md). Paths below are relative to the repository root.

## Nim rules

### Module layout and imports

- In each Nim module, put imports first, followed by types, constants, globals,
  and procedures. Put `main` at the bottom where applicable. Define procedures
  before their callers to avoid forward declarations.
- Use one multiline `import` block with the standard library first,
  third-party packages next, and local modules last. Group simple package names
  on one comma-separated line. Use brackets for shared path prefixes and give
  each path group its own line. Wrap long lists for readability.
- Use unquoted import paths. Avoid `from ... import ...`. Preserve the
  qualified-only `from ... import nil` imports in `native/wayfolk.nim` where
  Genny resolves unqualified JNI export names.

```nim
import
  std/[strformat, strutils],
  crunchy, curly, mummy,
  debby/[pools, postgres],
  ./[models, logs, llm]
```

### Declarations and strings

- Group `const`, `let`, and `var` declarations by kind. Prefer `const` for
  compile-time values and `let` for runtime values that stay fixed. Use
  PascalCase for constants and camelCase for `let` and `var` names. Put named
  constants for meaningful literal values near the top of the module.
- Enclose object fields that match Nim keywords in backticks, such as
  `` `object` `` in a response type.
- Prefer `&` from `std/strformat` for interpolation. Compute function results
  in named variables before interpolating them.

```nim
import
  std/[strformat, strutils]

type
  DeleteModelResponse = ref object
    id: string
    `object`: string
    deleted: bool

const
  MaxRetries = 5
  DefaultScores = [100, 200, 300]

let
  playerName = "monofuel"
  scoreString = DefaultScores.join(", ")

echo &"Hello, {playerName}! Your scores are {scoreString}."
```

### Procedures and documentation

- Start every proc body with a concise `##` Nimdoc comment. Describe the
  operation and its contract, including relevant preconditions, side effects,
  return values, and errors. Use complete sentences with punctuation.
- Use `#` comments inside procedures for non-obvious reasoning or constraints.
  Use clear names and code for routine assignments and control flow.
- Keep the README focused on introducing the project to a human. Keep API
  contracts in Nimdoc and generate the API reference from those comments. Apply
  these conventions to documentation-only work too.

```nim
proc sumOfMultiples(limit: int): int =
  ## Calculate the sum of all multiples of 3 or 5 below the limit.
  var total = 0
  for i in 1 ..< limit:
    if i mod 3 == 0 or i mod 5 == 0:
      total += i
  return total
```

### Errors and control flow

- Let exceptions propagate with their stack traces. Add `try`/`except` only
  where the code can handle the error or must translate it at a boundary.
  Never hide a failure with `except: discard`.
- Validate preconditions explicitly and keep early exits near the beginning of
  the procedure. Keep the normal execution path easy to follow. Make operations
  that can be retried or run periodically idempotent where possible.
- For an operation whose only outcome is success or failure, return no value
  on success and raise an exception on failure. Use booleans for actual predicates.
- Investigate `SIGSEGV`, `SIGBUS`, `SIGABRT`, and similar crashes promptly.
  Check for memory corruption, nil dereferences in unsafe code, or FFI bugs and
  fix the root cause. Ordinary `IOError`, `OSError`, `ValueError`, and `KeyError`
  exceptions should retain their normal diagnostics.

```nim
import
  std/os

proc saveText(parentDir, filename, content: string) =
  ## Write content under an existing directory and propagate write errors.
  if not dirExists(parentDir):
    raise newException(IOError, "Parent directory does not exist: " & parentDir)
  writeFile(parentDir / filename, content)
```

### Compiler configuration and dependencies

- Nim 2 enables threads by default. Put required project switches and build
  profiles in Wayfolk's `config.nims` so ordinary build and test commands pick
  them up automatically. Keep source paths, defines such as `ssl` and `release`,
  and other required flags in configuration. Comment non-obvious switches.
- Nim loads `nim.cfg` and `config.nims` automatically. Use `nim.cfg` for plain
  workspace switches and `config.nims` for Wayfolk's project settings and
  NimScript logic. Define each switch in one place. In `nim.cfg`, use `$config`
  for paths relative to that file, such as `--path:"$config/src"` for a project
  with a `src` directory. `$home` and `$projectdir` are also available.
- Use Nimby 0.2.3 or newer with the checked-in `nimby.lock`. Initialize a fresh
  workspace with `nimby create` in the checkout's parent directory. Keep
  generated dependency paths in the workspace `nim.cfg` and project-owned
  paths and defines in `config.nims`.
- Keep dependencies minimal. When adding a package, prefer suitable libraries
  from monofuel, treeform, and guzba.
- Use the workspace's dependency layout. `nimby sync nimby.lock` uses sibling
  checkouts. Wayfolk uses `nimby sync -g nimby.lock` for global packages. Both
  commands require an existing Nimby workspace.
- Leave `.nimcache` paths and cleanup to the build system.

### Tests and benchmarks

- Use `nim check` for a focused compile check. Exercise changed runtime behavior
  with the relevant Wayfolk tests and use the project's documented benchmark
  commands. Resolve test dependencies the same way as production dependencies.
- Keep unit tests focused and deterministic. Use fakes in unit tests and exercise
  real components in integration tests. Use assertions for expected results and
  keep successful test output quiet. Avoid `echo` in tests.
- Give tests time to finish based on their known runtimes. Keep the same session
  running when a tool yields. Rerun after a relevant change or a diagnosed
  execution failure.
- During live iteration, checks that can safely follow manual testing may be
  explicitly deferred. Finish the required checks and distinguish build, runtime
  activation, manual verification, and automated results. Never disable or skip
  failures to obtain a pass. Report pending, timed-out, and unperformed checks
  accurately.
- For a golden-output test, write actual output to a temporary file under
  `tests/tmp/` and compare it with the checked-in baseline under `tests/gold/`.
  Fail on a mismatch. Review intended output changes before using the test's
  update flag, such as `-u` in a test that implements that option.

### Model APIs and HTTP clients

- Use `openai_leap` for generation, transcription, text-to-speech, and realtime
  or streaming audio, including local OpenAI-compatible backends. Inspect the
  library and its examples before adding an integration. Add missing capability
  to `openai_leap`. Explain any concrete library limitation before proposing
  another client. Preserve Wayfolk's configured model routing.
- Use `curly` for general HTTP clients in application code, tests, benchmarks,
  and support tools. Follow the pinned version and existing usage. Keep required
  compiler switches in the project's Nim configuration. Avoid `AsyncHttpClient`,
  `newAsyncHttpClient`, `asyncdispatch`, and HTTP tests driven by `await` or
  `waitFor`.
- Use Curly's blocking `get`, `post`, or `makeRequest` for sequential requests.
  Use `RequestBatch` and `makeRequests` for concurrent requests. Use
  `startRequest` and `waitForResponse` when an integration test needs to inspect
  server state during a request. Curly provides the concurrency for these calls.
- Reuse shared Curly and `openai_leap` clients where their configuration and
  lifetime are shared. Close a Curly instance when its owner shuts down. Consume
  every started response and use request tags when matching replies to requests
  that may complete out of order.

```nim
import
  curly

proc main() =
  ## Check the local service using Curly.
  let curl = newCurly()
  defer: curl.close()
  let response = curl.get("http://127.0.0.1:8000/healthz", timeout = 10)
  doAssert response.code == 200

when isMainModule:
  main()
```

### HTTP server startup

- For HTTP servers, including Mummy apps and development servers, print a
  complete URL at startup with the scheme, a usable hostname or address, and
  the effective port. Derive it from effective configuration, including command
  line and environment overrides. Keep credentials and tokens out of output.
- For wildcard binds such as `0.0.0.0` or `::`, print a usable loopback URL and
  identify the bind address separately. Enclose IPv6 literals in brackets.
- Flush the startup output before entering a blocking `serve` call. Label a
  pre-bind announcement `Starting` and announce readiness after a successful
  bind. When configured for port `0`, report the assigned port after binding.

### Silky and Windy rendering

- For Silky or Windy interfaces, match bitmap font raster sizes to their
  rendered pixel sizes. On resize, reflow the layout and keep text at the
  appropriate raster scale.
- Inspect isolated renders for text quality at default and resized window
  sizes. Verify visual quality alongside interaction behavior.
