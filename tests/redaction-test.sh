#!/bin/sh
# Run xcpng-hwreport.sh, then fail if any identifier of this machine, or of the fixture installer
# log, is in the archive. Run as root: the script reads less without it, and so does this test.
#
#   sh tests/redaction-test.sh                  # this machine
#   WITH_INSTALL_LOG=1 sh tests/redaction-test.sh   # also the fixture log, as in the installer
#   NO_TAR=1 sh tests/redaction-test.sh          # hide tar: the python3 or zip fallback must work
set -eu
LC_ALL=C
export LC_ALL
here=$(cd "$(dirname "$0")" && pwd)
script="$here/../xcpng-hwreport.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

if [ "${WITH_INSTALL_LOG:-0}" = 1 ]; then
    mkdir -p /opt/xensource/installer
    cp "$here/fixtures/install-log" /tmp/install-log
    # The live hostname rarely reaches a log in a container, so put it where the scrub must find it.
    echo "INFO     [2026-12-11 11:14:54] live system: $(cat /proc/sys/kernel/hostname)" >> /tmp/install-log
fi

path=$PATH
if [ "${NO_TAR:-0}" = 1 ]; then
    mkdir "$work/shim"
    printf '#!/bin/sh\nexit 127\n' > "$work/shim/tar"
    chmod +x "$work/shim/tar"
    path="$work/shim:$PATH"
fi

mkdir "$work/out"
PATH=$path sh "$script" "$work/out" > "$work/run.log" 2>&1 || { cat "$work/run.log"; fail "the script exited non-zero"; }
archive=$(find "$work/out" -maxdepth 1 \( -name '*.tar.gz' -o -name '*.zip' \) | head -n 1)
[ -n "$archive" ] || { cat "$work/run.log"; fail "no archive was made"; }
mkdir "$work/x"
case "$archive" in
    *.zip) (cd "$work/x" && unzip -q "$archive") ;;
    *) tar -xzf "$archive" -C "$work/x" ;;
esac
echo "archive: ${archive##*/}, $(find "$work/x" -type f | wc -l) files"

# This machine's identifiers. Short values and placeholders are skipped: they match ordinary text.
{
    cat /proc/sys/kernel/hostname
    for f in /sys/class/dmi/id/product_uuid /sys/class/dmi/id/product_serial /sys/class/dmi/id/board_serial \
             /sys/class/dmi/id/chassis_serial /sys/class/net/*/address /sys/block/*/device/serial \
             /sys/class/nvme/*/serial; do
        [ -r "$f" ] && cat "$f"
    done
    if command -v lsblk >/dev/null 2>&1; then lsblk -dno SERIAL,WWN | tr ' ' '\n'; fi
    if [ "${WITH_INSTALL_LOG:-0}" = 1 ]; then cat "$here/fixtures/install-log.secrets"; fi
} 2>/dev/null | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | awk 'length($0) >= 6' |
    grep -viE '^(00:00:00:00:00:00|none|not specified|default string|to be filled by o\.e\.m\.|0+)$' |
    sort -u > "$work/secrets"
[ -s "$work/secrets" ] || fail "no identifier to look for: the test would prove nothing"

leaks=0
while IFS= read -r s; do
    if grep -rqiF -- "$s" "$work/x"; then
        echo "LEAK: $s in $(grep -rliF -- "$s" "$work/x" | sed "s#$work/x/##" | tr '\n' ' ')"
        leaks=$((leaks + 1))
    fi
done < "$work/secrets"
echo "identifiers checked: $(wc -l < "$work/secrets"), left in the archive: $leaks"
[ "$leaks" = 0 ] || fail "identifiers left in the archive"

if grep -rhoE '([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}' "$work/x" | grep -q .; then
    fail "a MAC-shaped string is left: $(grep -rhoE '([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}' "$work/x" | head -n 3 | tr '\n' ' ')"
fi

# What must stay: a redactor that empties everything would pass every check above.
[ -s "$(find "$work/x" -name summary.txt)" ] || fail "summary.txt is empty"
if [ "${WITH_INSTALL_LOG:-0}" = 1 ]; then
    log=$(find "$work/x" -name install-log.txt)
    [ -n "$log" ] || fail "install-log.txt is missing"
    while IFS= read -r k; do
        grep -qF -- "$k" "$log" || fail "redaction removed something it must keep: $k"
    done < "$here/fixtures/install-log.kept"
fi
echo "PASS"
