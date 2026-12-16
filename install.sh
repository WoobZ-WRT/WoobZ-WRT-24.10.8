#!/usr/bin/env bash
set -euo pipefail
R=${1:-192.168.2.1}
MODE=${2:---check}
case "$MODE" in --check|--install-first-time) ;; *) exit 1;; esac
for C in curl python ssh sha256sum gzip; do command -v "$C" >/dev/null || { echo "MISSING_DEPENDENCY=$C"; exit 1; }; done
D=$(mktemp -d)
SOCK=$D/ssh.sock
cleanup(){ ssh -S "$SOCK" -O exit "root@$R" >/dev/null 2>&1 || true; rm -rf "$D"; }
trap cleanup EXIT
cd "$D"
N=aw1000_ultra_woobz_wrt_24_10_8.zip
URL=https://github.com/WoobZ-WRT/WoobZ-WRT-24.10.8/releases/download/v24.10.8
echo DOWNLOADING_FIRMWARE
curl --fail --location --retry 3 "$URL/$N" -o "$N"
echo "4eeca013d797ee41d827724a6885bd7efbb1ed6b5cdb559eabe4833623a53bb0  $N" | sha256sum -c -
python -m zipfile -e "$N" .
echo FIRMWARE_VERIFIED=YES
REAL_SSH=$(command -v ssh)
export REAL_SSH SOCK
ssh -M -S "$SOCK" -fN -o ControlPersist=600 -o ConnectTimeout=8 "root@$R"
mkdir "$D/bin"
printf "%s\n" "#!/usr/bin/env bash" "exec \"\$REAL_SSH\" -S \"\$SOCK\" \"\$@\"" > "$D/bin/ssh"
chmod 700 "$D/bin/ssh"
export PATH="$D/bin:$PATH"
export WOOBZ_HOSTNAME="$R"
bash install-universal.sh "$R" "$MODE"
