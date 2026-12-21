import
  std/[os, strutils]

let
  name = projectName().splitFile.name
  nativeLibraries = ["wayfolk", "wayfolk_autopilot", "wayfolk_voice", "wayfolk_mcp"]
  jni = name in nativeLibraries

if jni or name == "remote_controller" or name.startsWith("test_"):
  switch("hints", "off")
  # Worker-owned buffers can be released after their thread exits.
  switch("define", "useMalloc")
  # The JVM cannot resolve bare dlopen("libcurl.so"/"libsqlite3.so") on NixOS.
  let curlLib = getEnv("WAYFOLK_CURL_LIB")
  if curlLib == "":
    quit "Build Wayfolk inside nix develop so libcurl is available."
  switch("dynlibOverride", "libcurl")
  switch("passL", "-L" & curlLib & " -lcurl -Wl,-rpath," & curlLib)
  let sqliteLib = getEnv("WAYFOLK_SQLITE_LIB")
  if sqliteLib == "":
    quit "Build Wayfolk inside nix develop so libsqlite3 is available."
  switch("dynlibOverride", "libsqlite3")
  switch("passL", "-L" & sqliteLib & " -lsqlite3 -Wl,-rpath," & sqliteLib)

if jni:
  let
    packages = [
      "dev.monofuel.wayfolk.nim", "dev.monofuel.wayfolk.client.nim",
      "dev.monofuel.wayfolk.voicenim", "dev.monofuel.wayfolk.mcpnim"
    ]
    outputs = [
      "build/native/companion/candidate.tmp.so", "build/native/libwayfolk_autopilot.so",
      "build/native/libwayfolk_voice.so", "build/native/libwayfolk_mcp.so"
    ]
    index = nativeLibraries.find(name)
  switch("app", "lib")
  switch("mm", "orc")
  switch("path", thisDir() / "../genny/src")
  switch("define", "release")
  switch("define", "gennyJava")
  switch("define", "gennyJavaPackage=" & packages[index])
  switch("define", "noSignalHandler")
  switch("out", thisDir() / outputs[index])
  if name == "wayfolk_autopilot":
    switch("define", "wayfolkAutopilot")
    # Both libraries can be loaded into one JVM and need independent Nim state.
    switch("passL", "-Wl,-Bsymbolic")
elif name == "remote_controller":
  switch("define", "release")
  switch("define", "ssl")
  switch("out", thisDir() / "build/wayfolk-remote")
elif name.startsWith("test_"):
  switch("path", thisDir() / "native")
  switch("define", "wayfolkFixtures")
