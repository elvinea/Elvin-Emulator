#!/bin/sh
# Builds the engine and runs its checks. Needs clang, zlib and python3.
set -e
cd "$(dirname "$0")/../.."
B=${TMPDIR:-/tmp}/emu-test; mkdir -p "$B"
DEF="-DMINIMAL_CORE=1 -DDISABLE_THREADING -DM_CORE_GBA -DM_CORE_GB -DMGBA_STANDALONE -DHAVE_STRDUP -DHAVE_STRNDUP -DHAVE_LOCALTIME_R -DHAVE_LOCALE -DHAVE_USELOCALE -DHAVE_STRTOF_L -D_GNU_SOURCE $EXTRA"
[ "$(uname)" = Darwin ] && DEF="$DEF -DHAVE_XLOCALE -DHAVE_STRLCPY"
for f in Core/units/*.c Core/bridge/EmuCore.c; do
  o="$B/$(basename "$f" .c).o"; [ "$o" -nt "$f" ] || ${CC:-clang} -std=gnu11 -O2 -w $DEF -ICore/mgba/include -ICore/mgba/src -ICore/bridge -c "$f" -o "$o"
done
${CC:-clang} -std=gnu11 -g -w $EXTRA -ICore/bridge Tests/engine/test_core.c "$B"/*.o -o "$B/test" -lz -lm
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
