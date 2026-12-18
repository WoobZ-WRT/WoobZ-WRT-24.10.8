#!/bin/sh
set -eu
umask 077

VERSION=1.0.0-rc2
M=/dev/mmcblk0p1
LOCK=/tmp/woobz-slot-manager.lock

fail() {
    echo "ERROR=$1" >&2
    exit 1
}

plan_bootctrl() {
    B="$1"
    ACTIVE="$2"

    [ "${#B}" -eq 32 ] ||
        fail INVALID_BOOTCTRL_LENGTH

    case "$B" in
        *[!0-9a-f]*) fail INVALID_BOOTCTRL_HEX ;;
        0041423000000000*) ;;
        *) fail INVALID_BOOTCTRL_MAGIC ;;
    esac

    HEADER=$(printf '%s' "$B" | cut -c1-16)
    A=$(printf '%s' "$B" | cut -c17-24)
    C=$(printf '%s' "$B" | cut -c25-32)

    for R in "$A" "$C"; do
        case "$R" in
            0[0-9a-f]0[0-7]0[01]??) ;;
            *) fail INVALID_SLOT_RECORD ;;
        esac
    done

    case "$ACTIVE" in
        a) CURRENT="$A"; TARGET="$C" ;;
        b) CURRENT="$C"; TARGET="$A" ;;
        *) fail INVALID_ACTIVE_SLOT ;;
    esac

    AP=$(printf '%s' "$CURRENT" | cut -c1-2)
    AS=$(printf '%s' "$CURRENT" | cut -c5-6)
    TP=$(printf '%s' "$TARGET" | cut -c1-2)
    TS=$(printf '%s' "$TARGET" | cut -c5-6)

    [ "$AP" != 00 ] && [ "$AS" = 01 ] ||
        fail ACTIVE_SLOT_NOT_CONFIRMED

    [ "$TP" != 00 ] && [ "$TS" = 01 ] ||
        fail TARGET_SLOT_NOT_CONFIRMED

    [ "$((0x$AP))" -gt "$((0x$TP))" ] ||
        fail PENDING_OR_AMBIGUOUS_BOOT

    CURRENT="0e$(printf '%s' "$CURRENT" | cut -c3-8)"
    TARGET="0f$(printf '%s' "$TARGET" | cut -c3-8)"

    case "$ACTIVE" in
        a) printf '%s%s%s\n' "$HEADER" "$CURRENT" "$TARGET" ;;
        b) printf '%s%s%s\n' "$HEADER" "$TARGET" "$CURRENT" ;;
    esac
}

read_bootctrl() {
    hexdump -v -s 2048 -n 16 \
        -e '1/1 "%02x"' "$M"
}

hex_to_binary() {
    HEX="$1"

    while [ -n "$HEX" ]; do
        BYTE=$(printf '%s' "$HEX" | cut -c1-2)
        OCT=$(printf '%03o' "$((0x$BYTE))")
        printf "\\$OCT"
        HEX=$(printf '%s' "$HEX" | cut -c3-)
    done
}

check_partition() {
    N="$1"
    NAME="$2"
    SIZE="$3"

    P="/sys/class/block/mmcblk0p$N"

    [ -b "/dev/mmcblk0p$N" ] ||
        fail "PARTITION_${N}_NOT_FOUND"

    grep -qx "PARTNAME=$NAME" "$P/uevent" ||
        fail "PARTITION_${N}_LABEL_MISMATCH"

    [ "$(cat "$P/size")" = "$SIZE" ] ||
        fail "PARTITION_${N}_SIZE_MISMATCH"
}

detect_slot() {
    SLOT=
    ROOTFS=
    NS=0
    NR=0

    for ARG in $(cat /proc/cmdline); do
        case "$ARG" in
            bootslot=*)
                SLOT="${ARG#bootslot=}"
                NS=$((NS + 1))
                ;;
            root=*)
                ROOTFS="${ARG#root=}"
                NR=$((NR + 1))
                ;;
        esac
    done

    [ "$NS" -eq 1 ] && [ "$NR" -eq 1 ] ||
        fail AMBIGUOUS_CMDLINE

    case "$SLOT:$ROOTFS" in
        a:/dev/mmcblk0p28)
            NEXT=b
            TARGET_BOOT=/dev/mmcblk0p39
            TARGET_ROOT=/dev/mmcblk0p41
            ;;
        b:/dev/mmcblk0p41)
            NEXT=a
            TARGET_BOOT=/dev/mmcblk0p26
            TARGET_ROOT=/dev/mmcblk0p28
            ;;
        *)
            fail UNSUPPORTED_SLOT_LAYOUT
            ;;
    esac
}


