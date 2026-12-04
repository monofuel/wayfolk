## Arguments supported by read-only game tools.

import
  std/options,
  jsony

type
  OptionalCategory* = distinct Option[string]
  OptionalLayout* = distinct Option[bool]

  StorageReadArguments* = object
    item*: Option[string]
    category*: OptionalCategory

  RecipeReadArguments* = object
    item*: Option[string]
    include_layout*: OptionalLayout

  NoReadArguments* = object

proc parseHook*(input: string, offset: var int, category: var OptionalCategory) =
  ## A category field can be omitted, or it must contain a string.
  var value: string
  input.parseHook(offset, value)
  category = OptionalCategory(some(value))

proc parseHook*(input: string, offset: var int, layout: var OptionalLayout) =
  ## A layout field can be omitted, or it must contain a boolean.
  var value: bool
  input.parseHook(offset, value)
  layout = OptionalLayout(some(value))

proc renameHook*(args: var StorageReadArguments, key: var string) =
  ## Refuse arguments the storage observation cannot apply.
  if key notin ["item", "category"]:
    raise newException(ValueError, "unsupported read tool argument: " & key)

proc renameHook*(args: var RecipeReadArguments, key: var string) =
  ## Refuse arguments the recipe observation cannot apply.
  if key notin ["item", "include_layout"]:
    raise newException(ValueError, "unsupported read tool argument: " & key)

proc renameHook*(args: var NoReadArguments, key: var string) =
  ## This read takes its entire context from the current game state.
  raise newException(ValueError, "unsupported read tool argument: " & key)
