# Monitoring & Resource Management

## 1. What We Monitor

| Layer | Signals | Tool |
|---|---|---|
| **Infra (EC2/Fargate)** | CPU, mem, disk, network I/O, status checks | CloudWatch |
| **Application** | Latency p50/p95/p99, error rate, throughput | CloudWatch + X-Ray |
| **Database (RDS)** | CPU, connections, replica lag, slow queries, IOPS | CloudWatch + Performance Insights |
| **IoT (sensors)** | Message rate, success ratio, threshold breaches | IoT Device Defender + CloudWatch |
| **Business KPIs** | Daily harvest kg, FCR, mortality, feed cost | QuickSight (from RDS + S3) |
| **Audit / Security** | API calls, root usage, IAM changes, GuardDuty findings | CloudTrail + Security Hub |

---

## 2. CloudWatch Metrics — Custom + Built-in

### Built-in (no setup)
- `AWS/EC2`: `CPUUtilization`, `NetworkIn/Out`, `StatusCheckFailed`
- `AWS/RDS`: `CPUUtilization`, `DatabaseConnections`, `FreeableMemory`, `ReplicaLag`, `ReadLatency`, `WriteLatency`
- `AWS/ApplicationELB`: `RequestCount`, `HTTPCode_Target_5XX_Count`, `TargetResponseTime`
- `AWS/ECS`: `CPUUtilization`, `MemoryUtilization`

### Custom (push via CW agent or PutMetricData)
```python
import boto3
cw = boto3.client('cloudwatch')

cw.put_metric_data(
    Namespace='FishNet/Operations',
    MetricData=[
        {'MetricName':'PondsBelowDOThreshold','Value':3,'Unit':'Count',
         'Dimensions':[{'Name':'Region','Value':'MaharashtraCoast'}]},
        {'MetricName':'DailyFeedKg','Value':2150.5,'Unit':'None',
         'Dimensions':[{'Name':'FarmId','Value':'F-001'}]}
    ]
)
```

---

## 3. CloudWatch Alarms

| Alarm | Threshold | Action |
|---|---|---|
| `EC2-High-CPU` | > 80% for 10 min | SNS → on-call, scale-out ASG |
| `RDS-High-CPU` | > 85% for 5 min | SNS → DBA |
| `RDS-ReplicaLag` | > 60 s for 5 min | SNS → DBA |
| `ALB-5xx-Spike` | > 50 in 5 min | SNS → on-call + PagerDuty |
| `Latency-p95` | > 2 s for 10 min | SNS → on-call |
| `Pond-DO-Critical` | < 3 mg/L for 1 reading | **SNS → SMS to farm operator + auto aerator** |
| `Pond-pH-Out-of-Range` | < 6.5 or > 8.5 | SNS → operator + vet |
| `Sensor-Offline` | No reading > 30 min | SNS → field team |
| `Billing-MTD` | > $4,000 month-to-date | SNS → finance + admin |
| `GuardDuty-High` | Any HIGH finding | SNS → security team |

### Example CLI
```bash
aws cloudwatch put-metric-alarm \
  --alarm-name fishnet-rds-cpu-high \
  --alarm-description "RDS CPU > 85%" \
  --metric-name CPUUtilization \
  --namespace AWS/RDS \
  --statistic Average \
  --period 60 --evaluation-periods 5 \
  --threshold 85 --comparison-operator GreaterThanThreshold \
  --dimensions Name=DBInstanceIdentifier,Value=fishnet-prod-mysql \
  --alarm-actions arn:aws:sns:ap-south-1:123:fishnet-dba-alerts \
  --ok-actions arn:aws:sns:ap-south-1:123:fishnet-dba-alerts
```

---

## 4. CloudWatch Logs Insights — Useful Queries

**Top 10 slowest API requests last hour**
```
fields @timestamp, request_path, response_time_ms
| filter response_time_ms > 1000
| sort response_time_ms desc
| limit 10
```

**Login failure spike detection**
```
fields @timestamp, user_email, source_ip
| filter event = "login_failed"
| stats count() by source_ip
| sort count desc
```

**Pond DO trend by farm (last 24h, from IoT logs)**
```
fields @timestamp, pond_id, sensor_type, value
| filter sensor_type = "DO"
| stats avg(value) as avg_do by pond_id, bin(1h)
```

---

## 5. Dashboards

### Operational Dashboard (CloudWatch)
- Top row: RDS CPU, RDS Connections, ALB Request Count, ALB 5xx
- Middle: EC2 ASG instance count, ECS task count, Lambda invocations + errors
- Bottom: NAT GW bytes, S3 4xx errors, KMS request count

### Business Dashboard (QuickSight)
- KPI tiles: Total active ponds, Active batches, Today's feed cost, MTD revenue
- Charts: Harvest by region (last 90 d), FCR trend, Mortality % by species
- Filters: Region, Species, Date range

### IoT Dashboard
- Live water-quality map (lat/lng pinned, color by DO level)
- Per-pond time series: DO, pH, Temp (overlay)
- Alert feed (last 50 threshold breaches)

---

## 6. Alerting Channels

| Severity | Channel | SLA |
|---|---|---|
| **Critical** (pond risk, security HIGH) | SMS + PagerDuty + Slack `#fishnet-incidents` | Ack < 5 min |
| **Warning** (CPU, latency) | Slack `#fishnet-alerts` + email | Ack < 30 min |
| **Info** (deploys, scaling events) | Slack `#fishnet-ops` | None |

SNS topic → multiple subscribers (Lambda → Slack webhook, SMS, email, PagerDuty integration).

---

## 7. Performance Metrics — Targets

| Metric | Target |
|---|---|
| Dashboard p95 load | < 2 s |
| API p95 latency | < 500 ms |
| Sensor reading → alert | < 30 s |
| RDS query p95 | < 200 ms |
| Availability (monthly) | 99.95% |
| Backup success | 100% (manual escalation on miss) |

---

## 8. Cost Monitoring

- **AWS Budgets**: 3 budgets — monthly forecast, anomaly detection (50%+ jump), service-level (RDS, EC2, data transfer).
- **Cost Explorer**: weekly review of top 10 services + per-tag breakdown (`Env`, `Module`).
- **Resource tagging policy** (enforced via SCP):
  - `Env`: prod / staging / dev
  - `Module`: web / api / feed / harvest / iot / db / monitoring
  - `Owner`: team email
  - `CostCenter`: ops / dev / experiments

---

## 9. DR Runbook (excerpt)

When the **Pond-DO-Critical** alert fires:
1. Operator gets SMS within 30 s.
2. Lambda auto-issues IoT Job → aerator ON for that pond.
3. Dashboard auto-opens to live time-series for the pond.
4. If DO doesn't recover in 15 min → escalate to regional manager + vet.

When **primary region health check fails** for 3 consecutive 30s windows:
1. Route 53 swings DNS to DR ALB.
2. Operator on-call paged.
3. Run promote-DR runbook (RDS promote, scale ECS, validate UI).
4. Comms: status page update + customer email.
5. Post-incident review within 5 business days.
