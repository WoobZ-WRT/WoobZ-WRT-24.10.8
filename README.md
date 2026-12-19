# AW1000 Ultra WoobZ-WRT 24.10.8

Custom firmware for Telstra AW1000 Ultra / Gen 2 (MediaTek MT6890).

## Firmware specifications

- OpenWrt 24.10.8
- Linux kernel 6.6.144
- LuCI WoobZ-WRT MOD
- Automatic firmware installation
- SHA256 image verification
- Individual license activation

## Download

[AW1000 Ultra Universal RC1](https://github.com/WoobZ-WRT/WoobZ-WRT-24.10.8/releases/tag/v24.10.8-universal-rc1)

Public firmware archives are protected using AES-256 encryption.

Authorized automatic installation uses an individual buyer-specific download token.

## Online installation via Termux

Connect directly to the modem. Back up your personal configuration first. Keep the modem powered throughout installation.

Install SSH support in Termux:

    pkg install -y openssh

Contact the firmware provider for your personalized installation command.

Copy and execute the complete command provided to you. Your authorization token is already included.

No manual ZIP password is required.

Enter the current modem root password only if SSH authentication requires it. Verify the SSH host fingerprint before accepting it.

The installer automatically authenticates the download and verifies the original firmware checksums.

Do not share your installation command or authorization token.

A compatibility check is available from the provider. Successful authorized downloads consume a download allowance.

After installation and reboot, open http://192.168.2.1 and contact the firmware provider for license activation.

## Compatibility and precautions

- Intended for AW1000 Ultra Gen 2 only.
- Installation from supported original firmware has been tested locally.
- Online installation is currently undergoing final testing.
- Installation resets firmware settings. Back up your personal configuration first.
- Default root password is root. Change it after installation.
- Do not interrupt power during flashing.

---

# WoobZ-WRT 24.10.8

Official OTA update repository for Telstra 5G Modem Gen 2 (MT6890).
