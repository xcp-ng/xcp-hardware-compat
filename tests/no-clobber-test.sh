#!/bin/sh
# Links planted at the names the next run will use must not be written through.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
echo untouched > "$work/victim"
mkdir "$work/out"
now=$(date -u +%s)
for i in 0 1 2 3 4 5; do
    n="xcpng-hwreport-$(date -u -d "@$((now + i))" +%Y%m%d-%H%M%S)"
    ln -s "$work/victim" "$work/out/$n"
    ln -s "$work/victim" "$work/out/$n.tar.gz"
done
if sh "$here/../xcpng-hwreport.sh" "$work/out" > "$work/run.log" 2>&1; then
    cat "$work/run.log"; echo "FAIL: the script ran over planted links" >&2; exit 1
fi
[ "$(cat "$work/victim")" = untouched ] || { echo "FAIL: the link target was written" >&2; exit 1; }
echo "PASS: refused ($(head -n 1 "$work/run.log")), link target untouched"
