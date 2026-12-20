
#!/bin/sh
set -eu
umask 077

MODE=${1:---install-first-time}
N=aw1000_ultra_woobz_wrt_24_10_8
ZIP_NAME=aw1000_ultra_woobz_wrt_24_10_8_rc1_ota_fix1
URL=https://github.com/WoobZ-WRT/WoobZ-WRT-24.10.8/releases/download/v24.10.8-universal-rc1
ZIP_SHA=10b7358414f7cec42940f6e5ccf60cdbf2f963dde2ee39f6499995585f310297

fail() {
    echo "ERROR=$*"
    exit 1
}


# BEGIN WOOBZ AUTHENTICATION ADDITION

AUTH_URL=https://woobz-firmware-auth.nolattitudee.workers.dev
AUTH_TOKEN=${2:-}
AUTH_DOH=0

auth_validate_token() {
    if [ -z "$AUTH_TOKEN" ]; then
        echo
        printf 'Masukkan token pembelian: ' >&2

        IFS= read -r AUTH_TOKEN ||
            fail AUTHORIZATION_REQUIRED

        echo
    fi

    [ "${#AUTH_TOKEN}" -eq 43 ] ||
        fail AUTHORIZATION_REQUIRED

    case "$AUTH_TOKEN" in
        *[!A-Za-z0-9_-]*)
            fail INVALID_AUTHORIZATION_FORMAT
            ;;
    esac
}

auth_curl() {
    if [ "$AUTH_DOH" = 1 ]; then
        curl -q -4 \
            --doh-url https://dns.google/dns-query \
            "$@"
    else
        curl -q -4 "$@"
    fi
}

auth_check_connection() {
    echo CHECKING_AUTH_SERVER

    if AUTH_HEALTH=$(auth_curl -fsS \
        --connect-timeout 8 \
        --max-time 15 \
        "$AUTH_URL/health")
    then
        AUTH_DOH=0
    else
        echo AUTH_DNS_FALLBACK=DOH
        AUTH_DOH=1

        AUTH_HEALTH=$(auth_curl -fsS \
            --connect-timeout 8 \
            --max-time 20 \
            "$AUTH_URL/health") ||
            fail AUTH_SERVER_UNREACHABLE
    fi

    case "$AUTH_HEALTH" in
        *'"ready":true'*) ;;
        *) fail AUTH_SERVER_NOT_READY ;;
    esac

    case "$AUTH_HEALTH" in
        *'"firmware":"rc1"'*) ;;
        *) fail AUTH_SERVER_FIRMWARE_MISMATCH ;;
    esac

    echo AUTH_SERVER_CONNECTION=PASS
}

auth_download_firmware() {
    echo VERIFYING_BUYER_AUTHORIZATION

    if ! AUTH_HTTP=$(
        printf 'header = "Authorization: Bearer %s"\n' \
            "$AUTH_TOKEN" |
        auth_curl \
            --config - \
            --show-error \
            --progress-bar \
            --connect-timeout 15 \
            --max-time 900 \
            -X POST \
            -H "X-WoobZ-Install-Mode: $MODE" \
            -D "$D/rc1-response.headers" \
            -o "$ZIP_NAME.zip" \
            -w '%{http_code}' \
            "$AUTH_URL/v1/rc1-ota/download"
    ); then
        unset AUTH_TOKEN
        fail AUTHORIZED_DOWNLOAD_CONNECTION_FAILED
    fi

    unset AUTH_TOKEN

    case "$AUTH_HTTP" in
        200)
            echo BUYER_AUTHORIZATION=PASS

            if [ "$MODE" = --install-first-time ]; then
                OTA_TOKEN=$(awk '
                    tolower($1)=="x-woobz-ota-token:" {
                        sub(/\r$/, "", $2)
                        print $2
                    }
                ' "$D/rc1-response.headers")

                [ "${#OTA_TOKEN}" -eq 43 ] ||
                    fail OTA_GRANT_MISSING

                case "$OTA_TOKEN" in
                    *[!A-Za-z0-9_-]*)
                        fail INVALID_OTA_GRANT
                        ;;
                esac

                echo OTA_GRANT_RECEIVED=YES
            fi

            rm -f "$D/rc1-response.headers"
            ;;
        401|403)
            fail BUYER_AUTHORIZATION_DENIED
            ;;
        *)
            fail "AUTH_SERVER_HTTP_$AUTH_HTTP"
            ;;
    esac
}

