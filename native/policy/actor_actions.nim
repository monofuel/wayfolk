## Convert Lua inputs into the ordinary actor actions consumed by Minecraft.

import
  std/[math, tables],
  ../[bridge, lua53],
  ../bot/types,
  ./actors

const EyeHeight = 1.62

proc luaMove(L: PState): cint {.cdecl.} =
  ## Set the actor's bounded forward and strafe inputs.
  cur.action.forward = clamp(L.toNumber(1), -1, 1).float32
  cur.action.strafe = clamp(L.toNumber(2), -1, 1).float32

proc luaLook(L: PState): cint {.cdecl.} =
  ## Set yaw and pitch within the same range as ordinary player look.
  cur.action.yaw = (L.toNumber(1, cur.action.yaw) mod 360).float32
  cur.action.pitch = clamp(L.toNumber(2, cur.action.pitch), -90, 90).float32

proc luaLookAt(L: PState): cint {.cdecl.} =
  ## Aim from the current eye position toward the supplied point.
  let eyeHeight = if L.kind(4) <= TNIL: EyeHeight else: L.coordinateNumber(4)
  if eyeHeight < 0.5 or eyeHeight > 2:
    raise newException(ValueError, "eye height is outside player bounds")
  let
    dx = L.coordinateNumber(1) - folkF64(FolkPosX)
    dy = L.coordinateNumber(2) - (folkF64(FolkPosY) + eyeHeight)
    dz = L.coordinateNumber(3) - folkF64(FolkPosZ)
  cur.action.yaw = radToDeg(arctan2(-dx, dz)).float32
  cur.action.pitch = (-radToDeg(arctan2(dy, sqrt(dx * dx + dz * dz)))).float32

proc onArg(L: PState): bool =
  ## Treat an omitted action flag as enabled.
  L.kind(1) <= TNIL or L.toBool(1)

proc luaJump(L: PState): cint {.cdecl.} =
  ## Request a normal jump for this control frame.
  cur.action.jump = true

proc luaSprint(L: PState): cint {.cdecl.} =
  ## Hold or release sprint on this control frame.
  cur.action.sprint = L.onArg()

proc luaSneak(L: PState): cint {.cdecl.} =
  ## Hold or release sneak on this control frame.
  cur.action.sneak = L.onArg()

proc luaMine(L: PState): cint {.cdecl.} =
  ## Hold or release the attack input.
  cur.action.mine = L.onArg()

proc luaUse(L: PState): cint {.cdecl.} =
  ## Request one ordinary use action.
  cur.action.use = true

proc luaSelectSlot(L: PState): cint {.cdecl.} =
  ## Select a valid hotbar slot for this control frame.
  cur.action.selectSlot = int8(clamp(L.toInt(1), 0, 8))

proc luaDeposit(L: PState): cint {.cdecl.} =
  ## Request a deposit. Return false if a supplied item name is unknown.
  var item = 0'i32
  if L.kind(1) == TSTRING:
    item = itemIds.getOrDefault(L.toString(1), -1)
    if item < 0:
      L.pushbool(false)
      return 1
  cur.action.deposit = true
  cur.action.depositItem = item
  L.pushbool(true)
  1

proc luaWithdraw(L: PState): cint {.cdecl.} =
  ## Request a withdrawal. Return false if a supplied item name is unknown.
  var item = 0'i32
  if L.kind(1) == TSTRING:
    item = itemIds.getOrDefault(L.toString(1), -1)
    if item < 0:
      L.pushbool(false)
      return 1
  cur.action.withdraw = true
  cur.action.withdrawItem = item
  L.pushbool(true)
  1

proc luaCraft(L: PState): cint {.cdecl.} =
  ## Request one batch of a known recipe and leave its outcome for the next snapshot.
  let item = itemIds.getOrDefault(L.toString(1), -1)
  if item <= 0:
    L.pushbool(false)
    return 1
  cur.action.craft = true
  cur.action.craftItem = item
  L.pushbool(true)
  1

proc luaSwapSlots(L: PState): cint {.cdecl.} =
  ## Request an inventory-slot swap with the specified hotbar slot.
  cur.action.swapFrom = int8(clamp(L.toInt(1), 0, 35))
  cur.action.swapTo = int8(clamp(L.toInt(2), 0, 8))

proc registerActorActions*(L: PState) =
  ## Register one set of movement and inventory input callbacks.
  L.register("move", luaMove)
  L.register("look", luaLook)
  L.register("lookAt", luaLookAt)
  L.register("jump", luaJump)
  L.register("sprint", luaSprint)
  L.register("sneak", luaSneak)
  L.register("mine", luaMine)
  L.register("use", luaUse)
  L.register("selectSlot", luaSelectSlot)
  L.register("deposit", luaDeposit)
  L.register("withdraw", luaWithdraw)
  L.register("craft", luaCraft)
  L.register("swapSlots", luaSwapSlots)

proc writeAction*(actions: Buffer, i: int, a: Action) =
  ## Emit one complete actor control frame in the existing host buffer layout.
  let s = actionSlot(i)
  actions.write(s + ActionForward, a.forward)
  actions.write(s + ActionStrafe, a.strafe)
  actions.write(s + ActionYaw, a.yaw)
  actions.write(s + ActionPitch, a.pitch)
  actions.write(s + ActionJump, uint8(a.jump))
  actions.write(s + ActionSprint, uint8(a.sprint))
  actions.write(s + ActionSneak, uint8(a.sneak))
  actions.write(s + ActionMine, uint8(a.mine))
  actions.write(s + ActionUse, uint8(a.use))
  actions.write(s + ActionDeposit, uint8(a.deposit))
  actions.write(s + ActionSelectSlot, a.selectSlot)
  actions.write(s + ActionDepositItem, a.depositItem)
  actions.write(s + ActionWithdraw, uint8(a.withdraw))
  actions.write(s + ActionWithdrawItem, a.withdrawItem)
  actions.write(s + ActionCraft, uint8(a.craft))
  actions.write(s + ActionCraftItem, a.craftItem)
  actions.write(s + ActionSwapFrom, a.swapFrom)
  actions.write(s + ActionSwapTo, a.swapTo)

proc applyActorInput*(action: var Action, input: ActorInput) =
  ## Copy Nim bot task controls into the actor's output frame.
  action.forward = input.forward
  action.strafe = input.strafe
  action.yaw = input.yaw
  action.pitch = input.pitch
  action.jump = input.jump
  action.sprint = input.sprint
  action.sneak = input.sneak
  action.mine = input.mine
  action.use = input.use
  action.deposit = input.deposit
  action.withdraw = input.withdraw
  action.craft = input.craft
  action.selectSlot = input.selectSlot
  action.swapFrom = input.swapFrom
  action.swapTo = input.swapTo
  action.depositItem = input.depositItem
  action.withdrawItem = input.withdrawItem
  action.craftItem = input.craftItem
