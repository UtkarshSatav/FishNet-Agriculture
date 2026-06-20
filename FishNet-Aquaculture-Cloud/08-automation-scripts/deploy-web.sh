#!/bin/bash
# =============================================================================
# FishNet — Web tier deploy with health-check + auto-rollback
# Usage: ./deploy-web.sh <git-ref>     (default: main)
# =============================================================================
set -euo pipefail

REF="${1:-main}"
APP_DIR=/opt/fishnet/app
LOG=/opt/fishnet/logs/deploy.log
HEALTH_URL=http://localhost/healthz

echo "[$(date -Is)] Starting deploy of ref=$REF" | tee -a "$LOG"

cd "$APP_DIR"

PREV_SHA=$(git rev-parse HEAD)
echo "  Previous SHA: $PREV_SHA" | tee -a "$LOG"

# Pull
sudo -u fishnet git fetch --all --prune
sudo -u fishnet git checkout "$REF"
sudo -u fishnet git pull origin "$REF"
NEW_SHA=$(git rev-parse HEAD)
echo "  New SHA: $NEW_SHA" | tee -a "$LOG"

# Build
if [ -f composer.json ]; then
    sudo -u fishnet composer install --no-dev --optimize-autoloader 2>&1 | tee -a "$LOG"
fi
if [ -f package.json ]; then
    sudo -u fishnet npm ci --omit=dev 2>&1 | tee -a "$LOG"
    sudo -u fishnet npm run build 2>&1 | tee -a "$LOG"
fi

# DB migrations (idempotent — only forward)
if [ -f artisan ]; then
    sudo -u fishnet php artisan migrate --force 2>&1 | tee -a "$LOG"
fi

# Reload services (graceful)
sudo systemctl reload httpd
sudo systemctl restart fishnet-api

# Health check loop (up to 30 s)
echo "  Waiting for health..." | tee -a "$LOG"
for i in 1 2 3 4 5 6; do
    sleep 5
    if curl -fsS "$HEALTH_URL" >/dev/null; then
        echo "  [OK] Health check passed (attempt $i)" | tee -a "$LOG"
        echo "[$(date -Is)] Deploy SUCCESS: $PREV_SHA → $NEW_SHA" | tee -a "$LOG"
        exit 0
    fi
done

# Failed → rollback
echo "  [FAIL] Health check failed — rolling back to $PREV_SHA" | tee -a "$LOG"
sudo -u fishnet git checkout "$PREV_SHA"
sudo systemctl reload httpd
sudo systemctl restart fishnet-api

aws sns publish \
  --topic-arn arn:aws:sns:ap-south-1:123:fishnet-deploy-alerts \
  --subject "FishNet Web Deploy Rolled Back" \
  --message "Deploy of $NEW_SHA failed health check; rolled back to $PREV_SHA. Host: $(hostname)"

exit 1
