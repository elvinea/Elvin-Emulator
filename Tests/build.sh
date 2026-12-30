# Builds both engines into $B/libemu.a. Sourced by the test scripts, from the repo root.
B=${TMPDIR:-/tmp}/emu-test; mkdir -p "$B/o"
DEF="-DEMU_WIRE_TEST -DMINIMAL_CORE=1 -DDISABLE_THREADING -DM_CORE_GBA -DM_CORE_GB -DMGBA_STANDALONE -DHAVE_STRDUP -DHAVE_STRNDUP -DHAVE_LOCALTIME_R -DHAVE_LOCALE -DHAVE_USELOCALE -DHAVE_STRTOF_L -D_GNU_SOURCE $EXTRA"
[ "$(uname)" = Darwin ] && DEF="$DEF -DHAVE_XLOCALE -DHAVE_STRLCPY"
CC=${CC:-clang}; CXX=${CXX:-clang++}
for f in Core/units/*.c Core/bridge/EmuCore.c Core/bridge/EmuNet.c Core/bridge/EmuWire.c Core/bridge/Bank.c Core/bridge/CheatPack.c Core/monocypher/monocypher.c Core/dsunits/* Core/bridge/DSCore.cpp; do
  o="$B/o/$(basename "$f").o"; [ "$o" -nt "$f" ] && continue
  case $f in
    *.cpp) echo "$CXX -std=c++17 -O3 -w $EXTRA -ICore/melonds -ICore/melonds/teakra/include -ICore/melonds/teakra/src -ICore/bridge -c $f -o $o";;
    Core/dsunits/*) echo "$CC -O3 -w $EXTRA -ICore/melonds -c $f -o $o";;
    *) echo "$CC -std=gnu11 -O2 -w $DEF -ICore/mgba/include -ICore/mgba/src -ICore/bridge -c $f -o $o";;
  esac
done > "$B/todo"
tr '\n' '\0' < "$B/todo" | xargs -0 -P4 -n1 sh -c 'eval "$1"' _   # not -I: the Mac's xargs cuts long lines
rm -f "$B/libemu.a"; ar rcs "$B/libemu.a" "$B"/o/*.o
MACLIBS=; [ "$(uname)" = Darwin ] && MACLIBS="-framework CoreFoundation" || true
link() { "$CC" -std=gnu11 -g -w $EXTRA -ICore/bridge -c "$1" -o "$2.main.o" && "$CXX" $EXTRA "$2.main.o" "$B/libemu.a" -o "$2" -lz -lm -lpthread $MACLIBS; }
