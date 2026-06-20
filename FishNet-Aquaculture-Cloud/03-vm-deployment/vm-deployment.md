# Cloud VM Deployment — EC2 + Web Server

End-to-end deployment of the FishNet web tier on EC2 using Apache/Nginx, with secure SSH, systemctl, SCP, and Git-based delivery.

---

## 1. Launching the EC2 Instance

### Via AWS CLI
```bash
aws ec2 run-instances \
  --image-id ami-0abcd1234ef567890 \              # Amazon Linux 2023
  --instance-type t3.medium \
  --key-name fishnet-prod-key \
  --subnet-id subnet-0aaa1111 \                   # private app subnet
  --security-group-ids sg-0web11111 \
  --iam-instance-profile Name=FishNetAppRole \
  --tag-specifications 'ResourceType=instance,Tags=[{Key=Name,Value=fishnet-web-01},{Key=Env,Value=prod},{Key=Owner,Value=platform}]' \
  --user-data file://userdata-bootstrap.sh
```

### `userdata-bootstrap.sh` (first-boot)
```bash
#!/bin/bash
set -euo pipefail
dnf update -y
dnf install -y httpd php php-mysqlnd git amazon-cloudwatch-agent
systemctl enable --now httpd
useradd -r -s /sbin/nologin -d /opt/fishnet fishnet
mkdir -p /opt/fishnet/{app,logs,config}
chown -R fishnet:fishnet /opt/fishnet
# Pull initial app
git clone https://github.com/fishnet/web-app.git /opt/fishnet/app
ln -s /opt/fishnet/app/public /var/www/html/fishnet
systemctl restart httpd
```

---

## 2. Secure SSH Access

### 2.1 SSH Key Generation
```bash
# On admin laptop
ssh-keygen -t ed25519 -C "utkarsh@fishnet" -f ~/.ssh/fishnet-prod
chmod 600 ~/.ssh/fishnet-prod
```

### 2.2 Hardened `/etc/ssh/sshd_config`
```
Port 2222
PermitRootLogin no
PasswordAuthentication no
PubkeyAuthentication yes
PermitEmptyPasswords no
ClientAliveInterval 300
ClientAliveCountMax 2
MaxAuthTries 3
AllowGroups fishnet-admin
Protocol 2
LogLevel VERBOSE
```
```bash
sudo systemctl reload sshd
```

### 2.3 Access via Bastion (Jump Host)
```bash
# ~/.ssh/config on admin laptop
Host fishnet-bastion
    HostName 13.234.xx.xx
    User ec2-user
    Port 2222
    IdentityFile ~/.ssh/fishnet-prod

Host fishnet-web-*
    User ec2-user
    Port 2222
    IdentityFile ~/.ssh/fishnet-prod
    ProxyJump fishnet-bastion
```
```bash
ssh fishnet-web-01           # transparently jumps via bastion
```

### 2.4 Alternative: AWS Systems Manager Session Manager
Eliminates bastion entirely:
```bash
aws ssm start-session --target i-0abc123def456
```
- No open SSH port
- All sessions logged to CloudWatch + S3
- IAM-controlled, no key management

---

## 3. Service Management with `systemctl`

```bash
# Apache
sudo systemctl status httpd
sudo systemctl start httpd
sudo systemctl stop httpd
sudo systemctl restart httpd
sudo systemctl reload httpd                 # zero-downtime config reload
sudo systemctl enable httpd                 # start on boot
sudo systemctl disable httpd

# Nginx (alternative)
sudo systemctl status nginx
sudo nginx -t                               # validate config first
sudo systemctl reload nginx

# View boot dependencies
systemctl list-dependencies httpd

# Show failed services
systemctl --failed
```

### Apache vhost (`/etc/httpd/conf.d/fishnet.conf`)
```apache
<VirtualHost *:80>
    ServerName app.fishnet.cloud
    DocumentRoot /var/www/html/fishnet
    ErrorLog /var/log/httpd/fishnet-error.log
    CustomLog /var/log/httpd/fishnet-access.log combined

    <Directory /var/www/html/fishnet>
        AllowOverride All
        Require all granted
    </Directory>

    # Health check endpoint for ALB
    Alias /healthz /var/www/html/fishnet/health.php
</VirtualHost>
```

### Nginx vhost (`/etc/nginx/conf.d/fishnet.conf`)
```nginx
server {
    listen 80;
    server_name app.fishnet.cloud;
    root /var/www/html/fishnet/public;
    index index.php index.html;

    access_log /var/log/nginx/fishnet-access.log;
    error_log  /var/log/nginx/fishnet-error.log;

    location /healthz {
        access_log off;
        return 200 "OK\n";
    }

    location ~ \.php$ {
        fastcgi_pass unix:/run/php-fpm/www.sock;
        fastcgi_index index.php;
        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
    }
}
```

