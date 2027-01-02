#!/bin/bash
# Provision script for local Vagrant portal testing.
# Mirrors user_data.sh.tpl (WireGuard) + setup-portal.sh (portal) but:
#   - Uses a self-signed TLS cert instead of Let's Encrypt
#   - Uses the VM's private IP (192.168.56.10) as the WireGuard endpoint

set -e

NUM_STUDENTS=${NUM_STUDENTS:-3}
ADMIN_PASSWORD=${ADMIN_PASSWORD:-$(openssl rand -base64 15 | tr -d '=+/' | cut -c1-20)}
# Use private network IP if available (eth1), otherwise fall back to localhost port-forward mode
VM_IP=$(ip -4 addr show eth1 2>/dev/null | grep -oP '(?<=inet )\d+\.\d+\.\d+\.\d+' | head -1)
VM_IP=${VM_IP:-127.0.0.1}
PORTAL_DIR=/opt/portal

export DEBIAN_FRONTEND=noninteractive

# Stop background apt processes that race with our install and cause SSH drops
systemctl stop unattended-upgrades 2>/dev/null || true
systemctl disable unattended-upgrades 2>/dev/null || true
while fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1; do sleep 2; done

# ── WireGuard ─────────────────────────────────────────────────────────────────

echo "==> Installing packages..."
apt-get update -y -q
apt-get install -y -q wireguard iptables jq python3-pip python3-venv nginx openssl apache2-utils

echo "==> Configuring WireGuard server..."
umask 077
wg genkey | tee /etc/wireguard/server_private.key | wg pubkey > /etc/wireguard/server_public.key
SERVER_PRIVKEY=$(cat /etc/wireguard/server_private.key)
SERVER_PUBKEY=$(cat /etc/wireguard/server_public.key)

echo 'net.ipv4.ip_forward=1' >> /etc/sysctl.conf
sysctl -w net.ipv4.ip_forward=1

mkdir -p /etc/wireguard/clients

# eth0 = VirtualBox/VMware NAT; eth1 = host-only private network
cat > /etc/wireguard/wg0.conf <<WGEOF
[Interface]
Address = 172.16.100.1/24
ListenPort = 51820
PrivateKey = $SERVER_PRIVKEY
PostUp   = iptables -A FORWARD -i %i -j ACCEPT; iptables -t nat -A POSTROUTING -o eth0 -j MASQUERADE
PostDown = iptables -D FORWARD -i %i -j ACCEPT; iptables -t nat -D POSTROUTING -o eth0 -j MASQUERADE
WGEOF

echo "==> Generating WireGuard client configs (ranges 1–${NUM_STUDENTS})..."
for i in $(seq 1 "$NUM_STUDENTS"); do
  CLIENT_PRIVKEY=$(wg genkey)
  CLIENT_PUBKEY=$(echo "$CLIENT_PRIVKEY" | wg pubkey)
  CLIENT_IP="172.16.100.$((i + 1))"

  # Peer in server config
  cat >> /etc/wireguard/wg0.conf <<PEER

[Peer]
# Student $i
PublicKey = $CLIENT_PUBKEY
AllowedIPs = $CLIENT_IP/32
PEER

  # Client config (attackbox-only route, matches production)
  cat > "/etc/wireguard/clients/student${i}.conf" <<CLIENT
[Interface]
Address = $CLIENT_IP/32
PrivateKey = $CLIENT_PRIVKEY

[Peer]
PublicKey = $SERVER_PUBKEY
Endpoint = ${VM_IP}:51820
AllowedIPs = 192.168.${i}.31/32, 192.168.${i}.50/32, 192.168.${i}.51/32
PersistentKeepalive = 25
CLIENT
done

