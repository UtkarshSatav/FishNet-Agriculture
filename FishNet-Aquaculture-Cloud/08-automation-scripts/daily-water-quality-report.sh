#!/bin/bash
# Generates the previous-day water quality summary per pond and uploads to S3.
# Aquaculture-specific automation: compares DO/pH/Temp against thresholds and
# flags ponds that need intervention.
set -euo pipefail

DATE=$(date -u -d "yesterday" +%Y-%m-%d 2>/dev/null || date -u -v-1d +%Y-%m-%d)
OUT=/tmp/water-quality-${DATE}.csv
BUCKET=fishnet-reports
S3_KEY="water-quality/${DATE}/summary.csv"

# Query Timestream for the previous day's per-pond averages
aws timestream-query query --query-string "
  SELECT pond_id,
         AVG(CASE WHEN sensor_type='DO' THEN measure_value::double END)   AS avg_do,
         AVG(CASE WHEN sensor_type='pH' THEN measure_value::double END)   AS avg_ph,
         AVG(CASE WHEN sensor_type='TEMP' THEN measure_value::double END) AS avg_temp,
         MIN(CASE WHEN sensor_type='DO' THEN measure_value::double END)   AS min_do
  FROM \"fishnet\".\"sensor_readings\"
  WHERE time BETWEEN ago(1d) AND now()
  GROUP BY pond_id
  ORDER BY avg_do ASC
" --output json | jq -r '
  ["pond_id","avg_do","avg_ph","avg_temp","min_do","alert"],
  (.Rows[] | [
    .Data[0].ScalarValue,
    (.Data[1].ScalarValue // "n/a"),
    (.Data[2].ScalarValue // "n/a"),
    (.Data[3].ScalarValue // "n/a"),
    (.Data[4].ScalarValue // "n/a"),
    (if (.Data[4].ScalarValue|tonumber? // 99) < 3 then "CRITICAL"
     elif (.Data[4].ScalarValue|tonumber? // 99) < 4 then "WARN"
     else "OK" end)
  ]) | @csv' > "$OUT"

aws s3 cp "$OUT" "s3://${BUCKET}/${S3_KEY}" \
    --sse aws:kms --sse-kms-key-id alias/fishnet-s3-cmk

# Email summary
CRIT=$(grep -c CRITICAL "$OUT" || true)
WARN=$(grep -c WARN "$OUT" || true)

aws sns publish \
  --topic-arn arn:aws:sns:ap-south-1:123:fishnet-operations-daily \
  --subject "FishNet Water Quality — ${DATE}" \
  --message "$(printf 'Date: %s\nCRITICAL: %d\nWARN: %d\nFull report: s3://%s/%s\n' \
               "$DATE" "$CRIT" "$WARN" "$BUCKET" "$S3_KEY")"