---

## 4. File Deployment with SCP

### Push files
```bash
# Single file
scp -P 2222 -i ~/.ssh/fishnet-prod \
    ./config.prod.php \
    ec2-user@fishnet-web-01:/tmp/

# Whole directory (recursive)
scp -r -P 2222 -i ~/.ssh/fishnet-prod \
    ./dist/ \
    ec2-user@fishnet-web-01:/opt/fishnet/app/public/

# Then move with sudo
ssh fishnet-web-01 'sudo mv /tmp/config.prod.php /opt/fishnet/config/ && sudo chown fishnet:fishnet-app /opt/fishnet/config/config.prod.php'
```

### Pull files (e.g. logs for analysis)
```bash
scp -P 2222 ec2-user@fishnet-web-01:/var/log/httpd/fishnet-error.log ./debug/
```

### rsync (better for repeated syncs — only deltas)
```bash
rsync -avz -e "ssh -p 2222 -i ~/.ssh/fishnet-prod" \
    --delete \
    ./dist/ \
    ec2-user@fishnet-web-01:/opt/fishnet/app/public/
```

---

## 5. Git-based Deployment

### 5.1 Initial setup on server
```bash
sudo mkdir -p /opt/fishnet/app
sudo chown fishnet:fishnet-app /opt/fishnet/app
sudo -u fishnet git clone https://github.com/fishnet/web-app.git /opt/fishnet/app
cd /opt/fishnet/app
```

### 5.2 Deploy script `/opt/fishnet/scripts/deploy.sh`
```bash
#!/bin/bash
set -euo pipefail

APP_DIR=/opt/fishnet/app
BRANCH=${1:-main}
LOG=/opt/fishnet/logs/deploy.log

echo "=== Deploy starting $(date -Is) ===" | tee -a $LOG

cd $APP_DIR

# Save current commit for rollback
PREV_COMMIT=$(git rev-parse HEAD)
echo "Previous commit: $PREV_COMMIT" | tee -a $LOG

# Fetch & checkout
git fetch --all
git checkout $BRANCH
git pull origin $BRANCH

NEW_COMMIT=$(git rev-parse HEAD)
echo "New commit: $NEW_COMMIT" | tee -a $LOG

# Install / build
if [ -f composer.json ]; then composer install --no-dev --optimize-autoloader; fi
if [ -f package.json ]; then npm ci --omit=dev && npm run build; fi

# Migrations (idempotent)
php artisan migrate --force 2>&1 | tee -a $LOG || true

# Reload services
sudo systemctl reload httpd
sudo systemctl restart fishnet-api

# Health check
sleep 3
if ! curl -fsS http://localhost/healthz > /dev/null; then
    echo "HEALTHCHECK FAILED — rolling back to $PREV_COMMIT" | tee -a $LOG
    git checkout $PREV_COMMIT
    sudo systemctl reload httpd
    exit 1
fi

echo "=== Deploy successful $(date -Is) ===" | tee -a $LOG
```

### 5.3 Webhook-driven deploys
Use GitHub Actions → AWS CodeDeploy → Auto Scaling Group:
```yaml
# .github/workflows/deploy.yml
name: Deploy
on:
  push:
    branches: [main]
jobs:
  deploy:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: arn:aws:iam::123:role/github-deploy
          aws-region: ap-south-1
      - run: |
          aws deploy create-deployment \
            --application-name fishnet-web \
            --deployment-group-name prod \
            --revision revisionType=GitHub,gitHubLocation={repository=fishnet/web-app,commitId=${{ github.sha }}}
```

---

## 6. Post-Deploy Verification

```bash
# Service up?
systemctl is-active httpd && echo "httpd ok"

# Listening on expected ports?
ss -tulpn | grep -E ':(80|443)'

# App responding?
curl -fsS http://localhost/healthz

# Recent errors?
tail -50 /var/log/httpd/fishnet-error.log

# ALB target health
aws elbv2 describe-target-health \
  --target-group-arn arn:aws:elasticloadbalancing:ap-south-1:123:targetgroup/fishnet-web/abc
```

---

## 7. Rollback Strategy

1. **Code rollback**: `git checkout <prev-sha> && systemctl reload httpd`
2. **AMI rollback**: ASG launch template → previous AMI version → trigger instance refresh.
3. **DB rollback**: RDS PITR to timestamp before deploy.
4. **Blue/Green**: shift ALB target group weight back to blue stack (zero-downtime).
