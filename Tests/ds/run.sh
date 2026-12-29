#!/bin/sh
# Builds the DS engine and runs its checks.
set -e
cd "$(dirname "$0")/../.."
. Tests/build.sh
python3 - "$B" <<'P'
import sys,zipfile
b=sys.argv[1]
with zipfile.ZipFile(b+'/ds.zip','w',8) as z: z.writestr('info.txt','x'*99);z.write('Tests/ds/testrom.nds','a/My DS Game.nds')
with zipfile.ZipFile(b+'/none.zip','w') as z: z.writestr('a.txt','hi')
P
link Tests/ds/test_ds.c "$B/test-ds"
"$B/test-ds" Tests/ds/testrom.nds "$B/ds.zip" Tests/engine/testrom.gba "$B/none.zip"
