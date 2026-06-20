#!/bin/bash
# Disk usage check — alerts when any mount crosses 80%.
set -euo pipefail

THRESHOLD=80
SNS_TOPIC=arn:aws:sns:ap-south-1:123:fishnet-sysadmin-alerts
HOST=$(hostname)

OVER=$(df -h --output=source,pcent,target | tail -n +2 | \
       awk -v t=$THRESHOLD '{gsub("%","",$2); if($2+0 >= t) print $0}')

if [ -n "$OVER" ]; then
    aws sns publish \
      --topic-arn "$SNS_TOPIC" \
      --subject "FishNet disk usage > ${THRESHOLD}% on $HOST" \
      --message "$OVER"
fi

# Inode check too — files-heavy mounts can fill before bytes
INODES=$(df -i --output=source,ipcent,target | tail -n +2 | \
         awk -v t=$THRESHOLD '{gsub("%","",$2); if($2+0 >= t) print $0}')
if [ -n "$INODES" ]; then
    aws sns publish \
      --topic-arn "$SNS_TOPIC" \
      --subject "FishNet inode usage > ${THRESHOLD}% on $HOST" \
      --message "$INODES"
fi
