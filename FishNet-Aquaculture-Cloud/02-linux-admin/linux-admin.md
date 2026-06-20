# Linux Administration — FishNet Aquaculture Cloud Servers

Reference standards for all EC2 Linux instances in the FishNet platform (Amazon Linux 2023 / Ubuntu 22.04 LTS).

---

## 1. User & Group Strategy

| Group | Purpose | Members |
|---|---|---|
| `fishnet-admin` | Sudo, full server admin | DevOps engineers |
| `fishnet-deploy` | CI/CD deploy user | `jenkins`, `codedeploy` |
| `fishnet-app` | Application runtime | `apache`, `nodeapp` |
| `fishnet-audit` | Read-only log access | Compliance officers |

### Commands
```bash
# Create groups
sudo groupadd fishnet-admin
sudo groupadd fishnet-deploy
sudo groupadd fishnet-app
sudo groupadd fishnet-audit

# Create a sysadmin user
sudo useradd -m -s /bin/bash -G fishnet-admin,wheel utkarsh
sudo passwd utkarsh

# Application service account (no login shell)
sudo useradd -r -s /sbin/nologin -d /opt/fishnet -g fishnet-app fishnet

# Verify
id utkarsh
getent group fishnet-admin
```

### Sudoers (`/etc/sudoers.d/fishnet-admin`)
```
%fishnet-admin ALL=(ALL) NOPASSWD: ALL
%fishnet-deploy ALL=(ALL) NOPASSWD: /usr/bin/systemctl restart fishnet-*, /usr/bin/systemctl reload nginx
```

---

## 2. File Permissions

```bash
# Application directory
sudo mkdir -p /opt/fishnet/{app,logs,config,backups}
sudo chown -R fishnet:fishnet-app /opt/fishnet
sudo chmod 750 /opt/fishnet
sudo chmod 770 /opt/fishnet/logs

# Sensitive config (DB credentials, API keys)
sudo chmod 640 /opt/fishnet/config/db.conf
sudo chown fishnet:fishnet-app /opt/fishnet/config/db.conf

# SSH keys
chmod 700 ~/.ssh
chmod 600 ~/.ssh/authorized_keys

# Make compliance archive append-only (immutable for tampering protection)
sudo chattr +a /opt/fishnet/logs/compliance.log
```

Permission scheme:
- `rwx` for owner (`fishnet`)
- `r-x` for group (`fishnet-app`)
- `---` for others

---

## 3. Package Management

### Amazon Linux 2023 / RHEL family
```bash
sudo dnf update -y
sudo dnf install -y httpd php php-mysqlnd mariadb105 git docker
sudo dnf install -y htop iotop sysstat tcpdump net-tools
sudo dnf install -y amazon-cloudwatch-agent

# Search & info
dnf search nginx
dnf info httpd

# Remove
sudo dnf remove -y telnet  # always remove insecure tools
```

### Ubuntu 22.04
```bash
sudo apt update && sudo apt upgrade -y
sudo apt install -y nginx mysql-client php-fpm git docker.io
sudo apt install -y unattended-upgrades  # auto security patches
```

### Auto-patching (security only)
`/etc/dnf/automatic.conf`:
```
[commands]
upgrade_type = security
apply_updates = yes
```
```bash
sudo systemctl enable --now dnf-automatic.timer
```

---

## 4. Process Monitoring

```bash
# Live view — pre-installed
top
htop                                # colored, sortable
ps aux --sort=-%mem | head -20      # top memory consumers
ps -ef | grep apache

# I/O view
iotop -o                            # only processes doing I/O

# Network connections
ss -tulpn                           # who is listening
netstat -plant | grep ESTABLISHED

# Resource overview
vmstat 2 5
sar -u 1 10                         # CPU every 1s × 10
sar -r 1 10                         # memory
free -h
uptime

# Kill stuck processes
pkill -f stuck_process_name
kill -9 <PID>
```

### systemd service template (`/etc/systemd/system/fishnet-api.service`)
```ini
[Unit]
Description=FishNet API
After=network.target

[Service]
Type=simple
User=fishnet
WorkingDirectory=/opt/fishnet/app
ExecStart=/usr/bin/node server.js
Restart=on-failure
RestartSec=5
StandardOutput=append:/opt/fishnet/logs/api.log
StandardError=append:/opt/fishnet/logs/api-err.log

[Install]
WantedBy=multi-user.target
```
```bash
sudo systemctl daemon-reload
sudo systemctl enable --now fishnet-api
sudo systemctl status fishnet-api
```

---

## 5. System Logs

| Log | Purpose |
|---|---|
| `/var/log/messages` | Kernel + general system |
| `/var/log/secure` | Auth & sudo activity |
| `/var/log/httpd/access_log` | Apache access |
| `/var/log/httpd/error_log` | Apache errors |
| `/var/log/audit/audit.log` | auditd events |
| `/var/log/cloud-init.log` | First-boot scripts |
| `/opt/fishnet/logs/api.log` | App logs |

