#!/bin/bash
# =============================================================================
# FishNet — MySQL logical backup to S3 (encrypted, verified)
# Run via cron at 02:00 daily.
# =============================================================================
set -euo pipefail

LOG=/opt/fishnet/logs/backup-mysql.log
exec > >(tee -a "$LOG") 2>&1

DATE=$(date -u +"%Y%m%d_%H%M%S")
HOST="${DB_HOST:-fishnet-prod-mysql.xxx.ap-south-1.rds.amazonaws.com}"
USER="${DB_USER:-fishnet_backup}"
DB="${DB_NAME:-fishnet}"
BUCKET="${S3_BUCKET:-fishnet-backups}"
KMS_KEY="${KMS_KEY:-alias/fishnet-s3-cmk}"
RETENTION_DAYS="${RETENTION_DAYS:-30}"

S3_KEY="mysql/${DATE}.sql.gz"
S3_URI="s3://${BUCKET}/${S3_KEY}"

echo "=== [$(date -Is)] Starting backup ==="

# Fetch DB password from Secrets Manager
SECRET=$(aws secretsmanager get-secret-value \
  --secret-id fishnet/mysql/backup \
  --query SecretString --output text)
DB_PASS=$(echo "$SECRET" | jq -r .password)

# Dump + compress + stream to S3 (no temp file on disk)
mysqldump -h "$HOST" -u "$USER" -p"$DB_PASS" \
  --single-transaction --quick --routines --triggers --events \
  --set-gtid-purged=OFF "$DB" \
  | gzip -9 \
  | aws s3 cp - "$S3_URI" \
      --sse aws:kms \
      --sse-kms-key-id "$KMS_KEY" \
      --storage-class STANDARD_IA \
      --expected-size 5368709120

# Verify upload
if aws s3api head-object --bucket "$BUCKET" --key "$S3_KEY" >/dev/null 2>&1; then
    SIZE=$(aws s3api head-object --bucket "$BUCKET" --key "$S3_KEY" --query ContentLength --output text)
    echo "[OK] Uploaded $S3_URI (${SIZE} bytes)"
else
    echo "[FAIL] Verification failed for $S3_URI"
    aws sns publish \
      --topic-arn arn:aws:sns:ap-south-1:123:fishnet-dba-alerts \
      --subject "FishNet MySQL Backup FAILED" \
      --message "Backup verification failed for $S3_URI at $(date -Is)"
    exit 1
fi

# Cleanup old backups (lifecycle policy is preferred, this is a safety net)
echo "Pruning backups older than ${RETENTION_DAYS} days..."
CUTOFF=$(date -u -d "${RETENTION_DAYS} days ago" +%s 2>/dev/null || \
         date -u -v -${RETENTION_DAYS}d +%s)

aws s3api list-objects-v2 --bucket "$BUCKET" --prefix mysql/ \
  --query 'Contents[].[Key,LastModified]' --output text | \
while read KEY MOD; do
    MOD_EPOCH=$(date -u -d "$MOD" +%s 2>/dev/null || date -u -j -f "%Y-%m-%dT%H:%M:%S" "${MOD%.*}" +%s)
    if [ "$MOD_EPOCH" -lt "$CUTOFF" ]; then
        echo "  Deleting old: $KEY"
        aws s3 rm "s3://${BUCKET}/${KEY}"
    fi
done

echo "=== [$(date -Is)] Backup complete ==="
