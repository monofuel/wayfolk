import
  std/[os, strutils, uri]

const
  SwitchyardBaseUrl* = "https://switchyard.mle.monofuel.dev/v1"
  AzemBaseUrl* = "http://10.11.2.22:1234/v1"
  LightningModel* = "nvidia/nemotron-3.5-lightning-30b-a3b@q8_0"
  DefaultRoutedModel* = "local-max"
  RoutedOutputTokens* = 32768
  RoutedTimeoutSeconds* = 120

proc llmBaseUrl*(): string =
  ## Resolve the configured chat endpoint, preserving explicit overrides.
  getEnv("WAYFOLK_LLM_BASE_URL", SwitchyardBaseUrl).strip(leading=false, chars={'/'})

proc defaultLlmModel*(baseUrl: string): string =
  ## Use the preferred Switchyard route or the existing direct-model default.
  if parseUri(baseUrl).hostname.toLowerAscii == "switchyard.mle.monofuel.dev": DefaultRoutedModel
  else: LightningModel

proc routedModel*(model: string): bool =
  ## Apply routed budgets to current aliases and explicitly configured legacy routes.
  model in ["local", "local-max", "local-think", "local-nothink", "cloud", "auto-kev", "auto-lightning"]

proc outputTokens*(model:string,directDefault:int):int =
  ## Retain the routed output allowance unless explicitly overridden.
  result=parseInt(getEnv("WAYFOLK_LLM_MAX_OUTPUT_TOKENS",$(if model.routedModel:RoutedOutputTokens else:directDefault)))
  if result<=0:raise newException(ValueError,"WAYFOLK_LLM_MAX_OUTPUT_TOKENS must be positive")
