#!/bin/sh
# Builds both engines and runs the GBA checks. Needs clang, zlib and python3.
set -e
cd "$(dirname "$0")/../.."
. Tests/build.sh
link Tests/engine/test_core.c "$B/test"
python3 - "$B" <<'P'
import sys,zipfile
b=sys.argv[1];r=open('Tests/engine/testrom.gba','rb').read()
for n,m in(('good1',8),('good2',0)):
    with zipfile.ZipFile(f'{b}/{n}.zip','w',m) as z: z.writestr('readme.txt','x'*99);z.writestr('__MACOSX/x.gba','no');z.writestr('dir/My Game (E).gba',r)
with zipfile.ZipFile(f'{b}/none.zip','w') as z: z.writestr('a.txt','hi')
d=bytearray(open(f'{b}/good1.zip','rb').read());d[len(d)//2]^=255;open(f'{b}/corrupt.zip','wb').write(d)
open(f'{b}/cut.zip','wb').write(open(f'{b}/good1.zip','rb').read()[:300]);open(f'{b}/tiny.zip','wb').write(b'PK')
P
"$B/test" Tests/engine/testrom.gba "$B"/good1.zip "$B"/good2.zip "$B"/none.zip "$B"/cut.zip "$B"/tiny.zip "$B"/corrupt.zip
