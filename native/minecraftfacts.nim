import
  std/[json, strutils]

const
  OreSource = "https://www.minecraft.net/en-us/article/caves---cliffs--part-ii-out-today-java"
  BearSource = "https://www.minecraft.net/en-us/article/mob-menagerie--polar-bear"
  PortalSource = "https://www.minecraft.net/en-us/article/visit-nether-"
  PortalShapeSource = "https://www.minecraft.net/en-us/article/jazz-up-your-nether-portal"
  PortalIgnitionSource = "https://www.minecraft.net/en-us/article/flint-and-steel"

proc lookupMinecraftFact*(query: string): JsonNode =
  ## Retrieve version-scoped reference notes with their primary sources.
  let plain=query.toLowerAscii
  var facts=newJArray()
  if "portal" in plain and ("nether" in plain or "obsidian" in plain):
    facts.add %*{"topic":"Nether portal construction","kind":"world construction, not an inventory crafting recipe",
      "fact":"Build a vertical regular-obsidian frame around an empty opening 2 blocks wide and 3 blocks high. The outside footprint is 4 blocks wide and 5 high. The four corner blocks are optional: use 10 obsidian without corners or 14 with corners. Place two obsidian along the bottom, three up each side, and two across the top. Use flint and steel on the inside bottom to ignite it. Stand in the purple opening to travel. This is construction information, not evidence of materials, an existing portal, or a bot job.",
      "source":PortalSource,"shape_source":PortalShapeSource,"ignition_source":PortalIgnitionSource}
  if "iron" in plain:
    facts.add %*{"topic":"iron ore","fact":"For this world's Java generation, underground iron is concentrated around Y=16, below Y=72. Iron also occurs above Y=80 in mountains. Large iron veins mixed with tuff occur between Y=-60 and Y=-8.",
      "source":OreSource}
  if "diamond" in plain:
    facts.add %*{"topic":"diamond ore","fact":"Diamonds generate below Y=16 and become more common deeper down. Reduced air exposure makes buried or underwater ore more common than exposed cave-wall ore. The world has bedrock at its Y=-64 bottom.",
      "source":OreSource}
  if "copper" in plain:
    facts.add %*{"topic":"copper ore","fact":"Copper is found from Y=0 to Y=96, concentrated around Y=48. Dripstone caves contain more copper.",
      "source":OreSource}
  if "polar" in plain or "bear" in plain:
    facts.add %*{"topic":"polar bears","fact":"Polar bears arrived in the Frostburn update in mid-2016. In Java they occur in snowy plains, ice spikes and frozen oceans.",
      "source":BearSource}
  result= %*{"ok":true,"minecraft_version":"1.20.1","kind":"sourced reference lookup","known":facts.len>0,"facts":facts}
  if facts.len==0:
    # An empty reference is a successful lookup with no note, not a failed
    # observation: general game knowledge may still answer the question.
    result["sourced_note"]= %"none for this question"
    result["general_knowledge_allowed"]= %true
    result["guidance"]= %("No local sourced note. Answer general Minecraft knowledge directly from what you know, without a disclaimer about its origin; " &
      "note uncertainty briefly only for a requested detail you are actually unsure of, and add no unrequested details. " &
      "Never use this for this world's supplies, crops, buildings, locations, jobs, players, memories or recipes; those need their read tools.")
