import
  std/[os, strutils]

const
  SwitchyardBaseUrl* = "https://switchyard.mle.monofuel.dev/v1"
  DefaultRoutedModel* = "local"
  RoutedOutputTokens* = 32768
  RoutedTimeoutSeconds* = 120
  # Verified Qwen 4 / Racha V9 tool-calling & agentic defaults (temp 0.2-0.6/0.7, top_p 0.95).
  DefaultTemperature* = 0.35'f32
  DefaultTopP* = 0.95'f32

proc llmBaseUrl*(): string =
  ## Resolve the configured chat endpoint, preserving explicit overrides.
  getEnv("WAYFOLK_LLM_BASE_URL", SwitchyardBaseUrl).strip(leading=false, chars={'/'})

proc llmModel*(): string =
  ## Use the local model alias unless an explicit model is configured.
  getEnv("WAYFOLK_LLM_MODEL", DefaultRoutedModel)

proc llmTemperature*(): float32 =
  ## Resolve sampling temperature, preserving explicit env overrides.
  let raw = getEnv("WAYFOLK_LLM_TEMPERATURE", "").strip()
  if raw == "": return DefaultTemperature
  parseFloat(raw).float32

proc llmTopP*(): float32 =
  ## Resolve nucleus sampling top_p, preserving explicit env overrides.
  let raw = getEnv("WAYFOLK_LLM_TOP_P", "").strip()
  if raw == "": return DefaultTopP
  parseFloat(raw).float32

proc defaultReasoningForModel*(model, configured: string): string =
  ## Respect explicit reasoning overrides; force "none" on nothink aliases and never disable think aliases.
  if configured != "": return configured
  if model in ["local", "local-nothink"]: return "none"
  ""

proc routedModel*(model: string): bool =
  ## Apply the shared budget to Switchyard's route aliases.
  model in ["local", "local-max", "local-think", "local-nothink", "cloud"]

proc outputTokens*(model:string,directDefault:int):int =
  ## Retain the routed output allowance unless explicitly overridden.
  result=parseInt(getEnv("WAYFOLK_LLM_MAX_OUTPUT_TOKENS",$(if model.routedModel:RoutedOutputTokens else:directDefault)))
  if result<=0:raise newException(ValueError,"WAYFOLK_LLM_MAX_OUTPUT_TOKENS must be positive")
