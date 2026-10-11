import lua53

let L = newstate()
L.openSandbox()
doAssert L.load("x = 40 + 2", "t") == ""
discard L.getglobal("x")
doAssert L.toInt(-1) == 42
L.pop()
doAssert L.load("return os.exit()", "t") != ""
doAssert L.load("syntax error here", "t") != ""
L.close()
echo "ok"
