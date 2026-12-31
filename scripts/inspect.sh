#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p artifacts .build/epic
.build/Debug/Snowbar.app/Contents/MacOS/Snowbar --inspect "$@" | /usr/bin/python3 -c '
import base64,sys,pathlib
for line in sys.stdin:
    if line.startswith("PNG "):
        _,name,data=line.split()
        if name.startswith("favorites-") and name.replace("-","").isalnum():
            pathlib.Path(".build/"+name+".png").write_bytes(base64.b64decode(data))
        if name.startswith("epic-") and name.replace("-","").isalnum():
            pathlib.Path(".build/epic/"+name+".png").write_bytes(base64.b64decode(data))
        if name in ("hunter-panel","menu-forecast","ridge-hunter","ridge-hunter-light","ridge-belleayre","ridge-killington","ridge-whiteface","ridge-whiteface-light","onboarding","dashboard","metric","settings","comparison","offline","trail-map","trail-settings"):
            pathlib.Path("artifacts/"+name+".png").write_bytes(base64.b64decode(data))
    else: print(line.strip())
'