# END WOOBZ AUTHENTICATION ADDITION

case "$MODE" in
    --check|--install-first-time) ;;
    *) fail INVALID_MODE ;;
esac

[ "$(id -u)" = 0 ] || fail ROOT_REQUIRED

tr '\000' '\n' </proc/device-tree/compatible |
    grep -qx telstra,meteor2 ||
    fail UNSUPPORTED_DEVICE

for C in ln curl unzip gzip sha256sum hexdump dd awk sed grep cut wc sync df mktemp cat chmod mkdir rmdir rm mv touch tr id reboot; do
    command -v "$C" >/dev/null 2>&1 ||
        fail "MISSING_COMMAND=$C"
done

auth_validate_token
auth_check_connection

L=/tmp/woobz-installer.lock
mkdir "$L" || fail INSTALLER_ALREADY_RUNNING

D=
RO_DEV=
BD=
M=
OWN_MOUNT=0
MOUNT_DIR=
UD_RESTORE=0
UD_BD=
UD_HELPER_DIR=
UD=/dev/mmcblk0p50
US=/sys/class/block/mmcblk0p50

cleanup() {
    if [ -n "$RO_DEV" ]; then
        "$BD" --setro "$RO_DEV" || true
    fi
    cd /
    if [ -n "$D" ]; then
        rm -rf "$D"
    fi
    if [ "$OWN_MOUNT" = 1 ]; then
        if umount "$MOUNT_DIR"; then
            OWN_MOUNT=0
        else
            echo STORAGE_UNMOUNT_WARNING
        fi
    fi
    if [ "$OWN_MOUNT" = 0 ] && [ -n "$MOUNT_DIR" ]; then
        rmdir "$MOUNT_DIR" 2>/dev/null || true
    fi
    if [ "$UD_RESTORE" = 1 ]; then
        if [ "$OWN_MOUNT" = 0 ]; then
            if "$UD_BD" --setro "$UD" &&
                [ "$(cat "$US/ro")" = 1 ]; then
                UD_RESTORE=0
                echo USERDATA_PROTECTION_RESTORED=YES
            else
                echo ERROR=USERDATA_PROTECTION_RESTORE_FAILED
                return 1
            fi
        else
            echo ERROR=USERDATA_STILL_MOUNTED
            return 1
        fi
    fi
    if [ -n "$UD_HELPER_DIR" ]; then
        rm -rf "$UD_HELPER_DIR"
    fi
    rmdir "$L" 2>/dev/null || true
    [ "$OWN_MOUNT" = 0 ]
}

trap cleanup EXIT
trap 'exit 1' HUP INT TERM


UD=/dev/mmcblk0p50
US=/sys/class/block/mmcblk0p50

[ -b "$UD" ] || fail USERDATA_DEVICE_MISSING

grep -qx 'PARTNAME=user_data' "$US/uevent" ||
    fail INVALID_USERDATA_PARTITION

MM=$(cat "$US/dev")