chmod 600 /etc/wireguard/clients/*.conf

# Allow portal service user to traverse into clients dir without exposing server keys
chmod 711 /etc/wireguard
chmod 755 /etc/wireguard/clients
chmod 644 /etc/wireguard/clients/*.conf

systemctl enable wg-quick@wg0
systemctl start wg-quick@wg0

# Allow portal service user to run wg commands for key regen
echo "vagrant ALL=(ALL) NOPASSWD: /usr/bin/wg" > /etc/sudoers.d/portal-wg
chmod 440 /etc/sudoers.d/portal-wg
echo "   WireGuard server up — 172.16.100.1/24 on ${VM_IP}:51820"

# ── Portal ────────────────────────────────────────────────────────────────────

echo "==> Copying portal files..."
mkdir -p "$PORTAL_DIR/static/downloads"
cp -r /vagrant-portal/. "$PORTAL_DIR/"
chown -R vagrant:vagrant "$PORTAL_DIR"

echo "==> Installing Python dependencies..."
python3 -m venv "$PORTAL_DIR/venv"
"$PORTAL_DIR/venv/bin/pip" install -q -r "$PORTAL_DIR/requirements.txt"

echo "==> Generating instructor credentials..."
# Save plaintext before hashing — only recoverable copy
cat > /opt/portal/instructor-credentials.txt <<EOF
Username: HMFIC
Password: ${ADMIN_PASSWORD}
EOF
chmod 600 /opt/portal/instructor-credentials.txt

echo "==> Writing portal environment..."
PORTAL_SECRET=$(python3 -c 'import secrets; print(secrets.token_hex(32))')
ADMIN_HASH=$("$PORTAL_DIR/venv/bin/python3" -c \
  "import bcrypt,sys; print(bcrypt.hashpw(sys.argv[1].encode(), bcrypt.gensalt()).decode())" \
  "$ADMIN_PASSWORD")

cat > "$PORTAL_DIR/.env" <<EOF
PORTAL_SECRET_KEY=${PORTAL_SECRET}
ADMIN_USERNAME=HMFIC
ADMIN_PASSWORD_HASH=${ADMIN_HASH}
EOF
chmod 600 "$PORTAL_DIR/.env"

echo "==> Initialising database with ${NUM_STUDENTS} students..."
cd "$PORTAL_DIR"
PORTAL_SECRET_KEY="$PORTAL_SECRET" ADMIN_PASSWORD_HASH="$ADMIN_HASH" \
  "$PORTAL_DIR/venv/bin/python3" app.py init "$NUM_STUDENTS"

echo "==> Installing gunicorn systemd service..."
cat > /etc/systemd/system/portal.service <<'EOF'
[Unit]
Description=SuperRange Student Portal (local)
After=network.target

[Service]
User=vagrant
WorkingDirectory=/opt/portal
EnvironmentFile=/opt/portal/.env
ExecStart=/opt/portal/venv/bin/gunicorn -w 2 -b 127.0.0.1:5000 app:app
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable portal
systemctl restart portal

# ── nginx + self-signed TLS ───────────────────────────────────────────────────

echo "==> Generating self-signed TLS certificate..."
mkdir -p /etc/ssl/portal
openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
  -keyout /etc/ssl/portal/key.pem \
  -out    /etc/ssl/portal/cert.pem \
  -subj   "/CN=portal.local/O=SuperRange/C=US" \
  -addext "subjectAltName=IP:${VM_IP},IP:127.0.0.1,DNS:portal.local,DNS:localhost" \
  2>/dev/null

echo "==> Configuring nginx..."

cat > /etc/nginx/sites-available/portal <<'NGINXEOF'
server {
    listen 80;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;

    ssl_certificate     /etc/ssl/portal/cert.pem;
    ssl_certificate_key /etc/ssl/portal/key.pem;

    client_max_body_size 50M;

    location /bossman {
        proxy_pass       http://127.0.0.1:5000;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
    }

    location / {
        proxy_pass       http://127.0.0.1:5000;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
    }
}
NGINXEOF

ln -sf /etc/nginx/sites-available/portal /etc/nginx/sites-enabled/portal
rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl reload nginx

# ── Summary ───────────────────────────────────────────────────────────────────

echo ""
echo "============================================================"
echo " Provisioning complete"
echo ""
echo " WireGuard server : ${VM_IP}:51820"
echo "   Import a student conf to test VPN connectivity."
echo "   (Accept self-signed cert warning in browser)"
echo ""
echo " Portal"
echo "   Student login   : https://${VM_IP}/studentlogin"
echo "   Instructor panel: https://${VM_IP}/bossman"
echo "   Instructor creds: sudo cat /opt/portal/instructor-credentials.txt"
echo ""
echo " Student passwords:"
echo "   vagrant ssh -c 'cat /opt/portal/student-passwords.txt'"
echo ""
echo " WireGuard client configs:"
echo "   vagrant ssh -c 'ls /etc/wireguard/clients/'"
echo "   vagrant scp :/etc/wireguard/clients/student1.conf ./"
echo "============================================================"
