#!/bin/bash
# Install the patched ath12k via DKMS and hot-swap it in, rolling back to the
# stock driver automatically if WiFi doesn't come back within 60 s.
#
# Run as root, from a LOCAL session (console or desktop): WiFi drops for
# ~10-30 s while the driver is swapped.
#
# With Secure Boot enabled, this refuses to run until the DKMS signing key
# (MOK) is enrolled: a module signed with an unenrolled key is rejected, which
# on a WiFi-only machine means no network at all.
#
#   sudo ./install-and-test.sh            # auto-detects the ath12k interface
#   sudo IFACE=wlp1s0 ./install-and-test.sh

set -u
PKG=ath12k-mlo-peerid
VER=$(sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' "$(dirname "$0")/dkms/dkms.conf")
KVER=$(uname -r)
HERE=$(cd "$(dirname "$0")" && pwd)
MOK=/var/lib/shim-signed/mok/MOK.der

log() { echo "[$(date +%T)] $*"; }

[ "$(id -u)" -eq 0 ] || { echo "run as root (sudo)"; exit 1; }

# The interface bound to ath12k (WCN7850 and friends), unless IFACE is given.
if [ -z "${IFACE:-}" ]; then
    for d in /sys/class/net/*; do
        drv=$(basename "$(readlink -f "$d/device/driver" 2>/dev/null)" 2>/dev/null)
        case "$drv" in ath12k*) IFACE=$(basename "$d"); break ;; esac
    done
fi
[ -n "${IFACE:-}" ] || { log "ABORT: no ath12k network interface found (set IFACE=...)"; exit 1; }
log "interface: $IFACE, kernel: $KVER, package: $PKG/$VER"

if mokutil --sb-state 2>/dev/null | grep -q 'SecureBoot enabled'; then
    if ! mokutil --test-key "$MOK" 2>/dev/null | grep -q 'is already enrolled'; then
        log "ABORT: Secure Boot is on and $MOK is not enrolled yet."
        log "Run: sudo mokutil --import $MOK, reboot, and choose Enroll MOK in the blue MokManager screen."
        exit 1
    fi
fi

wifi_ok() {
    local gw
    for _ in $(seq 60); do
        gw=$(ip -4 route show default dev "$IFACE" 2>/dev/null | awk '/via/ {print $3; exit}')
        [ -n "$gw" ] && ping -c1 -W1 -I "$IFACE" "$gw" >/dev/null 2>&1 && return 0
        sleep 1
    done
    return 1
}

reload() {
    modprobe -r ath12k_wifi7 ath12k
    modprobe ath12k_wifi7
}

rsync -a --delete "$HERE/dkms/" "/usr/src/$PKG-$VER/"
dkms add "$PKG/$VER" 2>/dev/null
dkms install "$PKG/$VER" -k "$KVER" || { log "ABORT: dkms install failed (wrong kernel? see dkms.conf BUILD_EXCLUSIVE_KERNEL); stock driver untouched."; exit 1; }
log "now resolves to: $(modinfo -n ath12k)"

log "swapping in patched driver..."
reload
# The loaded module must be OUR build (srcversion match), not a stock fallback.
if [ "$(cat /sys/module/ath12k/srcversion 2>/dev/null)" = "$(modinfo -F srcversion ath12k)" ] &&
   modinfo -n ath12k | grep -q '/updates/dkms/' && wifi_ok; then
    log "SUCCESS: WiFi up on patched driver (signer: $(modinfo -F signer ath12k))"
    exit 0
fi

log "WiFi did not come back -- rolling back to the stock driver"
dkms remove "$PKG/$VER" --all
depmod -a "$KVER"
reload
wifi_ok && log "rolled back; WiFi up on stock driver" || log "rolled back, but WiFi is still down -- reboot, or use another network path"
exit 1
