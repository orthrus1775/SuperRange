#!/bin/bash

# Creates VPC peering between the shared hub VPC and a range's GOAD VPC.
# Called by deploy-goad.sh after GOAD finishes deploying.

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

set -e
trap 'echo -e "${RED}Error at line $LINENO${NC}"; exit 1' ERR

if [ $# -lt 1 ]; then
    echo -e "${RED}Usage: $0 <range_id>${NC}"
    exit 1
fi

RANGE_ID="$1"
SHARED_STATE_FILE="shared-infra-state.json"
CONFIG_FILE="ranges/range${RANGE_ID}/range-config.json"

if [ ! -f "$SHARED_STATE_FILE" ]; then
    echo -e "${RED}Shared infra state not found. Run deploy-shared-infra.sh first.${NC}"
    exit 1
fi

HUB_VPC_ID=$(jq -r '.vpc_id' "$SHARED_STATE_FILE")
HUB_RT_ID=$(jq -r '.route_table_id' "$SHARED_STATE_FILE")
HUB_VPC_CIDR=$(jq -r '.vpc_cidr' "$SHARED_STATE_FILE")
AWS_REGION=$(jq -r '.aws_region' "$SHARED_STATE_FILE")

echo -e "${GREEN}Setting up VPC peering for Range ${RANGE_ID}...${NC}"

# Locate the GOAD VPC by the tag Name=Range-<id>* that deploy-goad.sh injects
RANGE_VPC_ID=$(aws ec2 describe-vpcs \
    --region "$AWS_REGION" \
    --filters "Name=tag:Name,Values=Range-${RANGE_ID}*" \
    --query "Vpcs[0].VpcId" \
    --output text)

if [ -z "$RANGE_VPC_ID" ] || [ "$RANGE_VPC_ID" = "None" ]; then
    echo -e "${RED}Could not find GOAD VPC tagged Name=Range-${RANGE_ID}*.${NC}"
    echo -e "${RED}Check GOAD tags or update the filter in this script.${NC}"
    exit 1
fi

RANGE_VPC_CIDR=$(aws ec2 describe-vpcs \
    --region "$AWS_REGION" \
    --vpc-ids "$RANGE_VPC_ID" \
    --query "Vpcs[0].CidrBlock" \
    --output text)

# Main route table of the range VPC
RANGE_RT_ID=$(aws ec2 describe-route-tables \
    --region "$AWS_REGION" \
    --filters "Name=vpc-id,Values=${RANGE_VPC_ID}" \
              "Name=association.main,Values=true" \
    --query "RouteTables[0].RouteTableId" \
    --output text)

echo -e "${YELLOW}  Hub VPC:   ${HUB_VPC_ID} (${HUB_VPC_CIDR})${NC}"
echo -e "${YELLOW}  Range VPC: ${RANGE_VPC_ID} (${RANGE_VPC_CIDR})${NC}"

# Create peering connection
PEERING_ID=$(aws ec2 create-vpc-peering-connection \
    --region "$AWS_REGION" \
    --vpc-id "$HUB_VPC_ID" \
    --peer-vpc-id "$RANGE_VPC_ID" \
    --query "VpcPeeringConnection.VpcPeeringConnectionId" \
    --output text)

echo -e "${YELLOW}  Peering ID: ${PEERING_ID}${NC}"

# Accept immediately (same AWS account)
aws ec2 accept-vpc-peering-connection \
    --region "$AWS_REGION" \
    --vpc-peering-connection-id "$PEERING_ID" > /dev/null

# Wait for active state
echo -e "${YELLOW}  Waiting for peering to become active...${NC}"
aws ec2 wait vpc-peering-connection-exists \
    --region "$AWS_REGION" \
    --filters "Name=vpc-peering-connection-id,Values=${PEERING_ID}" \
              "Name=status-code,Values=active"

# Add route in hub: range CIDR → peering
aws ec2 create-route \
    --region "$AWS_REGION" \
    --route-table-id "$HUB_RT_ID" \
    --destination-cidr-block "$RANGE_VPC_CIDR" \
    --vpc-peering-connection-id "$PEERING_ID" > /dev/null

# Add route in range: hub CIDR → peering (lets range instances reach WireGuard server)
aws ec2 create-route \
    --region "$AWS_REGION" \
    --route-table-id "$RANGE_RT_ID" \
    --destination-cidr-block "$HUB_VPC_CIDR" \
    --vpc-peering-connection-id "$PEERING_ID" > /dev/null

# Persist peering info to range config for teardown
jq --arg pid "$PEERING_ID" \
   --arg rvpc "$RANGE_VPC_ID" \
   --arg rcidr "$RANGE_VPC_CIDR" \
   --arg rrt "$RANGE_RT_ID" \
   '. + {"vpc_peering_id": $pid, "range_vpc_id": $rvpc, "range_vpc_cidr": $rcidr, "range_rt_id": $rrt}' \
   "$CONFIG_FILE" > "${CONFIG_FILE}.tmp" && mv "${CONFIG_FILE}.tmp" "$CONFIG_FILE"

echo -e "${GREEN}VPC peering active for Range ${RANGE_ID}.${NC}"
