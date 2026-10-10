--path:"../../genny/src"
--mm:orc
--threads:on
--app:lib
--hints:off
--define:gennyJava
--define:"gennyJavaPackage=dev.monofuel.wayfolk.nim"
--define:noSignalHandler

# Link libcurl directly: inside the JVM on NixOS a bare dlopen("libcurl.so")
# finds nothing, so the library path is baked in with an rpath instead.
let curlLib = getEnv("WAYFOLK_CURL_LIB")
if curlLib == "":
  quit "WAYFOLK_CURL_LIB is not set; build inside `nix develop`"
switch("dynlibOverride", "libcurl")
switch("passL", "-L" & curlLib & " -lcurl -Wl,-rpath," & curlLib)
