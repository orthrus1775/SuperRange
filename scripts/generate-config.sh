#!/bin/bash

# Colors for output
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

set -e
trap 'echo -e "${RED}Error: Command failed at line $LINENO${NC}"; exit 1' ERR

if [ $# -lt 1 ]; then
    echo -e "${RED}Error: Range ID is required.${NC}"
    echo -e "Usage: $0 <range_id>"
    exit 1
fi

RANGE_ID="$1"
RANGE_DIR="ranges/range${RANGE_ID}"
CONFIG_FILE="${RANGE_DIR}/range-config.json"
SHARED_STATE_FILE="shared-infra-state.json"

AWS_REGION=${TF_VAR_aws_region:-us-east-1}
AWS_KEY_PAIR=${TF_VAR_aws_key_pair:-"default"}
AWS_ZONE=${TF_VAR_aws_zone:-us-east-1a}

mkdir -p "$RANGE_DIR"

echo -e "${GREEN}Generating configuration for Range ${RANGE_ID}...${NC}"

# GOAD internal subnet for this range
GOAD_NETWORK="192.168.${RANGE_ID}.0/24"

# WireGuard tunnel IP for this student (server=172.16.100.1, students start at .2)
WG_TUNNEL_IP="172.16.100.$((RANGE_ID + 1))"

# Pull shared VPC info if available
SHARED_VPC_ID=""
SHARED_SUBNET_ID=""
if [ -f "$SHARED_STATE_FILE" ]; then
    SHARED_VPC_ID=$(jq -r '.vpc_id // ""' "$SHARED_STATE_FILE")
    SHARED_SUBNET_ID=$(jq -r '.subnet_id // ""' "$SHARED_STATE_FILE")
fi

cat > "$CONFIG_FILE" <<EOF
{
  "range_id": "range${RANGE_ID}",
  "range_number": ${RANGE_ID},
  "aws_region": "${AWS_REGION}",
  "aws_zone": "${AWS_ZONE}",
  "aws_key_pair": "${AWS_KEY_PAIR}",
  "goad_network": "${GOAD_NETWORK}",
  "shared_vpc_id": "${SHARED_VPC_ID}",
  "shared_subnet_id": "${SHARED_SUBNET_ID}",
  "wireguard": {
    "tunnel_ip": "${WG_TUNNEL_IP}",
    "range_subnet": "${GOAD_NETWORK}"
  },
  "desktop_environment": {
    "enabled": true,
    "type": "xfce"
  },
  "rdp_access": {
    "enabled": true,
    "port": 3389
  },
  "attackboxes": {
    "count": 3,
    "instance_type": "t2.xlarge",
    "ubuntu_version": "24.04",
    "username": "ubuntu",
    "password": "Password123!",
    "ip_start": 50,
    "tools": [
      "nmap",
      "metasploit-framework",
      "wireshark",
      "burpsuite",
      "gobuster",
      "exploitdb",
      "bloodhound",
      "powershell-empire",
      "proxychains",
      "python3-pip",
      "git"
    ]
  },
  "tags": {
    "Project": "SuperRange",
    "Environment": "Training",
    "RangeID": "range${RANGE_ID}"
  },
  "created_at": "$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
}
EOF

echo -e "${GREEN}Configuration generated for Range ${RANGE_ID} at ${CONFIG_FILE}${NC}"
