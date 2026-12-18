#!/bin/sh
# xcpng-hwreport: collect hardware information for an XCP-ng hardware
# compatibility report, without personal or identifying data.
#
# Runs on XCP-ng 9 (dom0 or installer shell) and on any Linux distribution,
# for example a live USB, when XCP-ng doesn't install or boot. POSIX sh only;
# optional tools (lspci, lsblk, ethtool, xl, rpm) are used when present.
# No network access, nothing installed. Root gives a few more details
# (kernel messages, Xen information), but isn't required.
#
# Never collected: serial numbers, UUIDs, asset tags, MAC addresses, IP
# addresses, hostnames, disk serials and WWNs, user names, disk contents.
# Read the files before sending them anyway.
#
# Usage: sh xcpng-hwreport.sh [output directory]

SCRIPT_VERSION=3
LC_ALL=C
export LC_ALL
# The report holds hardware details: owner-only files, as in any shared /tmp.
umask 077

stamp=$(date -u +%Y%m%d-%H%M%S)
outbase=${1:-.}
name="xcpng-hwreport-$stamp"
out="$outbase/$name"
mkdir -p "$outbase" || { echo "Can't create $outbase" >&2; exit 1; }
# A fresh directory, never an existing one or a link planted under that name.
mkdir "$out" || { echo "Can't create $out (does it already exist?)" >&2; exit 1; }

have() { command -v "$1" >/dev/null 2>&1; }
rd() { [ -r "$1" ] && cat "$1" 2>/dev/null; }

# Hostnames to scrub from free text (kernel messages, command lines).
hn=$(hostname 2>/dev/null || cat /proc/sys/kernel/hostname 2>/dev/null)
hns=${hn%%.*}

