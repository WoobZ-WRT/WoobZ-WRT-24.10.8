# AW1000 Ultra WoobZ-WRT 24.10.8

Custom firmware for Telstra AW1000 Ultra / Gen 2 (MediaTek MT6890).

## Firmware specifications

- OpenWrt 24.10.8
- Linux kernel 6.6.144
- LuCI WoobZ-WRT MOD
- A/B slot detection and trial boot
- SHA256 image verification
- Individual license activation

## Download

[Firmware Release v24.10.8](https://github.com/WoobZ-WRT/WoobZ-WRT-24.10.8/releases/tag/v24.10.8)

## Online installation via Termux

Connect directly to the modem. Back up your personal configuration first. Keep the modem powered throughout installation.

### Install dependencies

```bash
pkg install -y curl python openssh coreutils gzip bash
```

### Check compatibility without flashing

```bash
curl -fsSL https://raw.githubusercontent.com/WoobZ-WRT/WoobZ-WRT-24.10.8/main/install.sh -o install.sh && bash install.sh 192.168.2.1 --check
```

### Install firmware

```bash
curl -fsSL https://raw.githubusercontent.com/WoobZ-WRT/WoobZ-WRT-24.10.8/main/install.sh -o install.sh && bash install.sh 192.168.2.1 --install-first-time
```

Enter the current modem root password when requested. Verify the SSH host fingerprint before accepting it.

After installation and reboot, open http://192.168.2.1 and contact the firmware provider for license activation.

## Compatibility and precautions

- Intended for AW1000 Ultra Gen 2 only.
- Installation from the original firmware in Slot B to Slot A has been tested locally.
- Online installation and installation from Slot A to Slot B are not yet fully validated.
- Clean installation resets the target firmware configuration.
- Default root password is root. Change it after installation.
- Do not interrupt power during flashing.

---

# WoobZ-WRT 24.10.8

Official OTA update repository for Telstra 5G Modem Gen 2 (MT6890).
