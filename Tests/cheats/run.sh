#!/bin/sh
# Loads every bundled cheat into the real engine. Run Tests/engine/run.sh first.
set -e
cd "$(dirname "$0")/../.."; B=${TMPDIR:-/tmp}/emu-test
node Tests/cheats/export.js "$B"
clang -w -ICore/bridge Tests/cheats/check.c "$B"/*.o -o "$B/check" -lz -lm
python3 - "$B/gb.gb" <<'P'
import sys
b=bytearray(32768);b[0x100:0x103]=b'\x00\x18\xfe'
b[0x104:0x134]=bytes.fromhex('CEED6666CC0D000B03730083000C000D0008111F8889000EDCCC6EE6DDDDD999BBBB67636E0EECCCDDDC999FBBB9333E')
b[0x134:0x13b]=b'EMUTEST'; b[0x14d]=(-sum(b[0x134:0x14d])-25)&255
open(sys.argv[1],'wb').write(b)
P
"$B/check" Tests/engine/testrom.gba "$B/GBA.txt"
"$B/check" "$B/gb.gb" "$B/GB.txt"
# The Android app runs the same JavaScript in QuickJS, so its answers must match exactly.
node Tests/cheats/quickjs.js "$B"
clang -w -O1 -D_GNU_SOURCE -ICore/bridge Tests/cheats/quickjs.c Core/bridge/CheatJS.c Core/quickjs/*.c -o "$B/qjs" -lm -lpthread
"$B/qjs" "$B/calls.txt" > "$B/qjs.txt"
cmp "$B/node.txt" "$B/qjs.txt" && echo "QuickJS and Node agree on every call"
