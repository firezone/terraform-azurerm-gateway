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
OTEL_RESOURCE_ATTRIBUTES=${otel_resource_attributes}
%{ if rust_backtrace != null ~}
RUST_BACKTRACE=${rust_backtrace}
%{ endif ~}
%{ if enable_flow_logs ~}
FIREZONE_FLOW_LOGS=true
%{ endif ~}
%{ if no_telemetry ~}
FIREZONE_NO_TELEMETRY=true
%{ endif ~}
ENV

systemctl enable --now firezone-gateway
%{ if auto_upgrade_schedule != null ~}

cat >/etc/systemd/system/firezone-gateway-upgrade.service <<'UNIT'
[Unit]
Description=Upgrade the Firezone Gateway
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
Environment=DEBIAN_FRONTEND=noninteractive
ExecStart=/bin/sh -c 'apt-get update && apt-get install -y firezone-gateway'
UNIT

cat >/etc/systemd/system/firezone-gateway-upgrade.timer <<'UNIT'
[Unit]
Description=Upgrade the Firezone Gateway on a schedule

[Timer]
OnCalendar=${auto_upgrade_schedule}

[Install]
WantedBy=timers.target
UNIT

systemctl daemon-reload
systemctl enable --now firezone-gateway-upgrade.timer
%{ endif ~}
%{ for command in additional_startup_commands ~}

${command}
%{ endfor ~}
