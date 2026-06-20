#!/bin/bash
# =============================================================================
# FishNet — One-shot bootstrap for a fresh Amazon Linux 2023 EC2.
# Intended as EC2 user-data on launch.
# =============================================================================
set -euo pipefail
exec > >(tee /var/log/fishnet-bootstrap.log) 2>&1

echo "[$(date -Is)] Starting FishNet web server bootstrap"

# -- Patch + base packages -----------------------------------------------------
dnf update -y
dnf install -y httpd php php-mysqlnd mariadb105 git docker \
               amazon-cloudwatch-agent jq htop iotop sysstat chrony \
               policycoreutils-python-utils fail2ban

# -- Time / locale -------------------------------------------------------------
timedatectl set-timezone Asia/Kolkata
systemctl enable --now chronyd

# -- Users + dirs --------------------------------------------------------------
groupadd -f fishnet-app
groupadd -f fishnet-admin
id -u fishnet >/dev/null 2>&1 || \
    useradd -r -s /sbin/nologin -d /opt/fishnet -g fishnet-app fishnet

mkdir -p /opt/fishnet/{app,logs,config,backups,scripts}
chown -R fishnet:fishnet-app /opt/fishnet
chmod 750 /opt/fishnet
chmod 770 /opt/fishnet/logs

# -- SSH hardening -------------------------------------------------------------
sed -i \
    -e 's/^#\?Port .*/Port 2222/' \
    -e 's/^#\?PermitRootLogin.*/PermitRootLogin no/' \
    -e 's/^#\?PasswordAuthentication.*/PasswordAuthentication no/' \
    -e 's/^#\?MaxAuthTries.*/MaxAuthTries 3/' \
    /etc/ssh/sshd_config
systemctl reload sshd || true

# -- fail2ban ------------------------------------------------------------------
cat > /etc/fail2ban/jail.local <<'EOF'
[sshd]
enabled = true
port    = 2222
maxretry = 5
findtime = 600
bantime  = 3600
EOF
systemctl enable --now fail2ban

# -- Apache --------------------------------------------------------------------
systemctl enable --now httpd
cat > /etc/httpd/conf.d/fishnet.conf <<'EOF'
<VirtualHost *:80>
    ServerName app.fishnet.cloud
    DocumentRoot /var/www/html/fishnet
    ErrorLog /var/log/httpd/fishnet-error.log
    CustomLog /var/log/httpd/fishnet-access.log combined
    <Directory /var/www/html/fishnet>
        AllowOverride All
        Require all granted
    </Directory>
    Alias /healthz /var/www/html/fishnet/health.php
</VirtualHost>
EOF
mkdir -p /var/www/html/fishnet
echo "<?php echo 'OK'; ?>" > /var/www/html/fishnet/health.php
systemctl reload httpd

# -- Docker --------------------------------------------------------------------
systemctl enable --now docker
usermod -aG docker ec2-user || true

# -- CloudWatch agent ----------------------------------------------------------
cat > /opt/aws/amazon-cloudwatch-agent/etc/config.json <<'EOF'
{
  "agent": { "metrics_collection_interval": 60, "run_as_user": "root" },
  "metrics": {
    "namespace": "FishNet/EC2",
    "metrics_collected": {
      "mem":  { "measurement": ["mem_used_percent"] },
      "disk": { "measurement": ["used_percent"], "resources": ["*"] },
      "cpu":  { "measurement": ["cpu_usage_idle","cpu_usage_user","cpu_usage_system"], "totalcpu": true }
    },
    "append_dimensions": {
      "InstanceId": "${aws:InstanceId}",
      "AutoScalingGroupName": "${aws:AutoScalingGroupName}"
    }
  },
  "logs": {
    "logs_collected": {
      "files": { "collect_list": [
        { "file_path": "/var/log/httpd/fishnet-access.log", "log_group_name": "fishnet/web/access", "log_stream_name": "{instance_id}" },
        { "file_path": "/var/log/httpd/fishnet-error.log",  "log_group_name": "fishnet/web/error",  "log_stream_name": "{instance_id}" },
        { "file_path": "/opt/fishnet/logs/api.log",          "log_group_name": "fishnet/api",         "log_stream_name": "{instance_id}" },
        { "file_path": "/var/log/secure",                    "log_group_name": "fishnet/sys/auth",    "log_stream_name": "{instance_id}" }
      ]}
    }
  }
}
EOF

/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
    -a fetch-config -m ec2 -s -c file:/opt/aws/amazon-cloudwatch-agent/etc/config.json

# -- Cron jobs -----------------------------------------------------------------
cat > /etc/cron.d/fishnet <<'EOF'
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# Daily 02:00 — MySQL backup
0 2 * * * root /opt/fishnet/scripts/backup-mysql-to-s3.sh

# Every 4 hours — feed inventory check
0 */4 * * * fishnet /opt/fishnet/scripts/feed-inventory-check.sh

# Daily 06:00 — water quality summary
0 6 * * * fishnet /opt/fishnet/scripts/daily-water-quality-report.sh

# Daily 05:30 — disk health
30 5 * * * root /opt/fishnet/scripts/disk-health-check.sh

# Daily 04:00 — clean /tmp
0 4 * * * root find /tmp -type f -mtime +7 -delete
EOF
systemctl reload crond

echo "[$(date -Is)] Bootstrap complete"
