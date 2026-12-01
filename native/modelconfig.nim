import
  std/[os, strutils, uri]

const
  SwitchyardBaseUrl* = "https://switchyard.mle.monofuel.dev/v1"
  AzemBaseUrl* = "http://10.11.2.22:1234/v1"
  LightningModel* = "nvidia/nemotron-3.5-lightning-30b-a3b@q8_0"
  RoutedOutputTokens* = 32768
  RoutedTimeoutSeconds* = 120

proc llmBaseUrl*(): string =
  getEnv("WAYFOLK_LLM_BASE_URL", SwitchyardBaseUrl).strip(leading=false, chars={'/'})

proc defaultLlmModel*(baseUrl: string): string =
  if parseUri(baseUrl).hostname.toLowerAscii == "switchyard.mle.monofuel.dev": "local"
  else: LightningModel

proc routedModel*(model: string): bool =
  model in ["local", "cloud", "auto-kev", "auto-lightning"]

proc outputTokens*(model:string,directDefault:int):int =
  result=parseInt(getEnv("WAYFOLK_LLM_MAX_OUTPUT_TOKENS",$(if model.routedModel:RoutedOutputTokens else:directDefault)))
  if result<=0:raise newException(ValueError,"WAYFOLK_LLM_MAX_OUTPUT_TOKENS must be positive")
