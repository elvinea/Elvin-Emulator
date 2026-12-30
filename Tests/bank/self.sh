#!/bin/sh
# The bank's own checks, for machines without PKHeX.
cd "$(dirname "$0")/../.."; . Tests/build.sh
link Tests/bank/test_bank.c "$B/bank"; "$B/bank" self App/Resources && link Tests/pack/test_pack.c "$B/pack" && "$B/pack"
