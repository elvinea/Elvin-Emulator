#!/bin/sh
# Checks the Pokémon bank against PKHeX. Needs .NET 10 and a built PKHeX.Core: PKHEX=folder/with/PKHeX.Core.dll Tests/bank/run.sh
cd "$(dirname "$0")/../.."; W=${W:-/tmp/bank}; mkdir -p $W; rm -rf $W/s $W/c; mkdir -p $W/s $W/c; bad=0
${CC:-gcc} -D_Nonnull= -D_Nullable= -g -fsanitize=address,undefined -fno-sanitize-recover=undefined -std=gnu11 -w -ICore/bridge Tests/bank/test_bank.c Core/bridge/Bank.c -lm -o $W/bank || exit 1
cp -r Tests/bank/oracle $W/; dotnet build -c Release $W/oracle -o $W/bin -v q -nologo 2>&1 | grep -E "error" | sort -u | head -5; [ -f $W/bin/oracle.dll ] || exit 1
O="dotnet $W/bin/oracle.dll"; export ASAN_OPTIONS=detect_leaks=0
$O make $W/s; $W/bank read $W/s || bad=1
same() { for f in $W/s/*.$1; do g=${f%.$1}.$2; diff -q $f $g >/dev/null || { bad=1; echo "FAIL $(basename $f) differs from $(basename $g)"; diff $f $g | head -${N:-6}; }; done; }
same txt mine
$W/bank move $W/s || bad=1; $O read $W/s/*.moved || bad=1; same moved.pkhex moved.mine
$O convert $W/s/pairs || bad=1
$W/bank evolve $W/s || bad=1; $O read $W/s/*.evolved || bad=1; same evolved.pkhex evolved.mine
$O cards $W/c; $W/bank cards $W/c || bad=1; $O event $W/c || bad=1
$W/bank gifts $W/s $W/c || bad=1; $O gifts $W/s $W/c || bad=1; rm -f $W/s/g0*
$O practice App/Resources; $W/bank self App/Resources || bad=1; mkdir -p $W/p; cp App/Resources/practice-*.sav $W/p/; $O read $W/p/*.sav || bad=1
[ $bad = 0 ] && echo "all bank checks passed" || echo "BANK CHECKS FAILED"; exit $bad
