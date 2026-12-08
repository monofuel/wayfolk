## Active host Minecraft version reported in live world observations.

import
  std/strutils

const
  DefaultMinecraftVersion* = "1.20.1"

var
  activeMinecraftVersion = DefaultMinecraftVersion

proc minecraftVersion*(): string =
  ## Return the host Minecraft version advertised to the native runtime.
  activeMinecraftVersion

proc setMinecraftVersion*(version: string) =
  ## Record the host Minecraft version when non-empty, or restore the default.
  let cleaned = version.strip()
  activeMinecraftVersion = if cleaned.len > 0: cleaned else: DefaultMinecraftVersion