# Replace a name and its first label. From 4 characters each is replaced wherever it appears,
# inside a longer string too (host-01, nas_backup). A shorter one only where it stands alone,
# with - and _ counted as separators: "nas" goes, "dummy" stays when the name is "my". The name
# is escaped for sed -E. The boundary rule runs twice: two adjacent names share a separator.
# A subshell, so its variables and set -- cannot touch the script's own (name is the report name).
scrub_name() (
    b='[^A-Za-z0-9]'
    name=$1
    set --
    for n in "$name" "${name%%.*}"; do
        e=$(printf '%s\n' "$n" | sed 's/[][\\/.*^$+?(){}|]/\\&/g')
        if [ ${#n} -ge 4 ]; then
            set -- "$@" -e "s/$e/<hostname>/g"
        else
            set -- "$@" -e "s/(^|$b)$e($b|\$)/\1<hostname>\2/g" -e "s/(^|$b)$e($b|\$)/\1<hostname>\2/g"
        fi
    done
    sed -E "$@"
)

# Remove identifying data from free text: drop lines about serials and WWNs,
# replace MAC, IPv4, IPv6 addresses, UUIDs and the hostname.
scrub() {
    sed -E \
        -e '/[Ss]erial|SerialNumber|[Ww][Ww][Nn]|[Aa]sset/d' \
        -e 's/([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}/<mac>/g' \
        -e 's/[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}/<uuid>/g' \
        -e 's/([0-9]{1,3}\.){3}[0-9]{1,3}/<ipv4>/g' \
        -e 's/([0-9A-Fa-f]{1,4}:)*[0-9A-Fa-f]{0,4}::[0-9A-Fa-f:]*/<ipv6>/g' \
        -e 's/[0-9A-Fa-f]{1,4}(:[0-9A-Fa-f]{1,4}){7}/<ipv6>/g' |
    if [ -n "$hns" ] && [ "$hns" != localhost ]; then
        scrub_name "$hn"
    else
        cat
    fi
}

# XCP-ng host (not a live distribution): the package list is collected too,
# so that a report can be tied to exact Xen and kernel builds.
is_xcpng=no
if have rpm; then
    if rpm -q xcp-ng-release >/dev/null 2>&1 || grep -qi 'xcp-ng' /etc/os-release 2>/dev/null; then is_xcpng=yes; fi
fi

# --- summary.txt: machine, firmware, CPU, memory, environment ---
{
    echo "xcpng-hwreport version $SCRIPT_VERSION, $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "run as: $( [ "$(id -u)" = 0 ] && echo root || echo 'normal user (fewer details)')"
    echo
    echo "== Environment"
    if [ -r /etc/os-release ]; then
        . /etc/os-release 2>/dev/null
        echo "os: ${PRETTY_NAME:-$NAME $VERSION_ID}"
    fi
    echo "kernel: $(uname -r) $(uname -m)"
    if [ -r /sys/hypervisor/version/major ]; then
        echo "running under Xen: yes, Xen $(rd /sys/hypervisor/version/major).$(rd /sys/hypervisor/version/minor)$(rd /sys/hypervisor/version/extra)"
    fi
    [ -d /opt/xensource/installer ] && echo "XCP-ng installer environment: yes"
    if [ "$is_xcpng" = yes ]; then
        echo "XCP-ng: yes (full package list in packages.txt)"
        rpm -q xcp-ng-release 2>/dev/null | grep -v 'not installed'
        # Packages of the running kernel and of the Xen the host booted.
        if [ -e "/boot/vmlinuz-$(uname -r)" ]; then
            echo "running kernel package: $(rpm -qf "/boot/vmlinuz-$(uname -r)" 2>/dev/null)"
        else
            echo "running kernel package: not found (installer or live system), kernel $(uname -r)"
        fi
        [ -e /boot/xen.gz ] && echo "Xen package: $(rpm -qf "$(readlink -f /boot/xen.gz)" 2>/dev/null)"
    fi
    echo
    echo "== Machine (DMI, non-serial fields only)"
    for f in sys_vendor product_name product_version product_family board_vendor board_name board_version bios_vendor bios_version bios_date bios_release chassis_vendor chassis_type; do
        v=$(rd /sys/class/dmi/id/$f)
        # Skip vendor placeholders.
        case "$v" in ""|0123456789|"To Be Filled By O.E.M."|"Default string"|"System Product Name"|"System Version"|"Not Specified"|"Not Applicable"|"Type1ProductConfigId"|"Family") continue;; esac
        echo "$f: $v"
    done
    echo
    echo "== Firmware"
    if [ -d /sys/firmware/efi ]; then
        echo "boot mode: UEFI"
        sb=$(ls /sys/firmware/efi/efivars/SecureBoot-* 2>/dev/null | head -n 1)
        if [ -n "$sb" ] && [ -r "$sb" ]; then
            # 4 bytes of attributes, then the value.
            val=$(cat "$sb" 2>/dev/null | od -An -t u1 -j 4 -N 1 | tr -d ' \n')
            case "$val" in 1) echo "secure boot: enabled";; 0) echo "secure boot: disabled";; *) echo "secure boot: unknown";; esac
        else
            echo "secure boot: unknown (efivars not readable)"
        fi
    else
        echo "boot mode: BIOS (legacy), or EFI not exposed to this system"
    fi
    echo
    echo "== CPU (under Xen: dom0 view for counts and flags; the whole machine is above or in xen.txt)"
    awk -F': *' '
        /^vendor_id/ && !v {print "vendor: " $2; v=1}
        /^cpu family/ && !f {print "family: " $2; f=1}
        /^model[ \t]*:/ && !m {print "model number: " $2; m=1}
        /^model name/ && !n {print "model name: " $2; n=1}
        /^stepping/ && !s {print "stepping: " $2; s=1}
        /^microcode/ && !c {print "microcode: " $2; c=1}
        /^physical id/ {p[$2]=1}
        /^processor/ {t++}
        END {np=0; for (i in p) np++; print "sockets: " (np ? np : "unknown"); print "logical CPUs: " t}
    ' /proc/cpuinfo
    flags=" $(awk -F': *' '/^flags/ {print $2; exit}' /proc/cpuinfo) "
    printf 'flags of interest:'
    for f in vmx svm lm cx16 lahf_lm popcnt sse4_1 sse4_2 ssse3 avx avx2 bmi1 bmi2 fma movbe avx512f; do
        case "$flags" in *" $f "*) printf ' %s' "$f";; esac
    done
    echo
    v2=yes
    for f in cx16 lahf_lm popcnt sse4_1 sse4_2 ssse3; do
        case "$flags" in *" $f "*) ;; *) v2=no;; esac
    done
    echo "x86-64-v2 flags all present: $v2"
    echo
    if [ -d /proc/xen ] && have xl && xl info >/dev/null 2>&1; then
        echo "== Whole machine (from Xen)"
        xl info 2>/dev/null | awk -F': *' '
            /^nr_cpus/ {c=$2} /^nr_nodes/ {n=$2} /^cores_per_socket/ {k=$2}
            /^threads_per_core/ {t=$2} /^total_memory/ {m=$2}
            END {
                if (k && t) print "sockets: " c/(k*t)
                print "logical CPUs: " c
                print "NUMA nodes: " n
                print "memory: " m " MiB"
            }'
        echo
        echo "== Memory and NUMA (dom0 view only, not the whole machine)"
    elif [ -d /proc/xen ]; then
        echo "== Memory and NUMA (dom0 view only: run as root for the whole machine)"
    else
        echo "== Memory and NUMA"
    fi
    awk '/^MemTotal/ {printf "memory: %d MiB\n", $2/1024}' /proc/meminfo
    n=$(ls -d /sys/devices/system/node/node[0-9]* 2>/dev/null | wc -l)
    echo "NUMA nodes: $n"
} > "$out/summary.txt" 2>/dev/null

