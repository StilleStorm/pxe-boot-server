#!/bin/bash
# =============================================================================
# PXE Boot Server Setup
# Stawia serwer PXE boot na tym komputerze do instalacji Ubuntu/Kubuntu
# przez kabel ethernet na innym laptopie.
#
# Użycie:
#   ./pxe-setup.sh <sciezka-do-iso>
#   ./pxe-setup.sh kubuntu-24.04.4-desktop-amd64.iso
#
# Wymagania:
#   - WiFi połączone z internetem (wlp2s0)
#   - Kabel ethernet podłączony do docelowego laptopa
# =============================================================================

set -euo pipefail

# --- Konfiguracja ---
SUBNET="10.0.0"
SERVER_IP="${SUBNET}.1"
DHCP_START="${SUBNET}.100"
DHCP_END="${SUBNET}.200"
TFTP_ROOT="/srv/tftp"
ISO_MOUNT="/mnt/pxe-iso"
WIFI_IFACE="wlp2s0"
DNSMASQ_CONF="/etc/dnsmasq.d/pxe-boot.conf"
DNSMASQ_LOG="/tmp/dnsmasq-pxe.log"
STATE_FILE="/tmp/pxe-server.state"

# --- Kolory ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()  { echo -e "${GREEN}[+]${NC} $1"; }
warn()  { echo -e "${YELLOW}[!]${NC} $1"; }
error() { echo -e "${RED}[x]${NC} $1"; exit 1; }

# --- Banner ---
echo ""
echo -e "${GREEN}==========================================${NC}"
echo -e "${GREEN}   PXE Boot Server - Instalacja po sieci${NC}"
echo -e "${GREEN}==========================================${NC}"
echo ""
echo "  Ten skrypt stawia serwer PXE boot na tym komputerze,"
echo "  żeby zainstalować system na innym laptopie przez kabel ethernet."
echo ""
echo "  Wspierane obrazy ISO do instalacji:"
echo -e "    ${YELLOW}•${NC} Ubuntu / Kubuntu / Xubuntu / Lubuntu"
echo -e "    ${YELLOW}•${NC} Linux Mint / Pop!_OS"
echo -e "    ${YELLOW}•${NC} Debian / Kali Linux / MX Linux"
echo -e "    ${YELLOW}•${NC} Arch Linux"
echo -e "    ${YELLOW}•${NC} Fedora / openSUSE"
echo ""
echo "  Wymagania tego komputera (serwera):"
echo -e "    ${YELLOW}•${NC} System: Ubuntu / Debian (apt)"
echo -e "    ${YELLOW}•${NC} WiFi podłączone do internetu"
echo -e "    ${YELLOW}•${NC} Kabel ethernet do docelowego laptopa"
echo -e "    ${YELLOW}•${NC} Plik .iso w tym samym folderze co skrypt"
echo ""
echo "  Na docelowym laptopie:"
echo -e "    ${YELLOW}•${NC} BIOS: wyłącz Secure Boot, włącz UEFI Network Stack / PXE"
echo -e "    ${YELLOW}•${NC} Boot: F12 -> Onboard NIC IPv4"
echo ""
echo "  Internet (NAT):"
echo -e "    ${YELLOW}•${NC} Skrypt tworzy NAT - laptop docelowy ma internet przez"
echo "      WiFi tego komputera (o ile host ma dostęp do sieci)"
echo -e "    ${YELLOW}•${NC} Można pobierać aktualizacje w trakcie instalacji"
echo -e "    ${YELLOW}•${NC} Po instalacji sieć działa normalnie przez kabel"
echo ""
echo -e "  ${RED}Po zakończeniu uruchom: sudo ./pxe-cleanup.sh${NC}"
echo ""
echo -e "${GREEN}==========================================${NC}"
echo ""

# --- Sprawdź czy system serwera jest kompatybilny ---
command -v apt &>/dev/null || error "Ten skrypt wymaga systemu z apt (Ubuntu/Debian). Twój system nie jest wspierany jako serwer PXE."

