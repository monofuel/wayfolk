## Use verified locations and vanilla entity flags during pasture work.

import
  std/[options, tables],
  ../pasture_skills

type
  PasturePose* = object
    x*, y*, z*: float64

  PastureFollowStep* = enum
    animalArrived, waitForAnimal, walkWithAnimal

const
  SearchOffsets = [(-8, 0), (0, -8), (8, 0), (0, 8), (-16, 0), (0, -16), (16, 0), (0, 16)]

proc horizontalDistanceSq(a, b: PasturePose): float64 =
  let (dx, dz) = (a.x - b.x, a.z - b.z)
  dx * dx + dz * dz

proc pastureProbe*(site: PasturePose, index: int): Option[PasturePose] =
  ## Resume the exact retained surface search without renewing its attempts.
  if index notin 1..SearchOffsets.len: return
  let (dx, dz) = SearchOffsets[index - 1]
  some(PasturePose(x: site.x + dx.float64 + 0.5, y: site.y, z: site.z + dz.float64 + 0.5))

proc pastureSurveyAligned*(observed, current: PasturePose, grounded: bool): bool =
  ## Only a grounded observation at the recorded stop can be reused.
  grounded and observed.horizontalDistanceSq(current) <= 0.25 and abs(observed.y - current.y) <= 0.2

proc pastureFollowStep*(site, actor, animal, destination: PasturePose, stage: string): PastureFollowStep =
  ## Ground progress is separate from the animal crossing the intended barrier.
  if stage == "airlock" and pastureInside(site.x, site.y, site.z, animal.x, animal.y, animal.z, true) and
      animal.z > site.z - 6.4 and animal.z < site.z - 3.1:
    return animalArrived
  if stage == "pen" and pastureInside(site.x, site.y, site.z, animal.x, animal.y, animal.z, false) and
      animal.z > site.z - 0.5:
    return animalArrived
  if actor.horizontalDistanceSq(animal) > 64.0: return waitForAnimal
  if actor.horizontalDistanceSq(destination) <= 0.09:
    if stage == "": animalArrived else: waitForAnimal
  else: walkWithAnimal

proc pastureAnimalProtected*(named, leashed, passenger, baby, inLove: bool): bool =
  ## Do not lead named, restrained, ridden, young, or currently breeding animals.
  named or leashed or passenger or baby or inLove

proc pastureFeed*(kind: string): string =
  if kind == "chicken": "wheat_seeds" else: "wheat"

proc pastureFeedReady*(observed: Table[string, int]): bool =
  ## Require freshly observed feed of both kinds before completion.
  observed.getOrDefault("wheat") >= 8 and observed.getOrDefault("wheat_seeds") >= 8
