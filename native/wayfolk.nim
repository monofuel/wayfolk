import genny

proc helloWorld(): string =
  "Hello world from Nim!"

exportProcs:
  helloWorld

writeFiles("build/genny", "wayfolk")

include ../build/genny/internal
