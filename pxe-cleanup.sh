#!/bin/bash
# =============================================================================
# PXE Boot Server Cleanup
# Usuwa wszystkie zmiany wprowadzone przez pxe-setup.sh
#
# Użycie:
#   sudo ./pxe-cleanup.sh
# =============================================================================

set -euo pipefail

STATE_FILE="/tmp/pxe-server.state"

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

info()  { echo -e "${GREEN}[+]${NC} $1"; }

if [ "$EUID" -ne 0 ]; then
    echo -e "${RED}[x]${NC} Uruchom jako root: sudo $0"
    exit 1
fi

# Wczytaj stan z setup (lub użyj defaults)
if [ -f "$STATE_FILE" ]; then
    source "$STATE_FILE"
    info "Wczytano stan z $STATE_FILE"
else
    # Defaults jeśli brak pliku stanu
    ETH_IFACE="enp5s0"
    WIFI_IFACE="wlp2s0"
    SERVER_IP="10.0.0.1"
    ISO_MOUNT="/mnt/pxe-iso"
    TFTP_ROOT="/srv/tftp"
    DNSMASQ_CONF="/etc/dnsmasq.d/pxe-boot.conf"
    DNSMASQ_LOG="/tmp/dnsmasq-pxe.log"
    echo "Brak pliku stanu, używam domyślnych wartości"
fi

echo ""
echo "=== Czyszczenie serwera PXE Boot ==="
echo ""

# 1. Zatrzymaj dnsmasq
info "[1/8] Zatrzymuję dnsmasq..."
killall dnsmasq 2>/dev/null || true

# 2. Usuń reguły NAT/iptables
info "[2/8] Usuwam reguły NAT..."
iptables -t nat -D POSTROUTING -o "$WIFI_IFACE" -j MASQUERADE 2>/dev/null || true
iptables -D FORWARD -i "$ETH_IFACE" -o "$WIFI_IFACE" -j ACCEPT 2>/dev/null || true
iptables -D FORWARD -i "$WIFI_IFACE" -o "$ETH_IFACE" -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || true

# 3. Wyłącz IP forwarding
info "[3/8] Wyłączam IP forwarding..."
sysctl -w net.ipv4.ip_forward=0 > /dev/null

# 4. Usuń statyczny IP
info "[4/8] Usuwam IP z $ETH_IFACE..."
ip addr del "$SERVER_IP/24" dev "$ETH_IFACE" 2>/dev/null || true
nmcli device set "$ETH_IFACE" managed yes 2>/dev/null || true

# 5. Odmontuj ISO
info "[5/8] Odmontuję ISO..."
umount "$ISO_MOUNT" 2>/dev/null || true
rmdir "$ISO_MOUNT" 2>/dev/null || true

# 6. Usuń NFS export
info "[6/8] Usuwam NFS export..."
sed -i "\|$ISO_MOUNT|d" /etc/exports 2>/dev/null || true
exportfs -ra 2>/dev/null || true

# 7. Usuń regułę UFW
info "[7/8] Usuwam regułę firewall..."
ufw delete allow in on "$ETH_IFACE" 2>/dev/null || true

# 8. Usuń pliki
info "[8/8] Usuwam pliki konfiguracyjne..."
rm -f "$DNSMASQ_CONF"
rm -rf "$TFTP_ROOT"
rm -f "$DNSMASQ_LOG"
rm -f "$STATE_FILE"

echo ""
echo -e "${GREEN}=== Cleanup zakończony! ===${NC}"
echo "Wszystkie komponenty PXE boot zostały usunięte."
