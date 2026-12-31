#!/bin/bash

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

set -e
trap 'echo -e "${RED}Error at line $LINENO${NC}"; exit 1' ERR

SHARED_STATE_FILE="shared-infra-state.json"
TERRAFORM_VPC_DIR="terraform/shared-vpc"
TERRAFORM_WG_DIR="terraform/wireguard"
TERRAFORM_ANSIBLE_DIR="terraform/ansible-controller"

if [ -z "$TF_VAR_aws_key_pair" ]; then
    echo -e "${RED}Error: TF_VAR_aws_key_pair must be set before running this script.${NC}"
    exit 1
fi

AWS_REGION=${TF_VAR_aws_region:-us-east-1}
AWS_ZONE=${TF_VAR_aws_zone:-us-east-1a}
NUM_RANGES=${NUM_RANGES:-30}

# Deploy shared hub VPC
echo -e "${GREEN}Deploying shared hub VPC...${NC}"
cd "$TERRAFORM_VPC_DIR"
terraform init -input=false
terraform apply -auto-approve \
    -var "aws_region=${AWS_REGION}" \
    -var "aws_zone=${AWS_ZONE}"

VPC_ID=$(terraform output -raw vpc_id)
SUBNET_ID=$(terraform output -raw subnet_id)
ROUTE_TABLE_ID=$(terraform output -raw route_table_id)
VPC_CIDR=$(terraform output -raw vpc_cidr)
cd - > /dev/null

# Deploy WireGuard server into the hub VPC
echo -e "${GREEN}Deploying WireGuard server (t3.medium)...${NC}"
cd "$TERRAFORM_WG_DIR"
terraform init -input=false
terraform apply -auto-approve \
    -var "aws_region=${AWS_REGION}" \
    -var "vpc_id=${VPC_ID}" \
    -var "subnet_id=${SUBNET_ID}" \
    -var "aws_key_name=${TF_VAR_aws_key_pair}" \
    -var "num_ranges=${NUM_RANGES}"

WG_PUBLIC_IP=$(terraform output -raw public_ip)
WG_INSTANCE_ID=$(terraform output -raw instance_id)
cd - > /dev/null

# Deploy Ansible controller into the hub VPC
echo -e "${GREEN}Deploying Ansible controller (t3.small)...${NC}"
cd "$TERRAFORM_ANSIBLE_DIR"
terraform init -input=false
terraform apply -auto-approve \
    -var "aws_region=${AWS_REGION}" \
    -var "vpc_id=${VPC_ID}" \
    -var "subnet_id=${SUBNET_ID}" \
    -var "aws_key_name=${TF_VAR_aws_key_pair}"

ANSIBLE_PUBLIC_IP=$(terraform output -raw public_ip)
ANSIBLE_INSTANCE_ID=$(terraform output -raw instance_id)
cd - > /dev/null

# Save state for use by range deploy and peering scripts
cat > "$SHARED_STATE_FILE" <<EOF
{
  "vpc_id": "${VPC_ID}",
  "subnet_id": "${SUBNET_ID}",
  "route_table_id": "${ROUTE_TABLE_ID}",
  "vpc_cidr": "${VPC_CIDR}",
  "wireguard_public_ip": "${WG_PUBLIC_IP}",
  "wireguard_instance_id": "${WG_INSTANCE_ID}",
  "ansible_public_ip": "${ANSIBLE_PUBLIC_IP}",
  "ansible_instance_id": "${ANSIBLE_INSTANCE_ID}",
  "aws_region": "${AWS_REGION}",
  "aws_key_pair": "${TF_VAR_aws_key_pair}",
  "num_ranges": ${NUM_RANGES}
}
EOF

echo -e "${GREEN}Shared infrastructure deployed.${NC}"
echo -e "${YELLOW}  Hub VPC:            ${VPC_ID} (${VPC_CIDR})${NC}"
echo -e "${YELLOW}  WireGuard server:   ${WG_PUBLIC_IP}:51820${NC}"
echo -e "${YELLOW}  Ansible controller: ${ANSIBLE_PUBLIC_IP}${NC}"
echo -e "${YELLOW}  State saved to:     ${SHARED_STATE_FILE}${NC}"
echo -e ""
echo -e "${YELLOW}Wait ~2 minutes for WireGuard to finish bootstrapping, then run:${NC}"
echo -e "${YELLOW}  ./scripts/fetch-wg-configs.sh <path-to-ssh-key>${NC}"
