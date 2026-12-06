#!/bin/bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y ca-certificates curl gpg

install -d -m 0755 /etc/apt/keyrings
curl -fsSL https://artifacts.firezone.dev/apt/key.gpg | gpg --dearmor -o /etc/apt/keyrings/firezone.gpg
echo "deb [signed-by=/etc/apt/keyrings/firezone.gpg] https://artifacts.firezone.dev/apt/ ${firezone_apt_distribution} main" >/etc/apt/sources.list.d/firezone.list
apt-get update
apt-get install -y ${firezone_package}

printf '%s\n' "${firezone_token}" >/etc/firezone/gateway-token
chown root:root /etc/firezone/gateway-token
chmod 0400 /etc/firezone/gateway-token

cat >/etc/firezone/gateway-env <<'ENV'
FIREZONE_API_URL=${firezone_api_url}
FIREZONE_LOG_FORMAT=${log_format}
RUST_LOG=${log_level}
%{ if enable_flow_logs ~}
FIREZONE_FLOW_LOGS=true
%{ endif ~}
ENV

systemctl enable --now firezone-gateway
%{ for command in additional_startup_commands ~}

${command}
%{ endfor ~}
