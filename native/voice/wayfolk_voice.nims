--path:"../../../genny/src"
--mm:orc
--threads:on
--app:lib
--hints:off
--define:gennyJava
--define:"gennyJavaPackage=dev.monofuel.wayfolk.voicenim"
--define:noSignalHandler
# Buffers move between Mummy, speech worker and JVM threads that can exit.
--define:useMalloc

let curlLib = getEnv("WAYFOLK_CURL_LIB")
if curlLib == "":
  quit "WAYFOLK_CURL_LIB is not set; build inside `nix develop`"
switch("dynlibOverride", "libcurl")
switch("passL", "-L" & curlLib & " -lcurl -Wl,-rpath," & curlLib)
