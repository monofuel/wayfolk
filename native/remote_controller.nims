switch("mm", "orc")
switch("threads", "on")
switch("define", "useMalloc")
switch("define", "ssl")
let curlLib = getEnv("WAYFOLK_CURL_LIB")
if curlLib == "": quit "build inside `nix develop`"
switch("dynlibOverride", "libcurl")
switch("passL", "-L" & curlLib & " -lcurl -Wl,-rpath," & curlLib)
