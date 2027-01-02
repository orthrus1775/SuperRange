#!/bin/bash

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

set -e
trap 'echo -e "${RED}Error at line $LINENO${NC}"; exit 1' ERR

SHARED_STATE_FILE="shared-infra-state.json"

if [ ! -f "$SHARED_STATE_FILE" ]; then
    echo -e "${RED}No shared infra state found at ${SHARED_STATE_FILE}. Nothing to destroy.${NC}"
    exit 0
fi

AWS_REGION=$(jq -r '.aws_region' "$SHARED_STATE_FILE")
VPC_ID=$(jq -r '.vpc_id' "$SHARED_STATE_FILE")
SUBNET_ID=$(jq -r '.subnet_id' "$SHARED_STATE_FILE")
AWS_KEY_PAIR=$(jq -r '.aws_key_pair' "$SHARED_STATE_FILE")
NUM_RANGES=$(jq -r '.num_ranges' "$SHARED_STATE_FILE")

echo -e "${RED}WARNING: This will destroy the Ansible controller, WireGuard server, and hub VPC.${NC}"
echo -e "${RED}All student VPN access will be lost. Destroy all ranges first.${NC}"
if [ "${1}" != "--yes" ]; then
    read -p "Proceed? (y/n): " confirm
    if [ "$confirm" != "y" ]; then
        echo -e "${YELLOW}Cancelled.${NC}"
        exit 0
    fi
fi

echo -e "${YELLOW}Destroying Ansible controller...${NC}"
cd terraform/ansible-controller
terraform destroy -auto-approve \
    -var "aws_region=${AWS_REGION}" \
    -var "vpc_id=${VPC_ID}" \
    -var "subnet_id=${SUBNET_ID}" \
    -var "aws_key_name=${AWS_KEY_PAIR}"
cd - > /dev/null

echo -e "${YELLOW}Destroying WireGuard server...${NC}"
cd terraform/wireguard
terraform destroy -auto-approve \
    -var "aws_region=${AWS_REGION}" \
    -var "vpc_id=${VPC_ID}" \
    -var "subnet_id=${SUBNET_ID}" \
    -var "aws_key_name=${AWS_KEY_PAIR}" \
    -var "num_ranges=${NUM_RANGES}"
cd - > /dev/null

echo -e "${YELLOW}Destroying shared hub VPC...${NC}"
cd terraform/shared-vpc
terraform destroy -auto-approve \
    -var "aws_region=${AWS_REGION}"
cd - > /dev/null

rm -f "$SHARED_STATE_FILE"
echo -e "${GREEN}Shared infrastructure destroyed.${NC}"