M=$(awk -v dev="$MM" '
    $3==dev && $4=="/" &&
    $0 ~ / - ext4 / &&
    $6 ~ /(^|,)rw(,|$)/ {
        print $5
        exit
    }
' /proc/self/mountinfo)

if [ -z "$M" ]; then
    if awk -v dev="$MM" '
        $3==dev { found=1 }
        END { exit !found }
    ' /proc/self/mountinfo; then

        ACTIVE_OVERLAY_SLOT=
        ACTIVE_OVERLAY_ROOT=

        for ARG in $(cat /proc/cmdline); do
            case "$ARG" in
                bootslot=*) ACTIVE_OVERLAY_SLOT=${ARG#bootslot=} ;;
                root=*) ACTIVE_OVERLAY_ROOT=${ARG#root=} ;;
            esac
        done

        case "$ACTIVE_OVERLAY_SLOT:$ACTIVE_OVERLAY_ROOT" in
            a:/dev/mmcblk0p28|b:/dev/mmcblk0p41) ;;
            *) fail INVALID_ACTIVE_OVERLAY_SLOT ;;
        esac

        EXPECTED_OVERLAY="/woobz-slot-$ACTIVE_OVERLAY_SLOT-release1"

        awk -v dev="$MM" -v root="$EXPECTED_OVERLAY" '
            $3==dev {
                total++
                if ($4==root &&
                    $5=="/overlay" &&
                    $6 ~ /(^|,)rw(,|$)/ &&
                    $0 ~ / - ext4 \/dev\/mmcblk0p50 rw(,|$)/) {
                    valid++
                }
            }
            END { exit !(total==1 && valid==1) }
        ' /proc/self/mountinfo ||
            fail USERDATA_ALREADY_MOUNTED_UNSUPPORTED

        [ "$(cat "$US/ro")" = 0 ] ||
            fail ACTIVE_USERDATA_NOT_WRITABLE

        echo "ACTIVE_OVERLAY_SLOT=$ACTIVE_OVERLAY_SLOT"
        echo ACTIVE_OVERLAY_LAYOUT=PASS
    fi

    for C in mount umount blkid; do
        command -v "$C" >/dev/null 2>&1 ||
            fail "MISSING_COMMAND=$C"
    done

    blkid "$UD" | grep -q 'TYPE="ext4"' ||
        fail USERDATA_FILESYSTEM_UNSUPPORTED

    [ "$(cat /sys/class/block/mmcblk0/ro)" = 0 ] ||
        fail EMMC_READONLY

    case "$(cat "$US/ro")" in
        0) ;;
        1)
            if command -v blockdev >/dev/null 2>&1 &&
                [ "$(blockdev --getro "$UD" 2>/dev/null)" = 1 ]; then
                UD_BD=$(command -v blockdev)
            else
                UD_HELPER_DIR=$(mktemp -d /tmp/woobz-blockdev.XXXXXX)
                UD_BD="$UD_HELPER_DIR/blockdev"

                curl -fL --retry 3                     "https://github.com/WoobZ-WRT/WoobZ-WRT-24.10.8/releases/download/v24.10.8-universal-rc1/woobz-blockdev-arm64"                     -o "$UD_BD"

                echo "8946c279d81baed88d1b0d804a867e67851b0df4228488b916145fb074871cb7  $UD_BD" |
                    sha256sum -c -

                chmod 700 "$UD_BD"
            fi

            [ "$("$UD_BD" --getro "$UD")" = 1 ] ||
                fail USERDATA_BLOCKDEV_CHECK_FAILED

            UD_RESTORE=1

            "$UD_BD" --setrw "$UD" ||
                fail USERDATA_UNLOCK_FAILED

            [ "$(cat "$US/ro")" = 0 ] ||
                fail USERDATA_UNLOCK_VERIFY_FAILED

            echo USERDATA_UNLOCK=PASS
            ;;
        *) fail INVALID_USERDATA_RO_STATE ;;
    esac

    MOUNT_DIR=$(mktemp -d /tmp/woobz-userdata.XXXXXX)

    mount -t ext4 -o rw,noatime "$UD" "$MOUNT_DIR" ||
        fail USERDATA_MOUNT_FAILED

    OWN_MOUNT=1
    M="$MOUNT_DIR"
fi

