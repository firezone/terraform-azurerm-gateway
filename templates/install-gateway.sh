#!/bin/bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
# Wait for apt locks that other agents hold, and retry failed downloads.
cat >/etc/apt/apt.conf.d/99-firezone <<'APT'
DPkg::Lock::Timeout "300";
Acquire::Retries "5";
APT
apt-get update
apt-get install -y ca-certificates curl gpg logrotate rsyslog

# The firezone-archive-keyring package takes over this file, so key changes reach the Gateway.
curl -fsSL https://artifacts.firezone.dev/apt/key.gpg | gpg --dearmor -o /usr/share/keyrings/firezone-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/firezone-archive-keyring.gpg] https://artifacts.firezone.dev/apt/ ${firezone_apt_distribution} main" >/etc/apt/sources.list.d/firezone.list
apt-get update
apt-get install -y ${firezone_package} firezone-archive-keyring

%{ if firezone_token_secret_id != null ~}
apt-get install -y jq

# Read the token from Key Vault with the managed identity every time the
# Gateway starts, so updating the secret and restarting the Gateway rotates it.
cat >/usr/local/bin/firezone-gateway-fetch-token <<'SCRIPT'
#!/bin/bash
set -euo pipefail

readonly SECRET_ID="${firezone_token_secret_id}"
readonly IMDS="http://169.254.169.254/metadata/identity/oauth2/token?api-version=2018-02-01&resource=https://vault.azure.net&msi_res_id=${token_secret_identity_id}"

# Retries cover IMDS, DNS or role assignments that are not ready yet at first boot.
curl_opts=(-fsS --max-time 10 --retry 5 --retry-delay 3 --retry-all-errors)

access_token=$(curl "$${curl_opts[@]}" -H Metadata:true "$IMDS" | jq -er .access_token)

# Send the bearer token on stdin so it does not show in the process list.
token=$(curl "$${curl_opts[@]}" -H @- "$${SECRET_ID%/}?api-version=7.4" \
  <<<"Authorization: Bearer $access_token" | jq -er .value)

tmp=$(mktemp /etc/firezone/gateway-token.XXXXXX)
chmod 0400 "$tmp"
printf '%s\n' "$token" >"$tmp"
mv -f "$tmp" /etc/firezone/gateway-token
SCRIPT
chmod 0755 /usr/local/bin/firezone-gateway-fetch-token

install -d /etc/systemd/system/firezone-gateway.service.d
cat >/etc/systemd/system/firezone-gateway.service.d/token.conf <<'CONF'
[Service]
ExecStartPre=+/usr/local/bin/firezone-gateway-fetch-token
CONF
systemctl daemon-reload
%{ else ~}
printf '%s\n' "${firezone_token}" >/etc/firezone/gateway-token
chown root:root /etc/firezone/gateway-token
chmod 0400 /etc/firezone/gateway-token
%{ endif ~}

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

# Bound the disk space that logs use. Do this before the Gateway starts:
# restarting journald cuts the log stream of services that are already running.
install -d /etc/systemd/journald.conf.d /etc/systemd/system/logrotate.timer.d
cat >/etc/systemd/journald.conf.d/firezone.conf <<'CONF'
[Journal]
SystemMaxUse=256M
SystemKeepFree=1G
RuntimeMaxUse=64M
CONF
systemctl restart systemd-journald

cat >/etc/logrotate.d/rsyslog <<'CONF'
/var/log/syslog
/var/log/mail.log
/var/log/kern.log
/var/log/auth.log
/var/log/user.log
/var/log/cron.log
{
    daily
    maxsize 100M
    rotate 4
    compress
    delaycompress
    missingok
    notifempty
    create 0640 syslog adm
    sharedscripts
    postrotate
        /usr/lib/rsyslog/rsyslog-rotate
    endscript
}
CONF

# maxsize only takes effect when logrotate runs, so run it every five minutes.
cat >/etc/systemd/system/logrotate.timer.d/frequency.conf <<'CONF'
[Timer]
OnCalendar=
OnCalendar=*:0/5
RandomizedDelaySec=0
AccuracySec=30s
CONF
systemctl daemon-reload
systemctl restart logrotate.timer

systemctl enable --now firezone-gateway
%{ if auto_upgrade_schedule != null ~}

if firezone-gateway auto-upgrade --help >/dev/null 2>&1; then
  firezone-gateway auto-upgrade enable --schedule '${auto_upgrade_schedule}'
else
cat >/etc/systemd/system/firezone-gateway-upgrade.service <<'UNIT'
[Unit]
Description=Upgrade the Firezone Gateway
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
Environment=DEBIAN_FRONTEND=noninteractive
ExecStart=/bin/sh -c 'apt-get update && apt-get install -y firezone-gateway firezone-archive-keyring'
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
fi
%{ endif ~}
%{ if swap_size_gb > 0 ~}

fallocate -l ${swap_size_gb}G /swapfile
chmod 0600 /swapfile
mkswap /swapfile
swapon /swapfile
echo '/swapfile none swap sw 0 0' >>/etc/fstab
%{ endif ~}
%{ for command in additional_startup_commands ~}

${command}
%{ endfor ~}
