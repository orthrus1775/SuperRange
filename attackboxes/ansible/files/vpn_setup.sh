#!/bin/bash

# VPN setup is no longer handled on the attackbox.
#
# Student access is provided by a shared WireGuard server (t3.medium) deployed
# in the hub VPC. Each student receives a pre-generated WireGuard .conf file
# (configs/wireguard/studentN.conf) which routes their laptop into their range
# subnet (192.168.N.0/24) via VPC peering between the hub VPC and their GOAD VPC.
#
# To regenerate or fetch client configs after deployment:
#   ./scripts/fetch-wg-configs.sh <path-to-ssh-key>

echo "VPN is handled by the shared WireGuard server. No VPN setup needed on this attackbox."