get_ro() {
    VALUE=$(cat /sys/class/block/mmcblk0p1/ro) ||
        return 1

    case "$VALUE" in
        0|1) ;;
        *) return 1 ;;
    esac

    if command -v blockdev >/dev/null 2>&1; then
        ACTUAL=$(blockdev --getro "$M") ||
            return 1
        [ "$VALUE" = "$ACTUAL" ] ||
            return 1
    fi

    printf '%s\n' "$VALUE"
}

set_rw() {
    STATE=$(get_ro) || return 1

    [ "$STATE" = 0 ] && return 0

    command -v blockdev >/dev/null 2>&1 ||
        return 1

    blockdev --setrw "$M" || return 1
    [ "$(get_ro)" = 0 ]
}

set_ro() {
    STATE=$(get_ro) || return 1

    [ "$STATE" = 1 ] && return 0

    command -v blockdev >/dev/null 2>&1 ||
        return 1

    blockdev --setro "$M" || return 1
    [ "$(get_ro)" = 1 ]
}

check_device() {
    [ "$(id -u)" = 0 ] ||
        fail ROOT_REQUIRED

    for CMD in hexdump dd sync; do
        command -v "$CMD" >/dev/null 2>&1 ||
            fail "MISSING_$CMD"
    done

    [ -r /proc/device-tree/compatible ] ||
        fail DEVICE_TREE_NOT_FOUND

    tr '\000' '\n' < /proc/device-tree/compatible |
        grep -qx 'telstra,meteor2' ||
        fail UNSUPPORTED_DEVICE

    check_partition 1 misc 1024

    RO_STATE=$(get_ro) ||
        fail INVALID_PROTECTION_STATE

    if [ "$RO_STATE" = 1 ]; then
        command -v blockdev >/dev/null 2>&1 ||
            fail BLOCKDEV_REQUIRED_FOR_READONLY_MISC
    fi

    check_partition 26 boot_a 65536
    check_partition 27 rootfs_sig_a 1024
    check_partition 28 rootfs_a 524288
    check_partition 39 boot_b 65536
    check_partition 40 rootfs_sig_b 1024
    check_partition 41 rootfs_b 524288

    detect_slot

    [ "$(hexdump -v -n 8 -e '1/1 "%02x"' "$TARGET_BOOT")" = \
        414e44524f494421 ] ||
        fail INVALID_TARGET_BOOT_HEADER

    [ "$(hexdump -v -n 4 -e '1/1 "%02x"' "$TARGET_ROOT")" = \
        68737173 ] ||
        fail INVALID_TARGET_ROOTFS_HEADER

    OLD=$(read_bootctrl)
    NEW=$(plan_bootctrl "$OLD" "$SLOT") ||
        fail UNSAFE_BOOTCTRL_STATE
}

banner() {
    echo "================================"
    echo "          Slot Manager"
    echo "       WoobZ-WRT Official"
    echo "       Version $VERSION"
    echo "================================"
}

show_status() {
    check_device

    banner
    echo "DEVICE=AW1000_ULTRA"
    echo "ACTIVE_SLOT=$SLOT"
    echo "TARGET_SLOT=$NEXT"
    echo "ACTIVE_ROOTFS=$ROOTFS"
    echo "TARGET_BOOT=$TARGET_BOOT"
    echo "TARGET_ROOTFS=$TARGET_ROOT"
    echo "BOOTCTRL=$OLD"
    echo "PLANNED_BOOTCTRL=$NEW"
    echo "BOOT_MODE=PERMANENT"
    echo "SWITCH_READY=YES"
    echo "BOOTCTRL_CHANGED=NO"
    echo "FLASH=NO"
    echo "REBOOT=NO"
}

cleanup() {
    RC=$?
    trap - EXIT HUP INT TERM
    set +e

    if [ "$DIRTY" = 1 ] && [ "$COMMITTED" = 0 ]; then
        if set_rw &&
            dd if="$BACKUP" of="$M" \
                bs=1 skip=8 seek=2056 count=8 \
                conv=notrunc 2>/dev/null &&
            sync &&
            [ "$(read_bootctrl)" = "$OLD" ]; then
            echo ROLLBACK=PASS
        else
            echo ROLLBACK=FAILED >&2
            RC=1
        fi
    fi

    if [ "$ORIGINAL_RO" = 1 ]; then
        if set_ro &&
            [ "$(get_ro)" = 1 ]; then
            :
        else
            echo BOOTCTRL_PROTECTION=FAILED >&2
            RC=1
        fi
    fi

    [ -z "$WORK" ] || rm -rf "$WORK"
    rmdir "$LOCK" 2>/dev/null
    exit "$RC"
}

