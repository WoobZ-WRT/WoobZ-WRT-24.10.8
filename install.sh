#!/bin/sh
set -eu
umask 077
[ "$(id -u)" = 0 ] || exit 1
tr "\000" "\n" </proc/device-tree/compatible | grep -qx telstra,meteor2
case " $(cat /proc/cmdline) " in *" bootslot=b "*) ;; *) echo UNSUPPORTED_SOURCE_FIRMWARE; exit 1;; esac
M=$(awk '$4=="/" && $0 ~ / - ext4 \/dev\/mmcblk0p50 / && $5=="/overlay" {print $5; exit}' /proc/self/mountinfo)
[ "$M" = /overlay ] || exit 1
D=$(mktemp -d "$M/.woobz-install.XXXXXX")
trap 'rm -rf "$D"' EXIT
cd "$D"
N=aw1000_ultra_woobz_wrt_24_10_8.zip
echo DOWNLOADING_FIRMWARE
curl -fL --retry 3 "https://github.com/WoobZ-WRT/WoobZ-WRT-24.10.8/releases/download/v24.10.8/$N" -o "$N"
echo "4eeca013d797ee41d827724a6885bd7efbb1ed6b5cdb559eabe4833623a53bb0  $N" | sha256sum -c -
unzip -q "$N"
rm "$N"
sha256sum -c PACKAGE-SHA256SUMS
sha256sum -c BLOCKDEV-SHA256SUMS
sh detect-slot.sh
sh check-target.sh
echo SSH_INSTALLER_CHECK=PASS
echo FLASH=NO
