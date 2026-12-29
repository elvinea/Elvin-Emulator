#!/bin/sh
# Checks the link cable and the connection between two phones, using tiny original programs.
set -e
cd "$(dirname "$0")/../.."
. Tests/build.sh
link Tests/link/test_link.c "$B/link"
"$B/link" Tests/link/link.gba Tests/link/link.gb
link Tests/link/test_net.c "$B/net"
"$B/net" Tests/link/link.gba
"$CXX" -std=c++17 -O1 -w Tests/link/test_air.cpp "$B/libemu.a" -o "$B/air" -lz -lm -lpthread $MACLIBS
"$B/air" Tests/ds/testrom.nds
link Tests/link/test_wire.c "$B/wire"
"$B/wire" Tests/link/link.gba
