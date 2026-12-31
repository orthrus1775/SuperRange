#!/bin/bash
# generate-dashboard.sh - Generate a dashboard for all deployed ranges

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

DASHBOARD_DIR="./dashboard"
SHARED_STATE_FILE="shared-infra-state.json"

mkdir -p "$DASHBOARD_DIR"

# Discover all deployed ranges by scanning ranges/ for valid config files
RANGES=()
if [ -d "ranges" ]; then
    for dir in ranges/range*/; do
        range_id="${dir#ranges/range}"
        range_id="${range_id%/}"
        if [ -f "${dir}range-config.json" ]; then
            RANGES+=("$range_id")
        fi
    done
fi

# Sort numerically
IFS=$'\n' RANGES=($(sort -n <<<"${RANGES[*]}")); unset IFS

# WireGuard server public IP from shared infra state if available
WG_SERVER_IP="(deploy shared infra to get IP)"
if [ -f "$SHARED_STATE_FILE" ]; then
    WG_SERVER_IP=$(jq -r '.wireguard_public_ip // "(not deployed)"' "$SHARED_STATE_FILE")
fi

echo -e "${GREEN}Generating dashboard for ${#RANGES[@]} range(s)...${NC}"

cat > "${DASHBOARD_DIR}/index.html" <<HTMLEOF
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>SuperRange Dashboard</title>
    <style>
        * { box-sizing: border-box; }
        body { font-family: Arial, sans-serif; line-height: 1.5; max-width: 1200px; margin: 0 auto; padding: 20px; color: #333; background: #f4f6f8; }
        h1 { color: #1a252f; margin-bottom: 4px; }
        .meta { color: #666; font-size: 14px; margin-bottom: 24px; }
        .infra-banner { background: #1a252f; color: #fff; border-radius: 6px; padding: 14px 18px; margin-bottom: 24px; font-size: 14px; }
        .infra-banner strong { color: #58d68d; }
        .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(520px, 1fr)); gap: 20px; }
        .card { background: #fff; border-radius: 6px; border: 1px solid #dde1e7; padding: 18px; }
        .card-header { display: flex; justify-content: space-between; align-items: center; border-bottom: 1px solid #eee; padding-bottom: 10px; margin-bottom: 14px; }
        .card-header h2 { margin: 0; font-size: 17px; color: #1a252f; }
        .badge { display: inline-block; padding: 2px 10px; border-radius: 12px; font-size: 12px; font-weight: bold; }
        .badge-deployed { background: #d4edda; color: #155724; }
        .badge-pending  { background: #fff3cd; color: #856404; }
        .badge-failed   { background: #f8d7da; color: #721c24; }
        table { width: 100%; border-collapse: collapse; font-size: 13px; margin-bottom: 12px; }
        th { background: #f2f4f7; text-align: left; padding: 6px 8px; font-size: 12px; color: #555; }
        td { padding: 6px 8px; border-bottom: 1px solid #f0f0f0; }
        td:first-child { font-weight: bold; width: 38%; }
        .wg-box { background: #eaf4fb; border: 1px solid #aed6f1; border-radius: 4px; padding: 10px 12px; font-size: 13px; margin-bottom: 10px; }
        .wg-box code { background: #d6eaf8; padding: 1px 5px; border-radius: 3px; font-size: 12px; }
        .section-title { font-size: 13px; font-weight: bold; color: #555; margin: 12px 0 6px; text-transform: uppercase; letter-spacing: .4px; }
        .docs-link { font-size: 13px; }
        .footer { margin-top: 32px; text-align: center; font-size: 13px; color: #999; }
        @media (max-width: 600px) { .grid { grid-template-columns: 1fr; } }
    </style>
</head>
<body>
    <h1>SuperRange Dashboard</h1>
    <div class="meta">Generated: $(date -u +"%Y-%m-%d %H:%M UTC") &nbsp;|&nbsp; Ranges deployed: ${#RANGES[@]}</div>

    <div class="infra-banner">
        WireGuard server: <strong>${WG_SERVER_IP}:51820</strong>
        &nbsp;&mdash;&nbsp; Student configs in <code>configs/wireguard/studentN.conf</code>
        &nbsp;&mdash;&nbsp; Run <code>./scripts/fetch-wg-configs.sh &lt;ssh-key&gt;</code> to download
    </div>

    <div class="grid">
HTMLEOF

if [ ${#RANGES[@]} -eq 0 ]; then
    echo '        <p>No deployed ranges found. Run <code>./deploy-all-ranges.sh</code> to get started.</p>' >> "${DASHBOARD_DIR}/index.html"
fi

for RANGE_ID in "${RANGES[@]}"; do
    CONFIG_FILE="ranges/range${RANGE_ID}/range-config.json"
    DOCS_DIR="ranges/range${RANGE_ID}/docs"

    RANGE_NUM=$(jq -r '.range_number' "$CONFIG_FILE")
    AWS_REGION=$(jq -r '.aws_region' "$CONFIG_FILE")
    GOAD_NETWORK=$(jq -r '.goad_network' "$CONFIG_FILE")
    ENABLE_DESKTOP=$(jq -r '.desktop_environment.enabled' "$CONFIG_FILE")
    ENABLE_RDP=$(jq -r '.rdp_access.enabled' "$CONFIG_FILE")
    WG_TUNNEL_IP=$(jq -r '.wireguard.tunnel_ip // "172.16.100.'$((RANGE_NUM + 1))'"' "$CONFIG_FILE")
    PEERING_ID=$(jq -r '.vpc_peering_id // ""' "$CONFIG_FILE")

    # Derive status badge
    RANGE_STATUS="deployed"
    if [ -n "$PEERING_ID" ]; then
        STATUS_BADGE='<span class="badge badge-deployed">VPC Peered</span>'
    else
        STATUS_BADGE='<span class="badge badge-pending">No Peering</span>'
    fi

    DC1_IP="192.168.${RANGE_NUM}.10"
    DC2_IP="192.168.${RANGE_NUM}.11"
    SRV_IP="192.168.${RANGE_NUM}.22"
    WS01_IP="192.168.${RANGE_NUM}.31"
    AB1_IP="192.168.${RANGE_NUM}.50"
    AB2_IP="192.168.${RANGE_NUM}.51"
    AB3_IP="192.168.${RANGE_NUM}.52"

    cat >> "${DASHBOARD_DIR}/index.html" <<CARDEOF
        <div class="card">
            <div class="card-header">
                <h2>Range ${RANGE_ID} &nbsp;<small style="font-weight:normal;color:#888;">${GOAD_NETWORK}</small></h2>
                ${STATUS_BADGE}
            </div>

            <div class="wg-box">
                <strong>WireGuard:</strong> give student <code>student${RANGE_NUM}.conf</code>
                &nbsp;&mdash;&nbsp; tunnel IP <code>${WG_TUNNEL_IP}</code>
                &nbsp;&mdash;&nbsp; routes to <code>${GOAD_NETWORK}</code>
            </div>

            <div class="section-title">Configuration</div>
            <table>
                <tr><th>AWS Region</th><td>${AWS_REGION}</td></tr>
                <tr><th>GOAD Network</th><td>${GOAD_NETWORK}</td></tr>
                <tr><th>Desktop</th><td>$([ "$ENABLE_DESKTOP" == "true" ] && echo "Enabled" || echo "Disabled")</td></tr>
                <tr><th>RDP</th><td>$([ "$ENABLE_RDP" == "true" ] && echo "Enabled" || echo "Disabled")</td></tr>
                <tr><th>VPC Peering</th><td>$([ -n "$PEERING_ID" ] && echo "$PEERING_ID" || echo "Not configured")</td></tr>
            </table>

            <div class="section-title">GOAD-Light — Administrator / Password123!</div>
            <table>
                <tr><th>kingslanding (DC1)</th><td>${DC1_IP}</td></tr>
                <tr><th>winterfell (DC2)</th><td>${DC2_IP}</td></tr>
                <tr><th>castelblack (SRV)</th><td>${SRV_IP}</td></tr>
                <tr><th>desktop (WS01)</th><td>${WS01_IP}</td></tr>
            </table>

            <div class="section-title">Attackboxes — attacker / GoCyber2025!!</div>
            <table>
                <tr><th>attackbox-1</th><td>${AB1_IP}</td></tr>
                <tr><th>attackbox-2</th><td>${AB2_IP}</td></tr>
                <tr><th>attackbox-3</th><td>${AB3_IP}</td></tr>
            </table>
CARDEOF

    if [ -d "$DOCS_DIR" ]; then
        cat >> "${DASHBOARD_DIR}/index.html" <<DOCSEOF
            <div class="docs-link">
                <a href="../${DOCS_DIR}/README.md" target="_blank">Documentation</a>
                &nbsp;&nbsp;
                <a href="../${DOCS_DIR}/cheatsheet.md" target="_blank">Cheat Sheet</a>
            </div>
DOCSEOF
    fi

    echo '        </div>' >> "${DASHBOARD_DIR}/index.html"
done

cat >> "${DASHBOARD_DIR}/index.html" <<FOOTEREOF
    </div>
    <div class="footer">SuperRange &mdash; Generated $(date -u +"%Y-%m-%d %H:%M UTC")</div>
</body>
</html>
FOOTEREOF

echo -e "${GREEN}Dashboard generated: ${DASHBOARD_DIR}/index.html${NC}"
