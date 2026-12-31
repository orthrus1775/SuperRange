#!/bin/bash

# SSHs into the WireGuard server and downloads all per-student .conf files.
# Usage: ./scripts/fetch-wg-configs.sh <path-to-ssh-private-key>
# Output: configs/wireguard/studentN.conf

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

set -e

SHARED_STATE_FILE="shared-infra-state.json"
SSH_KEY="${1:-}"
OUTPUT_DIR="configs/wireguard"

if [ -z "$SSH_KEY" ]; then
    echo -e "${RED}Usage: $0 <path-to-ssh-private-key>${NC}"
    exit 1
fi

if [ ! -f "$SHARED_STATE_FILE" ]; then
    echo -e "${RED}No shared infra state found at ${SHARED_STATE_FILE}.${NC}"
    exit 1
fi

WG_IP=$(jq -r '.wireguard_public_ip' "$SHARED_STATE_FILE")
NUM_RANGES=$(jq -r '.num_ranges' "$SHARED_STATE_FILE")

mkdir -p "$OUTPUT_DIR"

echo -e "${YELLOW}Waiting for WireGuard server bootstrap at ${WG_IP}...${NC}"

# Poll until student1.conf exists on the server (max 3 min)
for attempt in $(seq 1 18); do
    if ssh -o StrictHostKeyChecking=no \
           -o ConnectTimeout=10 \
           -o BatchMode=yes \
           -i "$SSH_KEY" \
           ubuntu@${WG_IP} \
           "test -f /etc/wireguard/clients/student1.conf" 2>/dev/null; then
        echo -e "${GREEN}WireGuard server ready.${NC}"
        break
    fi
    echo -e "${YELLOW}  Attempt ${attempt}/18 — retrying in 10s...${NC}"
    sleep 10
    if [ "$attempt" -eq 18 ]; then
        echo -e "${RED}Timed out waiting for WireGuard bootstrap. Check server logs.${NC}"
        exit 1
    fi
done

echo -e "${GREEN}Downloading ${NUM_RANGES} client config(s)...${NC}"

for i in $(seq 1 ${NUM_RANGES}); do
    scp -q \
        -o StrictHostKeyChecking=no \
        -i "$SSH_KEY" \
        ubuntu@${WG_IP}:/etc/wireguard/clients/student${i}.conf \
        "${OUTPUT_DIR}/student${i}.conf"
done

echo -e "${GREEN}Done. Configs saved to ${OUTPUT_DIR}/${NC}"
echo -e "${YELLOW}Distribute studentN.conf to student N. They import it into their WireGuard client${NC}"
echo -e "${YELLOW}(Windows/Mac/Linux/iOS/Android — all support .conf import).${NC}"
echo -e "${YELLOW}After connecting, they reach their range at 192.168.N.0/24.${NC}"
