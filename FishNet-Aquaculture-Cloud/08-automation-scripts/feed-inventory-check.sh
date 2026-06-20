#!/bin/bash
# Checks feed inventory across all farms; triggers reorder alert when stock < 7-day buffer.
set -euo pipefail

# Pull DB creds from Secrets Manager
SECRET=$(aws secretsmanager get-secret-value --secret-id fishnet/mysql/readonly --query SecretString --output text)
DB_PASS=$(echo "$SECRET" | jq -r .password)
DB_USER=$(echo "$SECRET" | jq -r .username)
DB_HOST=fishnet-prod-mysql.xxx.ap-south-1.rds.amazonaws.com

LOW=$(mysql -h $DB_HOST -u $DB_USER -p"$DB_PASS" -BN fishnet <<'SQL'
SELECT f.name, fi.feed_type, fi.stock_kg, fi.daily_burn_kg,
       ROUND(fi.stock_kg / NULLIF(fi.daily_burn_kg,0), 1) AS days_left
FROM feed_inventory fi
JOIN farms f ON fi.farm_id = f.farm_id
WHERE fi.stock_kg / NULLIF(fi.daily_burn_kg,0) < 7;
SQL
)

if [ -n "$LOW" ]; then
    aws sns publish \
      --topic-arn arn:aws:sns:ap-south-1:123:fishnet-procurement \
      --subject "FishNet — Feed reorder needed" \
      --message "$(printf 'Farms with < 7 days of feed stock:\n\n%s' "$LOW")"
fi
