# ath12k-mlo-peerid-dkms

A DKMS package that backports the upstream Linux fix **"wifi: ath12k: support
firmware-allocated MLD peer ID"** (mainline v7.2-rc6+) to **Ubuntu 26.04's
`7.0.0-56-generic` kernel**, for Qualcomm **WCN7850** WiFi 7 cards (`ath12k`
/ `ath12k_wifi7`, PCI `17cb:1107`).

> **Unofficial and temporary.** This is not affiliated with Qualcomm, Canonical
> or the Linux kernel maintainers. All code changes are upstream's; this repo
> only rebases them onto Ubuntu's 7.0 source and packages them. It becomes
> obsolete once an Ubuntu kernel ships the fix (see [Retiring it](#retiring-it)).

**Kernels:** `main` targets **7.0.0-56-generic** (package `7.0.0-56.1`). Earlier
packages are tags: [`v7.0.0-48.1`](../../tree/v7.0.0-48.1) and
[`v7.0.0-44.1`](../../tree/v7.0.0-44.1). Between -44 and -48 Ubuntu changed only
`wmi.c`/`wmi.h` in ath12k (an endianness fix and bounds checks), which no patch
here touches: the same 7 patches `git am` cleanly onto -48's source. Ubuntu's
-56 ath12k source is byte-identical to -48's, so the -56 package differs from
-48.1 only in `dkms.conf`.

## The bug

After any **reassociation**, transmit dies while the connection still looks
"connected". A reassociation is either a roam between an access point's 5 GHz
and 6 GHz BSSIDs, or an AP deauth followed by a reconnect to the same BSSID.

```
wpa_supplicant: nl80211: kernel reports: link ID must be set for MLO group key
kernel: wlp…: disconnect from AP xx:xx:xx:xx:xx:08 for new auth to xx:xx:xx:xx:xx:07
kernel: ath12k_wifi7_pci 0000:…: dp_tx: failed to find the peer with peer_id 8193   (hundreds per minute)
NetworkManager: dhcp4 … (never gets a lease)
```

The link stays dead until a manual disconnect and reconnect. A fresh
association always works. The cause is that the driver allocates the ML
(multi-link) peer ID itself, but on WCN7850 the firmware allocates it. The two
agree on a fresh connect and drift apart after a reassociation
(8193 = `0x2001`).

Tracking:
- Ubuntu: [LP#2170059](https://bugs.launchpad.net/ubuntu/+source/linux/+bug/2170059)
  (backport and test results in
  [comment #3](https://bugs.launchpad.net/ubuntu/+source/linux/+bug/2170059/comments/3)),
  and [LP#2168714](https://bugs.launchpad.net/ubuntu/+source/linux/+bug/2168714)
  (the same desync escalating to a firmware hang).
- Kernel: [bugzilla 221039](https://bugzilla.kernel.org/show_bug.cgi?id=221039).

## What's in it

| upstream | subject | on Ubuntu 7.0.0-44 / -48 / -56 |
|---|---|---|
| 47abd2ca2815 | fix out-of-bounds clear_bit in ath12k_mac_dp_peer_cleanup() | already present, not included |
| 21ca38bb6b53 | factor out peer assoc send-and-wait into a helper | clean cherry-pick |
| dd121ed779dd | keep ATH12K_PEER_ML_ID_VALID set in ath12k_sta::ml_peer_id | clean cherry-pick |
| a08455ee85a2 | add support for HTT_T2H_MSG_TYPE_MLO_RX_PEER_MAP | clean cherry-pick |
| 378e659029d5 | introduce host_alloc_ml_id hardware parameter | context-only adjustment (no `hw_params.client` struct in 7.0) |
| 1726a7a10c4f | do not advertise MLD peer ID for firmware-allocate devices | clean cherry-pick |
| a7619b3bcba4 | defer dp_peer registration when firmware allocates MLD peer ID | clean cherry-pick |
| 469d7e6077c1 | resolve PENDING ML peer ID from MLO_PEER_MAP HTT event | context-only adjustment (extra `survey_lock` init in 7.0) |

- `patches/`: the 7 commits as they apply to Ubuntu's `linux-source-7.0.0`
  ath12k tree (`git am`; made on 7.0.0-44.44, apply unchanged to 7.0.0-48.48 and 7.0.0-56.56). Upstream authorship, messages and
  trailers are kept; each carries a `(cherry picked|backported from commit …)`
  line and the backporter's sign-off.
- `dkms/`: Ubuntu's 7.0.0-56 `drivers/net/wireless/ath/ath12k` with those
  patches applied, plus `dkms.conf`. It builds `ath12k` and `ath12k_wifi7`
  against Ubuntu's own mac80211/cfg80211; nothing else is replaced.
- `install-and-test.sh`: installs via DKMS, hot-swaps the driver, and rolls
  back to the stock driver if the gateway doesn't answer within 60 s.

Every use of `ml_peer_id`, `free_ml_peer_id_map` and `host_alloc_ml_id` in
`mac.c`, `peer.c`, `dp_peer.c` and `dp_htt.c` matches v7.2. It builds without
warnings.

**Related work:** Qualcomm/Canonical carry the same series in their
`linux-qcom` (arm64 Snapdragon) kernel,
[qualcomm-linux/ubuntu-qcom-kernel#167](https://github.com/qualcomm-linux/ubuntu-qcom-kernel/pull/167).
That doesn't reach the generic x86 kernel used with PCIe WCN7850 cards.

## Tested

One desktop on Ubuntu 26.04, kernel 7.0.0-44-generic, WCN7850 hw2.0 (PCIe),
firmware WLAN.HMT.1.1.c7-00108, with Secure Boot on. The station is
single-link MLO to an eero mesh (5 GHz and 6 GHz BSSIDs).

- Before: every roam that was logged killed the link.
- After: forced roams in both directions (`wpa_cli -i <iface> roam <bssid>`)
  gave 0 `dp_tx` errors and 0 WARNINGs, and the gateway answered immediately.
- The deauth-then-reassociate path hasn't been reproduced on the patched
  driver yet.
- **7.0.0-48:** built with DKMS and MOK-signed on the same machine; the code
  is the -44 package's plus Ubuntu's own -48 `wmi.c`/`wmi.h` changes. It ran
  for 10 days and saw 2 natural roams, both with 0 `dp_tx` errors. No forced
  roam test was run on -48.
- **7.0.0-56:** built with DKMS and MOK-signed (the module carries the series'
  log string), booted with the patched module loaded and 0 `dp_tx` errors.
  Not yet roam-tested on -56.

Reports from other hardware and setups are welcome; please open an issue.

## Install

Requires `dkms`, `build-essential`, the matching `linux-headers-7.0.0-56-generic`,
and `mokutil` if Secure Boot is on.

1. **Secure Boot only, once:** enroll the DKMS signing key.
   `sudo mokutil --import /var/lib/shim-signed/mok/MOK.der`, reboot, and at the
   blue MokManager screen choose *Enroll MOK → Continue → Yes* and enter the
   password you set. Check with
   `mokutil --test-key /var/lib/shim-signed/mok/MOK.der`.
   An unsigned or wrongly-signed `ath12k` is rejected at boot, which leaves
   you without WiFi. The script refuses to run until the key is enrolled.
2. From a local session (WiFi drops for 10–30 s during the swap):
   `sudo ./install-and-test.sh`. Set `IFACE=` if auto-detection picks the
   wrong interface.

Confirm the patched driver is loaded:

```bash
modinfo -n ath12k          # expect …/updates/dkms/ath12k.ko.zst
[ "$(cat /sys/module/ath12k/srcversion)" = "$(modinfo -F srcversion ath12k)" ] && echo patched-driver-loaded
```

Expect kernel taint `O` (out-of-tree module) from now on.

## Kernel updates

`dkms.conf` pins `BUILD_EXCLUSIVE_KERNEL` to `7.0.0-56-generic` on purpose:
`dkms/` *is* Ubuntu's -56 ath12k source. On any other kernel DKMS skips the
build without an error and the stock driver loads (fail-open). That means
**after every new kernel you are back on the buggy driver until you re-port.**

1. **Check whether the new kernel `K` already has the fix:**
   ```bash
   zstdcat /lib/modules/$K/kernel/drivers/net/wireless/ath/ath12k/ath12k.ko.zst \
     | grep -ac "failed to get MLO peer map event"     # 1 = fixed, 0 = not
   ```
   That string is a log message added by the series. Don't grep for
   `host_alloc_ml_id`: it's a struct field, so it's absent from the binary
   even in the patched module.
2. **If not, re-port** (about 10 minutes):
   ```bash
   mkdir work && cd work
   apt download linux-source-7.0.0=<version matching K>   # e.g. 7.0.0-45.45; no install needed
   dpkg-deb -x linux-source-7.0.0_*_all.deb x
   tar xf x/usr/src/linux-source-7.0.0.tar.bz2 linux-source-7.0.0/drivers/net/wireless/ath
   cd linux-source-7.0.0 && git init -q && git add -A && git commit -qm base
   git am ../../patches/*.patch            # resolve any context conflicts
   ```
   Copy `drivers/net/wireless/ath/ath12k/` over `dkms/` (keep `dkms.conf`).
   Bump `PACKAGE_VERSION` and `BUILD_EXCLUSIVE_KERNEL` to the new kernel, then
   run `sudo ./install-and-test.sh` once booted into it. To prepare before
   rebooting, run `sudo dkms install ath12k-mlo-peerid/<ver> -k <K>`.
   **Quick check first:** diff the new kernel's stock ath12k against the one
   `dkms/` was built from. If none of the files the patches touch changed
   (`grep -h '^+++ ' patches/*.patch`), the patches will apply unchanged.
3. **Test:** `sudo wpa_cli -i <iface> roam <other-band BSSID>` and back; expect
   no `dp_tx: failed to find the peer` lines in `journalctl -k`.

## Retiring it

Upstream 469d7e6077c1 carries no `Cc: stable` tag, so it won't reach 7.0.y
stable by itself. The fix reaches Ubuntu in one of two ways:
- through an SRU, if one is accepted on LP#2170059;
- through the HWE kernel once Ubuntu 26.10's kernel (7.3, which contains it)
  reaches 26.04 as HWE, expected around 26.04.2. That route has not been
  confirmed by Canonical.

When the step-1 check reports `1`, remove the package:

```bash
sudo dkms remove ath12k-mlo-peerid/<ver> --all && sudo depmod -a
```

Then reboot, or run `sudo modprobe -r ath12k_wifi7 ath12k && sudo modprobe ath12k_wifi7`.
DKMS keeps the stock modules it displaced under
`/var/lib/dkms/ath12k-mlo-peerid/original_module/` and puts them back on removal.

## License

The driver source in `dkms/` and the patches in `patches/` come from the Linux
kernel and keep their SPDX headers: `BSD-3-Clause-Clear` for ath12k (the
modules declare `MODULE_LICENSE("Dual BSD/GPL")`). The license texts are in
[`LICENSES/`](LICENSES/), copied from the kernel tree. The packaging files
(`dkms.conf`, `install-and-test.sh`, this README) are under the same
BSD-3-Clause-Clear license.

All credit for the fix goes to Baochen Qiang and the ath12k maintainers.