# --- pci.txt: devices with IDs and drivers ---
{
    if have lspci; then
        lspci -nnk 2>/dev/null
    else
        echo "(lspci not available, raw IDs from /sys)"
        for d in /sys/bus/pci/devices/*; do
            [ -d "$d" ] || continue
            drv=""
            [ -L "$d/driver" ] && drv=$(basename "$(readlink "$d/driver")")
            echo "$(basename "$d") class $(rd $d/class) [$(rd $d/vendor | sed 's/0x//'):$(rd $d/device | sed 's/0x//')] subsystem [$(rd $d/subsystem_vendor | sed 's/0x//'):$(rd $d/subsystem_device | sed 's/0x//')] driver: ${drv:-none}"
        done
    fi
} > "$out/pci.txt"

# --- net.txt: network interfaces (no MAC, no IP) ---
{
    for n in /sys/class/net/*; do
        [ -e "$n/device" ] || continue
        i=$(basename "$n")
        drv=""
        [ -L "$n/device/driver" ] && drv=$(basename "$(readlink "$n/device/driver")")
        bus=$(basename "$(readlink -f "$n/device")")
        echo "$i: driver ${drv:-none}, bus $bus, link $(rd $n/operstate), speed $(rd $n/speed 2>/dev/null || echo '?') Mb/s"
        if have ethtool; then
            ethtool -i "$i" 2>/dev/null | grep -E '^(driver|version|firmware-version):' | sed 's/^/    /'
        fi
    done
} > "$out/net.txt"

# --- storage.txt: disks and controllers (no serial, no WWN) ---
{
    for b in /sys/block/*; do
        d=$(basename "$b")
        case "$d" in loop*|ram*|zram*|dm-*|sr*|fd*|nbd*|td*) continue;; esac
        size=$(( $(rd $b/size || echo 0) / 2048 ))
        path=$(readlink -f "$b/device" 2>/dev/null)
        case "$path" in
            *usb*) tr=usb;; *nvme*) tr=nvme;; *ata*) tr=ata;; *sas*|*host*/port-*) tr=sas;; *virtio*) tr=virtio;; *) tr=other;;
        esac
        model=$(rd $b/device/model | sed 's/ *$//')
        vendor=$(rd $b/device/vendor | sed 's/ *$//')
        fw=$(rd $b/device/firmware_rev || rd $b/device/rev)
        ctrl=""
        p=$path
        while [ -n "$p" ] && [ "$p" != / ]; do
            if [ -L "$p/driver" ] && [ -e "$p/vendor" ]; then ctrl=$(basename "$(readlink "$p/driver")") ; break; fi
            p=$(dirname "$p")
        done
        echo "$d: ${vendor:+$vendor }${model:-unknown model}, $size MiB, transport $tr, rotational $(rd $b/queue/rotational), firmware ${fw:-?}, controller driver ${ctrl:-?}"
    done
    if [ -r /proc/mdstat ]; then
        echo
        echo "== software RAID (/proc/mdstat)"
        cat /proc/mdstat
    fi
} > "$out/storage.txt"

# --- kernel-errors.txt: device and firmware errors only, scrubbed ---
{
    if dmesg >/dev/null 2>&1; then
        dmesg 2>/dev/null | grep -iE 'firmware|fail|error|timeout|iommu|dmar|amd-vi|ivrs|acpi.*(bug|error|warn)|mce|machine check|microcode|no driver|unsupported|taint' | head -n 400 | scrub
        # Full kernel log of this boot, scrubbed, for the developers.
        dmesg 2>/dev/null | scrub > "$out/kernel-log.txt"
    else
        echo "(kernel messages not readable: run as root for this part)"
    fi
} > "$out/kernel-errors.txt"

