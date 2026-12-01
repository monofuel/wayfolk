--path:".."
--mm:orc
--threads:on
--hints:off
# Worker threads exit while buffers they allocated are still owned elsewhere.
--define:useMalloc

let curlLib = getEnv("WAYFOLK_CURL_LIB")
if curlLib == "":
  quit "WAYFOLK_CURL_LIB is not set; build inside `nix develop`"
switch("dynlibOverride", "libcurl")
switch("passL", "-L" & curlLib & " -lcurl -Wl,-rpath," & curlLib)
