## Choose distinct prospecting approaches from the actual retained heading.

import
  std/[math, options, sets],
  ../terrain_skills,
  ../navigation/passage_search

type
  ProspectHeading* = array[2, int]

  AccessPosition* = object
    x*, y*, z*: int

  AccessDestination* = object
    x*, z*: float
    y*: int

  AccessCandidate* = object
    heading*: seq[int]
    destination*: AccessDestination
    support*: AccessPosition
    cells*: seq[AccessPosition]
    key*: string

const
  CardinalHeadings = [[1, 0], [0, 1], [-1, 0], [0, -1]]

proc prospectCandidates*(actor: Feet, retained: Option[ProspectHeading],
    attempted: HashSet[string]): seq[AccessCandidate] =
  ## A retained failed face must not generate another world survey.
  let
    baseX = floor(actor.x).int
    baseY = floor(actor.y + 0.05).int
    baseZ = floor(actor.z).int
    preferred = retained.get(default(ProspectHeading))
  var ordered: seq[ProspectHeading]
  if preferred in CardinalHeadings: ordered.add preferred
  for heading in CardinalHeadings:
    if heading != preferred: ordered.add heading
  for heading in ordered:
    let
      x = baseX + heading[0]
      z = baseZ + heading[1]
      key = passageKey((x, baseY - 1, z))
    if key in attempted: continue
    var candidate = AccessCandidate(heading: @heading, key: key,
      destination: AccessDestination(x: x.float + 0.5, y: baseY - 1, z: z.float + 0.5),
      support: AccessPosition(x: x, y: baseY - 2, z: z))
    for y in countdown(baseY + 1, baseY - 1):
      candidate.cells.add AccessPosition(x: x, y: y, z: z)
    result.add candidate