# --- xen.txt: only under Xen, as root ---
if [ -d /proc/xen ] && have xl; then
    {
        echo "== xl info (selected fields)"
        xl info 2>/dev/null | grep -E '^(release|machine|nr_cpus|nr_nodes|cores_per_socket|threads_per_core|cpu_mhz|hw_caps|virt_caps|total_memory|xen_version|xen_caps|xen_scheduler|xen_commandline|dom0_kernel)[ \t]*:' | scrub
        echo
        echo "== xl info -n (NUMA topology)"
        xl info -n 2>/dev/null | sed -n '/^cpu_topology/,$p' | head -n 300
        echo
        echo "== Xen boot messages: errors and warnings"
        xl dmesg 2>/dev/null | grep -iE 'error|warn|fail|bug|iommu|unsupported|disabled' | head -n 200 | scrub
    } > "$out/xen.txt"
    # Full Xen log of this boot, scrubbed, for the developers.
    xl dmesg 2>/dev/null | scrub > "$out/xen-log.txt"
fi

# --- packages.txt: only on XCP-ng ---
if [ "$is_xcpng" = yes ]; then
    rpm -qa 2>/dev/null | sort > "$out/packages.txt"
fi

# --- installer log: when run from the XCP-ng installer shell, after a failed install ---
# The log records the answers given to the installer, so the values of the identifying ones
# go too: the hostname typed for the new host, nameservers, NTP servers, the network setup,
# the install source (a URL can carry a login), and disk and iSCSI identifiers.
scrub_install() {
    sed -E \
        -e 's/^(.*(manual-hostname|manual-nameservers|ntp-servers|net-admin-configuration|source-address|domain) := ).*/\1<redacted>/' \
        -e "s#://[^ '\"]*@#://<redacted>@#g" \
        -e "s/'(manual-hostname|net-admin-configuration|source-address|manual-nameservers|ntp-servers|domain)': ('[^']*'|\([^)]*\)|\[[^]]*\]|<[^>]*>)/'\1': '<redacted>'/g" \
        -e 's#disk/by-id/[^ ,'"'"'")]+#disk/by-id/<redacted>#g' \
        -e 's/(eui|naa)\.[0-9A-Fa-f]{8,}/\1.<redacted>/g' \
        -e 's/wwn-0x[0-9A-Fa-f]+/wwn-<redacted>/g' \
        -e 's/iqn\.[0-9]{4}-[0-9]{2}\.[^ ,'"'"'")]+/iqn.<redacted>/g' |
    # The new host's name is also inside dumps of the whole answer set: remove it everywhere.
    if [ -n "$newhn" ]; then
        scrub_name "$newhn"
    else
        cat
    fi
}
if [ -d /opt/xensource/installer ] && [ -f /tmp/install-log ] && [ ! -L /tmp/install-log ]; then
    newhn=$(sed -n "s/.*manual-hostname := (True, '\([^']*\)').*/\1/p" /tmp/install-log | head -n 1)
    scrub_install < /tmp/install-log | scrub > "$out/install-log.txt"
fi

# --- package everything. XCP-ng 9 dom0 has no tar: fall back to python3, then zip ---
# Never write through an existing file or link of the same name.
archive=""
if [ -e "$outbase/$name.tar.gz" ] || [ -L "$outbase/$name.tar.gz" ] || [ -e "$outbase/$name.zip" ] || [ -L "$outbase/$name.zip" ]; then
    echo "$outbase/$name archive already exists: attach the files of $out/ instead" >&2
    exit 1
fi
set -C
# Each archiver is tried in turn until one works. A failed attempt's partial file is removed:
# the checks above showed no file of that name existed before.
if have tar && have gzip; then
    # The shell creates the file under set -C, so it never writes through a planted link (tar -f
    # would open it itself). No pipe, so the status is tar's: in "tar | gzip" only gzip's counts.
    if (cd "$outbase" && tar -czf - "$name" > "$name.tar.gz"); then
        archive="$outbase/$name.tar.gz"
    else
        rm -f "$outbase/$name.tar.gz"
    fi
fi
if [ -z "$archive" ] && have python3; then
    # -I: ignore PYTHON* variables and do not import from the current or script directory
    if python3 -I -c 'import sys, tarfile
t = tarfile.open(sys.argv[1], "x:gz"); t.add(sys.argv[2], arcname=sys.argv[3]); t.close()' \
        "$outbase/$name.tar.gz" "$out" "$name"; then
        archive="$outbase/$name.tar.gz"
    else
        rm -f "$outbase/$name.tar.gz"
    fi
fi
if [ -z "$archive" ] && have zip; then
    if (cd "$outbase" && zip -qr - "$name" > "$name.zip"); then
        archive="$outbase/$name.zip"
    else
        rm -f "$outbase/$name.zip"
    fi
fi
echo "Report written in: $out/"
if [ -n "$archive" ]; then
    echo "Archive to attach: $archive ($(du -k "$archive" | cut -f1) KiB)"
else
    echo "no archive could be made (no tar, python3 or zip, or it failed): attach the files of $out/ instead"
fi
echo "Please read the files before sending them."