case "$M" in
    /|*\\*) fail INVALID_STORAGE_MOUNT ;;
    /*) ;;
    *) fail INVALID_STORAGE_MOUNT ;;
esac

awk -v dev="$MM" -v mp="$M" '
    $3==dev && $4=="/" && $5==mp &&
    $0 ~ / - ext4 / &&
    $6 ~ /(^|,)rw(,|$)/ { found=1 }
    END { exit !found }
' /proc/self/mountinfo ||
    fail USERDATA_MOUNT_VERIFY_FAILED

[ -d "$M" ] || fail STORAGE_DIRECTORY_MISSING
[ -w "$M" ] || fail STORAGE_NOT_WRITABLE

FREE=$(df -Pk "$M" | awk 'NR==2 {print $4}')

case "$FREE" in
    ''|*[!0-9]*) fail STORAGE_CHECK_FAILED ;;
esac

[ "$FREE" -ge 524288 ] ||
    fail INSUFFICIENT_STORAGE_512M_REQUIRED

echo "STORAGE_PATH=$M"
echo "AVAILABLE_STORAGE_KB=$FREE"
echo STORAGE_CHECK=PASS

D=$(mktemp -d "$M/.woobz-install.XXXXXX")
cd "$D"

echo "================================"
echo "WoobZ-WRT 24.10.8 Installer"
echo "================================"

echo DOWNLOADING_FIRMWARE
auth_download_firmware

echo "$ZIP_SHA  $ZIP_NAME.zip" | sha256sum -c -
unzip -q "$ZIP_NAME.zip"
rm "$ZIP_NAME.zip"

echo VERIFYING_PACKAGE
sha256sum -c PACKAGE-SHA256SUMS
sha256sum -c BLOCKDEV-SHA256SUMS

cp detect-slot.sh detect-slot-compatible.sh

sh -n detect-slot-compatible.sh ||
    fail SLOT_CHECK_SYNTAX_FAILED

P=$(sh detect-slot-compatible.sh) ||
    fail DEVICE_SLOT_DETECTION_FAILED

echo "$P"

A=$(echo "$P" | sed -n 's/^ACTIVE_SLOT=//p')

case "$A" in
    a)
        TARGET=b
        BOOT=/dev/mmcblk0p39
        SYSTEM=/dev/mmcblk0p41
        ;;
    b)
        TARGET=a
        BOOT=/dev/mmcblk0p26
        SYSTEM=/dev/mmcblk0p28
        ;;
    *) fail UNKNOWN_SLOT ;;
esac

sh check-target.sh

echo DEVICE_SLOT_DETECTION=PASS

BD="$D/woobz-blockdev-arm64"
chmod 700 "$BD"

read_bootctrl() {
    hexdump -v -s 2048 -n 16 \
        -e '1/1 "%02x"' /dev/mmcblk0p1
}

B=$(read_bootctrl)

[ "${#B}" = 32 ] || fail INVALID_BOOTCTRL

case "$B" in
    *[!0-9a-f]*) fail INVALID_BOOTCTRL_HEX ;;
esac

case "$B" in
    00414230*) ;;
    *) fail INVALID_BOOTCTRL_MAGIC ;;
esac

SA=$(echo "$B" | cut -c17-24)
SB=$(echo "$B" | cut -c25-32)

validate_record() {
    case "$1" in
        0[0-9a-f]0[0-7]0[01]??) ;;
        *) fail INVALID_SLOT_RECORD ;;
    esac
}

validate_record "$SA"
validate_record "$SB"

case "$A" in
    a) REC="$SA" ;;
    b) REC="$SB" ;;
esac

case "$REC" in
    0[1-9a-f]0[0-7]01??) ;;
    *) fail RECOVERY_SLOT_NOT_CONFIRMED ;;
esac

REC_TRIES=$(echo "$REC" | cut -c3-4)
REC_RESERVED=$(echo "$REC" | cut -c7-8)

REC_NEW="0e${REC_TRIES}01${REC_RESERVED}"
TRIAL_NEW=0f030000
HEADER=$(echo "$B" | cut -c1-16)

case "$A" in
    a) RECORDS="${REC_NEW}${TRIAL_NEW}" ;;
    b) RECORDS="${TRIAL_NEW}${REC_NEW}" ;;
esac

T="${HEADER}${RECORDS}"

echo "CURRENT_BOOTCTRL=$B"
echo "PLANNED_BOOTCTRL=$T"
echo RECOVERY_BOOTCTRL=PASS

hex_to_binary() {
    HEX=$1
    while [ -n "$HEX" ]; do
        BYTE=$(printf '%s' "$HEX" | cut -c1-2)
        OCT=$(printf '%03o' "$((0x$BYTE))")
        printf "\\$OCT"
        HEX=$(printf '%s' "$HEX" | cut -c3-)
    done
}

hex_to_binary "$RECORDS" > "$D/bootctrl.new"

[ "$(wc -c < "$D/bootctrl.new")" -eq 8 ] ||
    fail BOOTCTRL_SIZE_MISMATCH

[ "$(hexdump -v -e '1/1 "%02x"' "$D/bootctrl.new")" = "$RECORDS" ] ||
    fail BOOTCTRL_ENCODING_FAILED

echo BOOTCTRL_ENCODING=PASS

DRESET="$M/woobz-slot-$TARGET-release1"

check_reset_path() {
    [ ! -L "$DRESET" ] || fail INVALID_OVERLAY_PATH
    if [ -e "$DRESET" ]; then
        [ -d "$DRESET" ] || fail INVALID_OVERLAY_DIRECTORY
        for F in upper work .woobz-reset-pending; do
            [ ! -L "$DRESET/$F" ] ||
                fail INVALID_OVERLAY_ENTRY
        done
    fi
}

check_reset_path

for DEV in "$SYSTEM" "$BOOT" /dev/mmcblk0p1; do
    R=$("$BD" --getro "$DEV")
    case "$R" in
        0|1) ;;
        *) fail BLOCKDEV_CHECK_FAILED ;;
    esac
    echo "BLOCKDEV_CHECK=$DEV:PASS"
done

echo BLOCKDEV_READY=PASS

echo PREPARING_IMAGES

for K in boot system; do
    I="${N}_${K}.img"

    case "$K" in
        boot)
            SZ=33554432
            SUM=BOOT-SHA256SUMS
            ;;
        system)
            SZ=268435456
            SUM=SYSTEM-SHA256SUMS
            ;;
    esac

    gzip -dc "$I.gz" > "$I.tmp"

    [ "$(wc -c < "$I.tmp")" -eq "$SZ" ] ||
        fail IMAGE_SIZE_MISMATCH

    H=$(sha256sum "$I.tmp" | cut -d' ' -f1)
    E=$(cut -d' ' -f1 "$SUM")

    [ "$H" = "$E" ] || fail IMAGE_SHA256_MISMATCH

    mv "$I.tmp" "$I"
    rm "$I.gz"

    echo "IMAGE=$K SIZE=$SZ VERIFIED=YES"
done

echo FIRMWARE_SHA256=PASS
echo PREFLIGHT=PASS

if [ "$MODE" = --check ]; then
    cleanup || fail STORAGE_CLEANUP_FAILED
    trap - EXIT HUP INT TERM
    echo SSH_INSTALLER_CHECK=PASS
    echo FLASH=NO
    echo REBOOT=NO
    exit 0
fi

verify_slot() {
    Q=$(sh detect-slot-compatible.sh) ||
        fail DEVICE_SLOT_RECHECK_FAILED
    [ "$Q" = "$P" ] || fail SLOT_STATE_CHANGED
    sh check-target.sh
    [ "$(read_bootctrl)" = "$B" ] ||
        fail BOOTCTRL_CHANGED
}

unlock_device() {
    DEV=$1
    R=$("$BD" --getro "$DEV")

    case "$R" in
        1) RO_DEV="$DEV" ;;
        0) RO_DEV= ;;
        *) fail INVALID_READONLY_STATE ;;
    esac

    "$BD" --setrw "$DEV"
    [ "$("$BD" --getro "$DEV")" = 0 ] ||
        fail BLOCKDEV_UNLOCK_FAILED
}

restore_device() {
    if [ -n "$RO_DEV" ]; then
        "$BD" --setro "$RO_DEV"
        [ "$("$BD" --getro "$RO_DEV")" = 1 ] ||
            fail BLOCKDEV_RESTORE_FAILED
        RO_DEV=
    fi
}

for DEV in "$SYSTEM" "$BOOT" /dev/mmcblk0p1; do
    verify_slot
    unlock_device "$DEV"
    restore_device
    echo "BLOCKDEV_PREFLIGHT=$DEV:PASS"
done

write_partition() {
    WP_DEV=$1
    WP_IMG=$2

    verify_slot
    [ -b "$WP_DEV" ] || fail INVALID_TARGET

    WP_HASH=$(sha256sum "$WP_IMG" | cut -d' ' -f1)

    echo "FLASHING=$WP_DEV"

    unlock_device "$WP_DEV"
    cat "$WP_IMG" > "$WP_DEV"
    sync
    restore_device

    WP_VERIFY=$(sha256sum "$WP_DEV" | cut -d' ' -f1)

    [ "$WP_VERIFY" = "$WP_HASH" ] ||
        fail FLASH_SHA256_MISMATCH

    echo "VERIFIED=$WP_DEV"
}

write_partition "$SYSTEM" "${N}_system.img"
write_partition "$BOOT" "${N}_boot.img"

echo FLASHING=PASS
echo FLASH_VERIFY=PASS

verify_slot
check_reset_path

NEXT=$(mktemp -d "$M/.woobz-rc1-overlay.XXXXXX")

mkdir -p \
    "$NEXT/upper/usr/libexec/woobz/rc2" \
    "$NEXT/upper/etc/init.d" \
    "$NEXT/upper/etc/rc.d" \
    "$NEXT/work"

chmod 755 \
    "$NEXT" \
    "$NEXT/upper" \
    "$NEXT/work" \
    "$NEXT/upper/usr" \
    "$NEXT/upper/usr/libexec" \
    "$NEXT/upper/usr/libexec/woobz" \
    "$NEXT/upper/etc" \
    "$NEXT/upper/etc/init.d" \
    "$NEXT/upper/etc/rc.d"

R="$NEXT/upper/usr/libexec/woobz/rc2"

chmod 700 "$R"

printf '%s' "$OTA_TOKEN" > "$R/rc2-token"

printf '%s\n' RC2_SAME_SLOT_AUTHORIZED \
    > "$R/rc2-arm"

chmod 600 "$R/rc2-token" "$R/rc2-arm"

unset OTA_TOKEN

cat > "$NEXT/upper/etc/init.d/woobz-ota-state" <<'INIT'
#!/bin/sh /etc/rc.common

START=11

start() {
    [ "$(cat /etc/woobz/ota/build)" = 1500 ] ||
        return 0

    umask 077

    D=/tmp/woobz-ota-state

    [ ! -L "$D" ] || return 1

    mkdir -p "$D" || return 1

    chmod 700 "$D" || return 1

    [ ! -L "$D/state" ] || return 1

    if [ ! -e "$D/state" ]; then
        echo IDLE > "$D/state"
    fi
}
INIT

chmod 755 "$NEXT/upper/etc/init.d/woobz-ota-state"

ln -s ../init.d/woobz-ota-state \
    "$NEXT/upper/etc/rc.d/S11woobz-ota-state"

sh -n "$NEXT/upper/etc/init.d/woobz-ota-state"

check_reset_path

verify_slot

sync

PREVIOUS=

if [ -e "$DRESET" ]; then
    PREVIOUS=$(mktemp -d \
        "$M/.woobz-previous-slot-$TARGET.XXXXXX")

    rmdir "$PREVIOUS"

    mv "$DRESET" "$PREVIOUS" ||
        fail PREVIOUS_OVERLAY_BACKUP_FAILED

    chmod 700 "$PREVIOUS"
fi

if ! mv "$NEXT" "$DRESET"; then
    if [ -n "$PREVIOUS" ]; then
        mv "$PREVIOUS" "$DRESET" || true
    fi

    fail OTA_OVERLAY_PROVISION_FAILED
fi

test ! -e "$DRESET/.woobz-reset-pending" ||
    fail UNEXPECTED_RESET_MARKER

test "$(wc -c < "$DRESET/upper/usr/libexec/woobz/rc2/rc2-token")" \
    = 43

sync

echo OTA_TOKEN_PROVISIONED=YES
echo OTA_BOOT_STATE_SERVICE=YES
echo TARGET_OVERLAY_PREPARED=YES

echo CLEAN_INSTALL_PREPARED=YES

verify_slot
unlock_device /dev/mmcblk0p1

[ "$(read_bootctrl)" = "$B" ] ||
    fail BOOTCTRL_CHANGED

dd if="$D/bootctrl.new" \
    of=/dev/mmcblk0p1 \
    bs=1 seek=2056 count=8 \
    conv=notrunc

sync
restore_device

[ "$(read_bootctrl)" = "$T" ] ||
    fail BOOTCTRL_VERIFY_FAILED

"$BD" --setro /dev/mmcblk0p1

[ "$("$BD" --getro /dev/mmcblk0p1)" = 1 ] ||
    fail BOOTCTRL_PROTECTION_FAILED

echo BOOTCTRL_PROTECTION=PASS

[ "$(read_bootctrl)" = "$T" ] ||
    fail FINAL_BOOTCTRL_VERIFY_FAILED

echo "================================"
echo INSTALLATION=PASS
echo TRIAL_BOOT=PREPARED
echo "TARGET_SLOT=$TARGET"
echo "RECOVERY_SLOT=$A"
echo RECOVERY_SLOT_PRESERVED=YES
echo SIGNATURE_PRESERVED=YES
echo AUTO_REBOOT=YES
echo "================================"

cleanup || fail STORAGE_CLEANUP_FAILED
trap - EXIT HUP INT TERM

sync
reboot
