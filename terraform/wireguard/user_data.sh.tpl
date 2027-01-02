#!/bin/bash
set -e

export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y wireguard iptables jq

umask 077
wg genkey | tee /etc/wireguard/server_private.key | wg pubkey > /etc/wireguard/server_public.key
SERVER_PRIVKEY=$(cat /etc/wireguard/server_private.key)
SERVER_PUBKEY=$(cat /etc/wireguard/server_public.key)

echo 'net.ipv4.ip_forward=1' >> /etc/sysctl.conf
sysctl -w net.ipv4.ip_forward=1

mkdir -p /etc/wireguard/clients

# WireGuard tunnel: 172.16.100.0/24
# Server: 172.16.100.1  Student N: 172.16.100.(N+1)
cat > /etc/wireguard/wg0.conf <<WGEOF
[Interface]
Address = 172.16.100.1/24
ListenPort = 51820
PrivateKey = $SERVER_PRIVKEY
PostUp   = iptables -A FORWARD -i %i -j ACCEPT; iptables -t nat -A POSTROUTING -o eth0 -j MASQUERADE
PostDown = iptables -D FORWARD -i %i -j ACCEPT; iptables -t nat -D POSTROUTING -o eth0 -j MASQUERADE
WGEOF

# Fetch public IP from instance metadata (IMDSv1)
PUBLIC_IP=$(curl -sf --max-time 5 http://169.254.169.254/latest/meta-data/public-ipv4 || echo "PENDING")

for i in $(seq 1 ${num_ranges}); do
  CLIENT_PRIVKEY=$(wg genkey)
  CLIENT_PUBKEY=$(echo "$CLIENT_PRIVKEY" | wg pubkey)
  CLIENT_IP="172.16.100.$((i + 1))"

  # Peer entry in server config
  cat >> /etc/wireguard/wg0.conf <<PEER

[Peer]
# Student $i
PublicKey = $CLIENT_PUBKEY
AllowedIPs = $CLIENT_IP/32
PEER

  # Per-student client config — routes only to their range subnet
  cat > /etc/wireguard/clients/student$${i}.conf <<CLIENT
[Interface]
Address = $CLIENT_IP/32
PrivateKey = $CLIENT_PRIVKEY

[Peer]
PublicKey = $SERVER_PUBKEY
Endpoint = $PUBLIC_IP:51820
AllowedIPs = 192.168.$${i}.0/24
PersistentKeepalive = 25
CLIENT
done

chmod 711 /etc/wireguard
chmod 755 /etc/wireguard/clients
chmod 644 /etc/wireguard/clients/*.conf

systemctl enable wg-quick@wg0
systemctl start wg-quick@wg0