# --- Sprawdź argumenty lub pozwól wybrać ISO ---
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

if [ $# -ge 1 ]; then
    ISO_PATH="$(realpath "$1")"
    [ -f "$ISO_PATH" ] || error "Nie znaleziono ISO: $ISO_PATH"
else
    # Szukaj plików ISO w katalogu skryptu
    mapfile -t ISO_FILES < <(find "$SCRIPT_DIR" -maxdepth 1 -name "*.iso" -type f 2>/dev/null | sort)

    if [ ${#ISO_FILES[@]} -eq 0 ]; then
        echo "Użycie: $0 <ścieżka-do-ISO>"
        echo "Przykład: $0 kubuntu-24.04.4-desktop-amd64.iso"
        echo ""
        error "Nie znaleziono plików .iso w $SCRIPT_DIR"
    elif [ ${#ISO_FILES[@]} -eq 1 ]; then
        ISO_PATH="${ISO_FILES[0]}"
        info "Znaleziono jedno ISO: $(basename "$ISO_PATH")"
    else
        echo ""
        echo "Dostępne obrazy ISO:"
        echo ""
        for i in "${!ISO_FILES[@]}"; do
            SIZE=$(du -h "${ISO_FILES[$i]}" | cut -f1)
            echo "  $((i+1))) $(basename "${ISO_FILES[$i]}") ($SIZE)"
        done
        echo ""
        read -rp "Wybierz numer [1-${#ISO_FILES[@]}]: " CHOICE
        if [[ "$CHOICE" =~ ^[0-9]+$ ]] && [ "$CHOICE" -ge 1 ] && [ "$CHOICE" -le ${#ISO_FILES[@]} ]; then
            ISO_PATH="${ISO_FILES[$((CHOICE-1))]}"
        else
            error "Nieprawidłowy wybór: $CHOICE"
        fi
    fi
fi

# --- Sprawdź root ---
if [ "$EUID" -ne 0 ]; then
    error "Uruchom jako root: sudo $0 $*"
fi

# --- Wykryj interfejs ethernet z podłączonym kablem ---
detect_eth_iface() {
    local iface
    for iface in $(ls /sys/class/net/ | grep -v lo | grep -v wl); do
        if [ "$(cat /sys/class/net/$iface/carrier 2>/dev/null)" = "1" ]; then
            echo "$iface"
            return 0
        fi
    done
    # Żaden nie ma kabla - spróbuj podnieść wszystkie i sprawdź ponownie
    warn "Nie wykryto kabla. Podnoszę wszystkie interfejsy ethernet..."
    for iface in $(ls /sys/class/net/ | grep -v lo | grep -v wl); do
        ip link set "$iface" up 2>/dev/null || true
    done
    sleep 3
    for iface in $(ls /sys/class/net/ | grep -v lo | grep -v wl); do
        if [ "$(cat /sys/class/net/$iface/carrier 2>/dev/null)" = "1" ]; then
            echo "$iface"
            return 0
        fi
    done
    return 1
}

info "Wykrywam interfejs ethernet..."
ETH_IFACE=$(detect_eth_iface) || error "Nie wykryto kabla ethernet! Podłącz kabel i spróbuj ponownie."
info "Znaleziono: $ETH_IFACE (kabel podłączony)"

# --- Wykryj interfejs WiFi ---
if ! ip link show "$WIFI_IFACE" &>/dev/null; then
    # Spróbuj znaleźć inny WiFi interfejs
    WIFI_IFACE=$(ls /sys/class/net/ | grep ^wl | head -1)
    [ -n "$WIFI_IFACE" ] || error "Nie znaleziono interfejsu WiFi!"
fi
info "WiFi: $WIFI_IFACE"

# --- Zapisz stan do pliku (do cleanup) ---
cat > "$STATE_FILE" << EOF
ETH_IFACE=$ETH_IFACE
WIFI_IFACE=$WIFI_IFACE
SERVER_IP=$SERVER_IP
ISO_MOUNT=$ISO_MOUNT
TFTP_ROOT=$TFTP_ROOT
DNSMASQ_CONF=$DNSMASQ_CONF
DNSMASQ_LOG=$DNSMASQ_LOG
EOF
info "Stan zapisany w $STATE_FILE"

# --- 1. Instaluj brakujące pakiety ---
info "Sprawdzam pakiety..."
PACKAGES=""
dpkg -s nfs-kernel-server &>/dev/null || PACKAGES="$PACKAGES nfs-kernel-server"
dpkg -s pxelinux &>/dev/null || PACKAGES="$PACKAGES pxelinux"
dpkg -s syslinux-common &>/dev/null || PACKAGES="$PACKAGES syslinux-common"
dpkg -s dnsmasq &>/dev/null || PACKAGES="$PACKAGES dnsmasq"
dpkg -s grub-efi-amd64-signed &>/dev/null || PACKAGES="$PACKAGES grub-efi-amd64-signed"

if [ -n "$PACKAGES" ]; then
    info "Instaluję:$PACKAGES"
    apt install -y $PACKAGES
else
    info "Wszystkie pakiety już zainstalowane"
fi

# --- 2. Zamontuj ISO ---
info "Montuję ISO..."
mkdir -p "$ISO_MOUNT"
if mountpoint -q "$ISO_MOUNT"; then
    warn "ISO już zamontowane"
else
    mount -o loop,ro "$ISO_PATH" "$ISO_MOUNT"
fi

# Wykryj strukturę ISO (różne dystrybucje mają różne ścieżki)
BOOT_PARAM=""
if [ -f "$ISO_MOUNT/casper/vmlinuz" ]; then
    # Ubuntu / Kubuntu / Linux Mint / Pop!_OS
    VMLINUZ_PATH="$ISO_MOUNT/casper/vmlinuz"
    INITRD_PATH="$ISO_MOUNT/casper/initrd"
    [ -f "$INITRD_PATH" ] || INITRD_PATH="$ISO_MOUNT/casper/initrd.lz"
    [ -f "$INITRD_PATH" ] || INITRD_PATH="$ISO_MOUNT/casper/initrd.gz"
    BOOT_PARAM="boot=casper netboot=nfs nfsroot=${SERVER_IP}:${ISO_MOUNT} ip=dhcp ---"
    info "Wykryto: Ubuntu/Kubuntu/Mint (casper)"
elif [ -f "$ISO_MOUNT/live/vmlinuz" ]; then
    # Debian / MX Linux / Kali
    VMLINUZ_PATH="$ISO_MOUNT/live/vmlinuz"
    INITRD_PATH="$ISO_MOUNT/live/initrd.img"
    [ -f "$INITRD_PATH" ] || INITRD_PATH="$ISO_MOUNT/live/initrd"
    [ -f "$INITRD_PATH" ] || INITRD_PATH="$ISO_MOUNT/live/initrd.gz"
    BOOT_PARAM="boot=live netboot=nfs nfsroot=${SERVER_IP}:${ISO_MOUNT} ip=dhcp ---"
    info "Wykryto: Debian/Kali/MX Linux (live)"
elif [ -f "$ISO_MOUNT/arch/boot/x86_64/vmlinuz-linux" ]; then
    # Arch Linux
    VMLINUZ_PATH="$ISO_MOUNT/arch/boot/x86_64/vmlinuz-linux"
    INITRD_PATH="$ISO_MOUNT/arch/boot/x86_64/initramfs-linux.img"
    BOOT_PARAM="archiso_nfs_srv=${SERVER_IP}:${ISO_MOUNT} ip=dhcp"
    info "Wykryto: Arch Linux"
elif [ -f "$ISO_MOUNT/isolinux/vmlinuz" ]; then
    # Fedora / openSUSE / inne
    VMLINUZ_PATH="$ISO_MOUNT/isolinux/vmlinuz"
    INITRD_PATH="$ISO_MOUNT/isolinux/initrd.img"
    [ -f "$INITRD_PATH" ] || INITRD_PATH="$ISO_MOUNT/isolinux/initrd"
    BOOT_PARAM="root=live:nfs://${SERVER_IP}:${ISO_MOUNT} ip=dhcp rd.live.image"
    info "Wykryto: Fedora/openSUSE (isolinux)"
else
    error "Nie rozpoznano struktury ISO! Wspierane: Ubuntu, Kubuntu, Mint, Debian, Arch, Fedora"
fi

[ -f "$VMLINUZ_PATH" ] || error "Nie znaleziono vmlinuz: $VMLINUZ_PATH"
[ -f "$INITRD_PATH" ] || error "Nie znaleziono initrd: $INITRD_PATH"
info "ISO zamontowane: $ISO_MOUNT"

# --- 3. Konfiguruj ethernet ---
info "Konfiguruję $ETH_IFACE..."
# Powiedz NetworkManagerowi żeby nie ruszał
nmcli device set "$ETH_IFACE" managed no 2>/dev/null || true
ip addr add "$SERVER_IP/24" dev "$ETH_IFACE" 2>/dev/null || true
ip link set "$ETH_IFACE" up
info "$ETH_IFACE -> $SERVER_IP/24"

# --- 4. NAT/IP forwarding ---
info "Włączam NAT..."
sysctl -w net.ipv4.ip_forward=1 > /dev/null
iptables -t nat -C POSTROUTING -o "$WIFI_IFACE" -j MASQUERADE 2>/dev/null || \
    iptables -t nat -A POSTROUTING -o "$WIFI_IFACE" -j MASQUERADE
iptables -C FORWARD -i "$ETH_IFACE" -o "$WIFI_IFACE" -j ACCEPT 2>/dev/null || \
    iptables -A FORWARD -i "$ETH_IFACE" -o "$WIFI_IFACE" -j ACCEPT
iptables -C FORWARD -i "$WIFI_IFACE" -o "$ETH_IFACE" -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || \
    iptables -A FORWARD -i "$WIFI_IFACE" -o "$ETH_IFACE" -m state --state RELATED,ESTABLISHED -j ACCEPT
info "NAT: $ETH_IFACE -> $WIFI_IFACE"

# --- 5. Firewall (UFW) ---
if ufw status 2>/dev/null | grep -q "active"; then
    info "Otwieram firewall na $ETH_IFACE..."
    ufw allow in on "$ETH_IFACE" > /dev/null 2>&1 || true
fi

# --- 6. Przygotuj pliki PXE boot ---
info "Kopiuję pliki PXE boot..."
mkdir -p "$TFTP_ROOT/grub" "$TFTP_ROOT/pxelinux.cfg" "$TFTP_ROOT/EFI/BOOT"

# UEFI - GRUB bezpośrednio (bez shim, bo Secure Boot wyłączony na kliencie)
cp /usr/lib/grub/x86_64-efi-signed/grubnetx64.efi.signed "$TFTP_ROOT/grubx64.efi"
# Shim jako fallback gdyby Secure Boot był włączony
[ -f /usr/lib/shim/shimx64.efi.signed ] && cp /usr/lib/shim/shimx64.efi.signed "$TFTP_ROOT/bootx64.efi"

# BIOS fallback
cp /usr/lib/PXELINUX/pxelinux.0 "$TFTP_ROOT/"
cp /usr/lib/syslinux/modules/bios/ldlinux.c32 "$TFTP_ROOT/"

# Kernel + initrd z ISO
cp "$VMLINUZ_PATH" "$TFTP_ROOT/vmlinuz"
cp "$INITRD_PATH" "$TFTP_ROOT/initrd"

info "Pliki PXE skopiowane do $TFTP_ROOT"

# --- 7. Konfiguracja GRUB (UEFI) ---
cat > "$TFTP_ROOT/grub/grub.cfg" << GRUBCFG
set timeout=10
menuentry "Instaluj $(basename "$ISO_PATH" .iso)" {
    linux vmlinuz ${BOOT_PARAM}
    initrd initrd
}
GRUBCFG
# Kopiuj do wszystkich lokalizacji gdzie GRUB szuka
cp "$TFTP_ROOT/grub/grub.cfg" "$TFTP_ROOT/grub.cfg"
cp "$TFTP_ROOT/grub/grub.cfg" "$TFTP_ROOT/EFI/BOOT/grub.cfg"
info "GRUB config gotowy"

# --- 8. Konfiguracja PXElinux (BIOS) ---
cat > "$TFTP_ROOT/pxelinux.cfg/default" << PXECFG
DEFAULT install
LABEL install
    KERNEL vmlinuz
    INITRD initrd
    APPEND ${BOOT_PARAM}
PXECFG
info "PXElinux config gotowy"

# --- 9. NFS export ---
info "Konfiguruję NFS..."
if ! grep -q "$ISO_MOUNT" /etc/exports 2>/dev/null; then
    echo "$ISO_MOUNT ${SUBNET}.0/24(ro,no_subtree_check,no_root_squash)" >> /etc/exports
fi
exportfs -ra
systemctl restart nfs-kernel-server
info "NFS export aktywny"

# --- 10. Konfiguracja dnsmasq ---
info "Konfiguruję dnsmasq..."

# Zatrzymaj istniejące instancje
systemctl stop dnsmasq 2>/dev/null || true
killall dnsmasq 2>/dev/null || true
sleep 1

cat > "$DNSMASQ_CONF" << DNSCONF
# PXE Boot Server - wygenerowano automatycznie
# Disable DNS (systemd-resolved handles it)
port=0

interface=$ETH_IFACE
except-interface=lo

dhcp-range=${DHCP_START},${DHCP_END},255.255.255.0,1h
dhcp-option=option:router,${SERVER_IP}
dhcp-option=option:dns-server,8.8.8.8,8.8.4.4

# PXE boot - UEFI vs BIOS detection
dhcp-match=set:efi-x86_64,option:client-arch,7
dhcp-match=set:efi-x86_64,option:client-arch,9
dhcp-match=set:bios,option:client-arch,0

dhcp-boot=tag:efi-x86_64,grubx64.efi
dhcp-boot=tag:bios,pxelinux.0

enable-tftp
tftp-root=$TFTP_ROOT
DNSCONF

rm -f "$DNSMASQ_LOG"
dnsmasq --conf-file="$DNSMASQ_CONF" --log-queries --log-dhcp --log-facility="$DNSMASQ_LOG"
info "dnsmasq uruchomiony"

# --- Gotowe! ---
echo ""
echo -e "${GREEN}=========================================${NC}"
echo -e "${GREEN}   Serwer PXE Boot GOTOWY!${NC}"
echo -e "${GREEN}=========================================${NC}"
echo ""
echo "  ISO:       $ISO_PATH"
echo "  Serwer:    $SERVER_IP ($ETH_IFACE)"
echo "  DHCP:      $DHCP_START - $DHCP_END"
echo "  WiFi NAT:  $WIFI_IFACE"
echo "  Logi:      $DNSMASQ_LOG"
echo ""
echo "  Na laptopie docelowym:"
echo "    1. BIOS: wyłącz Secure Boot, włącz UEFI Network Stack z PXE"
echo "    2. F12 -> Onboard NIC IPv4"
echo "    3. Pojawi się menu GRUB z opcją instalacji"
echo ""
echo "  Po zakończeniu instalacji:"
echo "    sudo $(dirname "$(realpath "$0")")/pxe-cleanup.sh"
echo ""
echo -e "  Logi na żywo: ${YELLOW}sudo tail -f $DNSMASQ_LOG${NC}"
