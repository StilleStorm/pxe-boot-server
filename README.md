# PXE Boot Server for Linux Installation

Turn any Ubuntu/Debian computer into a PXE boot server to install Linux on another machine over an ethernet cable. No USB drive needed.

## How it works

```
[Internet] <--WiFi--> [Your computer (PXE server)]
                              |
                        [NAT / DHCP / TFTP / NFS]
                              |
                        [ethernet cable]
                              |
                        [Target laptop (PXE client)]
```

Your computer shares its WiFi internet via NAT, serves the ISO over NFS, and boots the target machine over the network using PXE (UEFI or BIOS).

## Tested on

**Server (host):**
- Ubuntu 24.04 (Noble Numbat), KDE Plasma
- WiFi: `wlp2s0`, Ethernet: `enp5s0`

**Client (target):**
- Dell Latitude E5440 (Intel Haswell, 8GB RAM, NVIDIA GeForce GT 720M)
- UEFI PXE boot (Onboard NIC IPv4)
- Successfully installed: Kubuntu 24.04.4

## Supported ISO images

The script auto-detects the ISO structure and configures boot parameters accordingly:

- Ubuntu / Kubuntu / Xubuntu / Lubuntu
- Linux Mint / Pop!_OS
- Debian / Kali Linux / MX Linux
- Arch Linux
- Fedora / openSUSE

## Requirements

**Server (this computer):**
- Ubuntu or Debian-based system (uses `apt`)
- WiFi connected to the internet
- Ethernet port + cable to the target laptop
- `.iso` file in the same directory as the script

The script automatically installs the following packages if missing:
- `dnsmasq` - DHCP and TFTP server
- `nfs-kernel-server` - NFS server to export the ISO filesystem
- `grub-efi-amd64-signed` - GRUB bootloader for UEFI PXE
- `pxelinux` - PXE bootloader for legacy BIOS
- `syslinux-common` - additional BIOS boot modules

It also uses standard tools that are typically pre-installed: `iptables`, `nmcli`, `ufw`, `ip`.

**Target laptop:**
- Ethernet port
- UEFI or BIOS PXE boot support

## Usage

### 1. Download an ISO

Place your `.iso` file in the same directory as the scripts.

### 2. Connect ethernet cable

Plug an ethernet cable between your computer and the target laptop.

### 3. Run the setup script

```bash
# Interactive - shows a menu if multiple ISOs are present
sudo ./pxe-setup.sh

# Or specify the ISO directly
sudo ./pxe-setup.sh kubuntu-24.04.4-desktop-amd64.iso
```

### 4. Boot the target laptop

1. Enter BIOS (usually F2 at startup)
2. Disable Secure Boot
3. Enable UEFI Network Stack / PXE
4. Boot from network (usually F12 -> Onboard NIC IPv4)
5. GRUB menu appears -> select "Install"
6. The installer runs with internet access via NAT

### 5. Clean up after installation

```bash
sudo ./pxe-cleanup.sh
```

This removes all PXE server components, NAT rules, and restores your system to its original state.

## Internet access during installation

The script creates a NAT bridge from your WiFi to the ethernet interface. The target laptop has full internet access during and after installation (as long as the cable is connected and the server is running). You can download updates during the installation process.

## Troubleshooting

**Target laptop doesn't get an IP:**
- Make sure UFW/firewall allows traffic on the ethernet interface (the script handles this automatically)
- Check that NetworkManager isn't managing the ethernet interface
- Verify the cable is connected and the link is up

**PXE boot starts but fails to load bootloader:**
- Try with Secure Boot disabled on the target
- The script uses GRUB directly (without shim) for maximum compatibility

**"Start PXE over IPv4" but no response:**
- Run `sudo tail -f /tmp/dnsmasq-pxe.log` to check if DHCP requests arrive
- Make sure `dnsmasq` is running: `ps aux | grep dnsmasq`

## What the scripts do

**`pxe-setup.sh`:**
- Installs required packages (`dnsmasq`, `nfs-kernel-server`, `pxelinux`, `syslinux-common`)
- Mounts the ISO image
- Configures a static IP on the ethernet interface
- Sets up NAT/IP forwarding for internet access
- Opens the firewall (UFW)
- Copies PXE boot files (GRUB for UEFI, PXElinux for BIOS)
- Configures NFS export for the ISO
- Starts dnsmasq (DHCP + TFTP server)

**`pxe-cleanup.sh`:**
- Stops dnsmasq
- Removes NAT/iptables rules
- Disables IP forwarding
- Removes the static IP and restores NetworkManager
- Unmounts the ISO
- Removes NFS export and firewall rules
- Deletes all temporary files and configs

## License

This is free and unencumbered software released into the public domain.

Anyone is free to copy, modify, publish, use, compile, sell, or distribute this software, either in source code form or as a compiled binary, for any purpose, commercial or non-commercial, and by any means.

See [UNLICENSE](UNLICENSE) for details.
