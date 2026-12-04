import
  std/[os, strutils]

const
  SwitchyardBaseUrl* = "https://switchyard.mle.monofuel.dev/v1"
  DefaultRoutedModel* = "local"
  RoutedOutputTokens* = 32768
  RoutedTimeoutSeconds* = 120

proc llmBaseUrl*(): string =
  ## Resolve the configured chat endpoint, preserving explicit overrides.
  getEnv("WAYFOLK_LLM_BASE_URL", SwitchyardBaseUrl).strip(leading=false, chars={'/'})

proc llmModel*(): string =
  ## Use the local model alias unless an explicit model is configured.
  getEnv("WAYFOLK_LLM_MODEL", DefaultRoutedModel)

proc routedModel*(model: string): bool =
  ## Apply the shared budget to Switchyard's route aliases.
  model in ["local", "local-max", "local-think", "local-nothink", "cloud"]

proc outputTokens*(model:string,directDefault:int):int =
  ## Retain the routed output allowance unless explicitly overridden.
  result=parseInt(getEnv("WAYFOLK_LLM_MAX_OUTPUT_TOKENS",$(if model.routedModel:RoutedOutputTokens else:directDefault)))
  if result<=0:raise newException(ValueError,"WAYFOLK_LLM_MAX_OUTPUT_TOKENS must be positive")