### journald (preferred on modern Linux)
```bash
journalctl -u fishnet-api -f                 # follow
journalctl -u fishnet-api --since "1h ago"
journalctl -p err -b                          # errors this boot
journalctl --disk-usage
```

### logrotate (`/etc/logrotate.d/fishnet`)
```
/opt/fishnet/logs/*.log {
    daily
    rotate 14
    compress
    delaycompress
    missingok
    notifempty
    sharedscripts
    postrotate
        systemctl reload fishnet-api > /dev/null 2>&1 || true
    endscript
}
```

### Ship to CloudWatch
`/opt/aws/amazon-cloudwatch-agent/etc/config.json`:
```json
{
  "logs": {
    "logs_collected": {
      "files": {
        "collect_list": [
          { "file_path": "/var/log/httpd/access_log", "log_group_name": "fishnet/web/access" },
          { "file_path": "/opt/fishnet/logs/api.log", "log_group_name": "fishnet/api" }
        ]
      }
    }
  }
}
```
```bash
sudo /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
  -a fetch-config -m ec2 -s -c file:/opt/aws/amazon-cloudwatch-agent/etc/config.json
```

---

## 6. Troubleshooting Playbook

### Disk full
```bash
df -h                                  # which mount?
du -sh /var/* 2>/dev/null | sort -h    # what's eating it
sudo journalctl --vacuum-size=200M     # trim journal
sudo find /tmp -type f -mtime +7 -delete
```

### High CPU
```bash
top -o %CPU
pidstat 1 5
sudo perf top                          # kernel-level
```

### High memory / OOM
```bash
dmesg | grep -i "killed process"
ps aux --sort=-%mem | head
free -h
cat /proc/meminfo
```

### Network unreachable
```bash
ping -c 3 8.8.8.8
traceroute api.fishnet.internal
ss -tulpn | grep 443
sudo tcpdump -i eth0 host 10.0.21.10 -nn -c 50
sudo iptables -L -n -v                # firewall rules
```

### Service won't start
```bash
systemctl status fishnet-api
journalctl -u fishnet-api --since "5 min ago"
sudo strace -f -p $(pidof fishnet-api)   # last resort
```

---

## 7. Cron Job Automation

### Crontab format
```
m  h  dom mon dow  command
```

### FishNet-specific scheduled tasks (`/etc/cron.d/fishnet`)
```cron
# Pond water-quality summary email — every morning 6 AM
0 6 * * *  fishnet /opt/fishnet/scripts/daily-water-quality-report.sh

# Feed inventory check — every 4 hours
0 */4 * * *  fishnet /opt/fishnet/scripts/feed-inventory-check.sh

# DB backup to S3 — daily 2 AM
0 2 * * *  root /opt/fishnet/scripts/backup-mysql-to-s3.sh

# Rotate compliance archive — weekly Sunday 3 AM
0 3 * * 0  root /opt/fishnet/scripts/archive-compliance-logs.sh

# Sync sensor offline-buffer (Greengrass edge)
*/15 * * * *  fishnet /opt/fishnet/scripts/sync-edge-buffer.sh

# Disk health check
30 5 * * *  root /opt/fishnet/scripts/disk-health-check.sh

# Clean tmp older than 7 days
0 4 * * *  root find /tmp -type f -mtime +7 -delete
```

### Verify cron is running
```bash
systemctl status crond
grep CRON /var/log/cron | tail -20
sudo -u fishnet crontab -l
```

### Anacron for power-loss tolerance (coastal sites!)
`/etc/anacrontab`:
```
1   5  fishnet.daily      /opt/fishnet/scripts/daily-water-quality-report.sh
7  10  fishnet.weekly     /opt/fishnet/scripts/archive-compliance-logs.sh
```

---

## 8. Hardening Checklist (apply to every AMI)

- [ ] Disable root SSH login (`PermitRootLogin no`)
- [ ] SSH key-only auth (`PasswordAuthentication no`)
- [ ] Change default SSH port (22 → 2222), restrict via SG
- [ ] Install & enable `fail2ban` for SSH brute-force protection
- [ ] Enable `auditd` for syscall auditing
- [ ] Run `sudo dnf update -y` weekly
- [ ] Configure NTP via `chrony` (sensor timestamps must be accurate)
- [ ] Set timezone: `sudo timedatectl set-timezone Asia/Kolkata`
- [ ] Disable unused services: `cups`, `bluetooth`, `avahi-daemon`
- [ ] Set `umask 027` in `/etc/profile`
- [ ] Configure SELinux to enforcing (or AppArmor on Ubuntu)