switch_slot() {
    [ "$(id -u)" = 0 ] ||
        fail ROOT_REQUIRED

    mkdir "$LOCK" 2>/dev/null ||
        fail SLOT_MANAGER_ALREADY_RUNNING

    DIRTY=0
    COMMITTED=0
    ORIGINAL_RO=
    BACKUP=
    WORK=

    trap cleanup EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM

    check_device
    banner

    echo "ACTIVE_SLOT=$SLOT"
    echo "TARGET_SLOT=$NEXT"
    echo "BOOT_MODE=PERMANENT"
    echo "PREFLIGHT=PASS"

    ORIGINAL_RO=$(get_ro)

    case "$ORIGINAL_RO" in
        0|1) ;;
        *) fail INVALID_PROTECTION_STATE ;;
    esac

    [ "$(cat /sys/class/block/mmcblk0p1/ro)" = \
        "$ORIGINAL_RO" ] ||
        fail PROTECTION_STATE_MISMATCH

    WORK=$(mktemp -d /tmp/woobz-slot.XXXXXX)

    mkdir -p /root/slot-manager-backups

    BACKUP=$(mktemp \
        /root/slot-manager-backups/bootctrl.XXXXXX)

    dd if="$M" of="$BACKUP" \
        bs=1 skip=2048 count=16 2>/dev/null

    [ "$(wc -c < "$BACKUP")" -eq 16 ] ||
        fail BACKUP_SIZE_MISMATCH

    [ "$(hexdump -v -e '1/1 "%02x"' "$BACKUP")" = \
        "$OLD" ] ||
        fail BACKUP_VERIFY_FAILED

    sync

    echo "BACKUP=$BACKUP"
    echo BACKUP_VERIFY=PASS

    RECORDS=$(printf '%s' "$NEW" | cut -c17-32)

    hex_to_binary "$RECORDS" > "$WORK/bootctrl.new"

    [ "$(wc -c < "$WORK/bootctrl.new")" -eq 8 ] ||
        fail ENCODING_SIZE_MISMATCH

    [ "$(hexdump -v -e '1/1 "%02x"' \
        "$WORK/bootctrl.new")" = "$RECORDS" ] ||
        fail ENCODING_VERIFY_FAILED

    echo BOOTCTRL_ENCODING=PASS

    [ "$(read_bootctrl)" = "$OLD" ] ||
        fail BOOTCTRL_CHANGED

    if [ "$ORIGINAL_RO" = 1 ]; then
        set_rw ||
            fail UNLOCK_FAILED
    fi

    [ "$(get_ro)" = 0 ] ||
        fail PARTITION_NOT_WRITABLE

    [ "$(read_bootctrl)" = "$OLD" ] ||
        fail BOOTCTRL_CHANGED

    DIRTY=1

    dd if="$WORK/bootctrl.new" of="$M" \
        bs=1 seek=2056 count=8 conv=notrunc \
        2>/dev/null ||
        fail BOOTCTRL_WRITE_FAILED

    sync || fail SYNC_FAILED

    [ "$(read_bootctrl)" = "$NEW" ] ||
        fail BOOTCTRL_VERIFY_FAILED

    if [ "$ORIGINAL_RO" = 1 ]; then
        set_ro ||
            fail PROTECTION_RESTORE_FAILED
    fi

    [ "$(get_ro)" = "$ORIGINAL_RO" ] ||
        fail PROTECTION_VERIFY_FAILED

    [ "$(read_bootctrl)" = "$NEW" ] ||
        fail FINAL_BOOTCTRL_VERIFY_FAILED

    COMMITTED=1

    echo "BOOTCTRL_BEFORE=$OLD"
    echo "BOOTCTRL_AFTER=$NEW"
    echo BOOTCTRL_VERIFY=PASS
    echo BOOTCTRL_PROTECTION=PASS

    echo "================================"
    echo SLOT_SWITCH=PASS
    echo "TARGET_SLOT=$NEXT"
    echo PERMANENT_BOOT=YES
    echo FIRMWARE_PARTITIONS_CHANGED=NO
    echo FLASH=NO
    echo AUTO_REBOOT=YES
    echo "================================"

    sync
    reboot
}

case "${1:---status}" in
    --version)
        echo "$VERSION"
        ;;
    --plan)
        [ "$#" -eq 3 ] ||
            fail INVALID_ARGUMENTS
        plan_bootctrl "$2" "$3"
        ;;
    --status)
        show_status
        ;;
    --switch)
        switch_slot
        ;;
    *)
        banner
        echo "Usage:"
        echo "  sh slot-manager.sh --status"
        echo "  sh slot-manager.sh --switch"
        exit 1
        ;;
esac
