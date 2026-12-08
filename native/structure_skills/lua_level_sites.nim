## Bind bounded terrain scans and Minecraft path observations for shared level sites.

import
  std/options,
  ../[lua53, lua_fields, terrain_skills],
  ./[level_sites, lua_plan]

proc siteCell(L: PState, index: cint): TerrainCell =
  (L.intField(index, "x").get(), L.intField(index, "y").get(), L.intField(index, "z").get())

proc siteSurveyShape(L: PState, index: cint): Option[LevelSiteShape] =
  ## Keep the caller's full footprint and its original anchor distance.
  if L.kind(index) != TTABLE: return
  var shape = LevelSiteShape(footprint: L.footprint(index), range: L.numberField(index, "range"))
  if L.getfield(index, "origin") == TTABLE:
    shape.origin = some(Feet(x: L.numberField(-1, "x"), z: L.numberField(-1, "z")))
  L.pop()
  some(shape)

proc levelSiteKind(name: string): LevelSiteKind =
  case name
  of "building": buildingSite
  of "pasture": pastureSite
  of "portal": portalSite
  else: raise newException(ValueError, "unknown level site kind")

proc levelSiteBlocks(L: PState, pages: cint): seq[LevelSiteBlock] =
  ## Decode returned pages without filling unavailable columns.
  var page = 1
  while L.geti(pages, page) == TTABLE:
    let index = L.gettop()
    var row = 1
    while L.geti(index, row) == TTABLE:
      let (x, y, z) = L.siteCell(-1)
      result.add LevelSiteBlock(x: x, y: y, z: z, name: L.textField(-1, "block"))
      L.pop()
      inc row
    L.pop(2)
    inc page
  L.pop()

proc luaLevelSiteRegions(L: PState): cint {.cdecl.} =
  ## Keep the previous Lua bundle usable during staged activation.
  L.pushRecord(levelSiteRegions(L.siteCell(1), L.siteSurveyShape(2)))
  1

proc luaLevelSiteWindows(L: PState): cint {.cdecl.} =
  L.pushRecord(levelSiteCandidates(L.toString(1).levelSiteKind(), L.siteCell(2),
    L.siteSurveyShape(3), L.levelSiteBlocks(4)))
  L.pushinteger(LevelSitePathChecks)
  2

proc siteProgress(L: PState): LevelSiteProgress =
  discard L.getfield(1, "progress")
  result = LevelSiteProgress(page: L.intField(-1, "page").get(),
    window: L.intField(-1, "window").get(), paths: L.intField(-1, "paths").get(),
    reached: L.intField(-1, "reached").get(), pendingPath: L.boolField(-1, "pendingPath"))
  L.pop()

proc saveProgress(L: PState, progress: LevelSiteProgress) =
  L.pushRecord(progress)
  L.setfield(1, "progress")

proc surveyCenter(L: PState): TerrainCell =
  discard L.getfield(1, "center")
  result = L.siteCell(-1)
  L.pop()

proc luaBeginLevelSiteSurvey(L: PState): cint {.cdecl.} =
  let regions = levelSiteRegions(L.siteCell(2), L.siteSurveyShape(3))
  let limit = L.toInt(4, LevelSiteResultLimit)
  L.createtable(0, 9)
  for (field, argument) in [("kind", 1.cint), ("center", 2.cint), ("shape", 3.cint)]:
    L.pushvalue(argument)
    L.setfield(-2, field.cstring)
  L.pushinteger(limit)
  L.setfield(-2, "limit")
  L.pushRecord(regions)
  L.setfield(-2, "regions")
  L.createtable(regions.len.cint, 0)
  L.setfield(-2, "pages")
  L.createtable(0, 0)
  L.setfield(-2, "reached")
  L.pushRecord(LevelSiteProgress())
  L.setfield(-2, "progress")
  1

