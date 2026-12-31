#!/bin/bash

# Removes VPC peering routes and deletes the peering connection for a range.
# Called by destroy-goad.sh before GOAD destroys its VPC.

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

if [ $# -lt 1 ]; then
    echo -e "${RED}Usage: $0 <range_id>${NC}"
    exit 1
fi

RANGE_ID="$1"
CONFIG_FILE="ranges/range${RANGE_ID}/range-config.json"
SHARED_STATE_FILE="shared-infra-state.json"

if [ ! -f "$CONFIG_FILE" ]; then
    exit 0
fi

PEERING_ID=$(jq -r '.vpc_peering_id // empty' "$CONFIG_FILE")
if [ -z "$PEERING_ID" ]; then
    echo -e "${YELLOW}No peering ID found for Range ${RANGE_ID}. Skipping.${NC}"
    exit 0
fi

AWS_REGION=$(jq -r '.aws_region' "$CONFIG_FILE")
HUB_RT_ID=$(jq -r '.route_table_id' "$SHARED_STATE_FILE")
RANGE_VPC_CIDR=$(jq -r '.range_vpc_cidr' "$CONFIG_FILE")
HUB_VPC_CIDR=$(jq -r '.vpc_cidr' "$SHARED_STATE_FILE")
RANGE_RT_ID=$(jq -r '.range_rt_id' "$CONFIG_FILE")

echo -e "${YELLOW}Removing VPC peering for Range ${RANGE_ID} (${PEERING_ID})...${NC}"

# Remove hub route to range
aws ec2 delete-route \
    --region "$AWS_REGION" \
    --route-table-id "$HUB_RT_ID" \
    --destination-cidr-block "$RANGE_VPC_CIDR" 2>/dev/null || true

# Remove range route to hub
aws ec2 delete-route \
    --region "$AWS_REGION" \
    --route-table-id "$RANGE_RT_ID" \
    --destination-cidr-block "$HUB_VPC_CIDR" 2>/dev/null || true

# Delete the peering connection
aws ec2 delete-vpc-peering-connection \
    --region "$AWS_REGION" \
    --vpc-peering-connection-id "$PEERING_ID" 2>/dev/null || true

# Remove peering fields from range config
jq 'del(.vpc_peering_id) | del(.range_vpc_id) | del(.range_vpc_cidr) | del(.range_rt_id)' \
    "$CONFIG_FILE" > "${CONFIG_FILE}.tmp" && mv "${CONFIG_FILE}.tmp" "$CONFIG_FILE"

echo -e "${GREEN}VPC peering removed for Range ${RANGE_ID}.${NC}"
