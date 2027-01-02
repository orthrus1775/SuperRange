#!/bin/bash

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

set -e
trap 'echo -e "${RED}Error at line $LINENO${NC}"; exit 1' ERR

SHARED_STATE_FILE="shared-infra-state.json"

if [ ! -f "$SHARED_STATE_FILE" ]; then
    echo -e "${RED}No shared-infra-state.json found. Deploy shared infra first.${NC}"
    exit 1
fi

WG_IP=$(jq -r '.wireguard_public_ip' "$SHARED_STATE_FILE")
AWS_KEY_PAIR=$(jq -r '.aws_key_pair' "$SHARED_STATE_FILE")

if [ -z "$SSH_KEY_PATH" ]; then
    echo -e "${RED}Error: SSH_KEY_PATH must be set (path to your .pem file).${NC}"
    echo -e "  export SSH_KEY_PATH=~/.ssh/superrange-key.pem"
    exit 1
fi

if [ -z "$DOMAIN" ]; then
    echo -e "${RED}Error: DOMAIN must be set (the domain pointing to the WireGuard server).${NC}"
    echo -e "  export DOMAIN=range.example.com"
    exit 1
fi

# Admin password auto-generated if not supplied
ADMIN_PASSWORD=${ADMIN_PASSWORD:-$(openssl rand -base64 15 | tr -d '=+/' | cut -c1-20)}

NUM_STUDENTS=$(jq -r '.num_ranges' "$SHARED_STATE_FILE")

echo -e "${GREEN}Deploying student portal to WireGuard server at ${WG_IP}...${NC}"

SSH="ssh -o StrictHostKeyChecking=no -i ${SSH_KEY_PATH} ubuntu@${WG_IP}"
SCP="scp -o StrictHostKeyChecking=no -i ${SSH_KEY_PATH}"

# Copy portal files
echo -e "${YELLOW}Copying portal files...${NC}"
$SSH "sudo mkdir -p /opt/portal/static/downloads && sudo chown -R ubuntu:ubuntu /opt/portal"
$SCP -r portal/* ubuntu@${WG_IP}:/opt/portal/

# Install dependencies
echo -e "${YELLOW}Installing Python dependencies and nginx...${NC}"
$SSH "bash -s" << 'REMOTE'
export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -y -q
sudo apt-get install -y -q python3-pip python3-venv nginx certbot python3-certbot-nginx
python3 -m venv /opt/portal/venv
/opt/portal/venv/bin/pip install -q -r /opt/portal/requirements.txt
REMOTE

# Generate admin password hash and write env file
echo -e "${YELLOW}Writing portal environment config...${NC}"
# Save plaintext before hashing — only recoverable copy
$SSH "sudo tee /opt/portal/instructor-credentials.txt > /dev/null" << EOF
Username: DEV\matthew.wolfe
Password: ${ADMIN_PASSWORD}
EOF
$SSH "sudo chmod 600 /opt/portal/instructor-credentials.txt"

ADMIN_HASH=$($SSH "/opt/portal/venv/bin/python3 -c \"import bcrypt,sys; print(bcrypt.hashpw(sys.argv[1].encode(), bcrypt.gensalt()).decode())\" '$ADMIN_PASSWORD'")
PORTAL_SECRET=$($SSH "python3 -c 'import secrets; print(secrets.token_hex(32))'")

$SSH "sudo tee /opt/portal/.env > /dev/null" << EOF
PORTAL_SECRET_KEY=${PORTAL_SECRET}
ADMIN_USERNAME=HMFIC
ADMIN_PASSWORD_HASH=${ADMIN_HASH}
EOF
$SSH "sudo chmod 600 /opt/portal/.env"

# Initialise DB and seed students
echo -e "${YELLOW}Initialising database and creating ${NUM_STUDENTS} student accounts...${NC}"
$SSH "cd /opt/portal && PORTAL_SECRET_KEY=${PORTAL_SECRET} ADMIN_PASSWORD_HASH=${ADMIN_HASH} \
    /opt/portal/venv/bin/python3 app.py init ${NUM_STUDENTS}"

# Write systemd service
echo -e "${YELLOW}Installing gunicorn systemd service...${NC}"
$SSH "sudo tee /etc/systemd/system/portal.service > /dev/null" << 'EOF'
[Unit]
Description=SuperRange Student Portal
After=network.target

[Service]
User=ubuntu
WorkingDirectory=/opt/portal
EnvironmentFile=/opt/portal/.env
ExecStart=/opt/portal/venv/bin/gunicorn -w 2 -b 127.0.0.1:5000 app:app
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
$SSH "sudo systemctl daemon-reload && sudo systemctl enable portal && sudo systemctl restart portal"
$SSH "echo 'ubuntu ALL=(ALL) NOPASSWD: /usr/bin/wg' | sudo tee /etc/sudoers.d/portal-wg && sudo chmod 440 /etc/sudoers.d/portal-wg"

# Write nginx config
echo -e "${YELLOW}Configuring nginx...${NC}"
$SSH "sudo tee /etc/nginx/sites-available/portal > /dev/null" << NGINXEOF
server {
    listen 80;
    server_name ${DOMAIN};
    location /.well-known/acme-challenge/ { root /var/www/html; }
    location / { return 301 https://\$host\$request_uri; }
}

server {
    listen 443 ssl;
    server_name ${DOMAIN};

    ssl_certificate     /etc/letsencrypt/live/${DOMAIN}/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/${DOMAIN}/privkey.pem;
    include             /etc/letsencrypt/options-ssl-nginx.conf;
    ssl_dhparam         /etc/letsencrypt/ssl-dhparams.pem;

    client_max_body_size 50M;

    location /bossman {
        proxy_pass       http://127.0.0.1:5000;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
    }

    location / {
        proxy_pass       http://127.0.0.1:5000;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
    }
}
NGINXEOF

$SSH "sudo ln -sf /etc/nginx/sites-available/portal /etc/nginx/sites-enabled/portal"
$SSH "sudo rm -f /etc/nginx/sites-enabled/default"


# Get Let's Encrypt certificate
echo -e "${YELLOW}Obtaining Let's Encrypt certificate for ${DOMAIN}...${NC}"
echo -e "${YELLOW}Make sure DNS for ${DOMAIN} already points to ${WG_IP}${NC}"
$SSH "sudo certbot --nginx -d ${DOMAIN} --non-interactive --agree-tos -m admin@${DOMAIN} --redirect"

$SSH "sudo nginx -t && sudo systemctl reload nginx"

echo -e "${GREEN}Portal deployed successfully.${NC}"
echo -e "${YELLOW}  Student login   : https://${DOMAIN}/studentlogin${NC}"
echo -e "${YELLOW}  Instructor panel: https://${DOMAIN}/bossman${NC}"
echo -e "${YELLOW}  Instructor creds: ssh -i ${SSH_KEY_PATH} ubuntu@${WG_IP} sudo cat /opt/portal/instructor-credentials.txt${NC}"
echo -e "${YELLOW}  Student passwords: /opt/portal/student-passwords.txt${NC}"
echo -e ""
echo -e "${YELLOW}Copy student passwords from server:${NC}"
echo -e "  scp -i ${SSH_KEY_PATH} ubuntu@${WG_IP}:/opt/portal/student-passwords.txt ./"