proc luaNextLevelSitePage(L: PState): cint {.cdecl.} =
  var progress = L.siteProgress()
  discard L.getfield(1, "regions")
  let page = progress.nextLevelSitePage(L.rawLen(-1).int)
  if page.isSome:
    discard L.geti(-1, page.get())
    L.saveProgress(progress)
  else:
    L.pushnil()
  1

proc luaRecordLevelSitePage(L: PState): cint {.cdecl.} =
  ## Append only actual replies. A missing page cannot supply terrain to another window.
  if L.kind(2) == TTABLE:
    discard L.getfield(1, "pages")
    let next = L.rawLen(-1).int + 1
    L.pushvalue(2)
    L.seti(-2, next)
  0

proc luaRankLevelSites(L: PState): cint {.cdecl.} =
  discard L.getfield(1, "shape")
  let shape = L.siteSurveyShape(-1)
  L.pop()
  discard L.getfield(1, "pages")
  let blocks = L.levelSiteBlocks(L.gettop())
  L.pop()
  L.pushRecord(levelSiteCandidates(L.textField(1, "kind").levelSiteKind(), L.surveyCenter(), shape, blocks))
  L.setfield(1, "windows")
  L.pushnil()
  L.setfield(1, "pages")
  0

proc luaNextLevelSiteWindow(L: PState): cint {.cdecl.} =
  var progress = L.siteProgress()
  let limit = L.intField(1, "limit").get()
  discard L.getfield(1, "windows")
  let window = progress.nextLevelSiteWindow(L.rawLen(-1).int, limit)
  if window.isSome:
    discard L.geti(-1, window.get())
    L.saveProgress(progress)
  else:
    L.pushnil()
  1

proc currentWindow(L: PState, index: int): LevelSiteCandidate =
  discard L.getfield(1, "windows")
  discard L.geti(-1, index)
  let (x, y, z) = L.siteCell(-1)
  result = LevelSiteCandidate(x: x, y: y, z: z, d: L.intField(-1, "d").get())
  L.pop(2)

proc luaLevelSitePath(L: PState): cint {.cdecl.} =
  var progress = L.siteProgress()
  let path = progress.levelSitePath(L.currentWindow(progress.window), L.toBool(2))
  L.saveProgress(progress)
  L.pushRecord(path)
  1

proc luaRecordLevelSitePath(L: PState): cint {.cdecl.} =
  var progress = L.siteProgress()
  let reached = L.kind(2) == TTABLE and L.boolField(2, "reached")
  let site = progress.recordLevelSitePath(L.currentWindow(progress.window), reached)
  L.saveProgress(progress)
  if site.isSome:
    discard L.getfield(1, "reached")
    L.pushRecord(site.get())
    L.seti(-2, progress.reached)
  0

proc luaFinishLevelSiteSurvey(L: PState): cint {.cdecl.} =
  discard L.getfield(1, "windows")
  let windows = L.rawLen(-1).int
  L.pop()
  discard L.getfield(1, "reached")
  L.pushstring(levelSiteSurveySummary(L.surveyCenter(), windows, L.siteProgress()))
  2

proc registerLevelSiteSurvey*(L: PState) =
  L.register("nativeLevelSiteRegions", luaLevelSiteRegions)
  L.register("nativeLevelSiteWindows", luaLevelSiteWindows)
  L.register("nativeBeginLevelSiteSurvey", luaBeginLevelSiteSurvey)
  L.register("nativeNextLevelSitePage", luaNextLevelSitePage)
  L.register("nativeRecordLevelSitePage", luaRecordLevelSitePage)
  L.register("nativeRankLevelSites", luaRankLevelSites)
  L.register("nativeNextLevelSiteWindow", luaNextLevelSiteWindow)
  L.register("nativeLevelSitePath", luaLevelSitePath)
  L.register("nativeRecordLevelSitePath", luaRecordLevelSitePath)
  L.register("nativeFinishLevelSiteSurvey", luaFinishLevelSiteSurvey)
