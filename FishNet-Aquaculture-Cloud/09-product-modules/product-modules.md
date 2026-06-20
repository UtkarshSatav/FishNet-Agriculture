# FishNet Product Modules

Eight functional capabilities expected by the case study, mapped to concrete AWS-backed implementations.

---

## 1. Centralized Operational Dashboard

**Goal**: real-time visibility for every KPI that matters to a fish-farm operator, regional manager, or executive.

**KPI inventory**:
- Active ponds / batches / farms (live count)
- Current water quality status (color-coded map)
- Today's feed consumption (kg, ₹)
- Mortality count (last 24 h)
- Open alerts (count + severity breakdown)
- Harvest forecast vs actual (last 7 / 30 / 90 days)
- Feed Conversion Ratio (rolling 30-day)

**Tech stack**:
- Frontend: React + Recharts, served via CloudFront + S3
- API: API Gateway → Lambda → RDS read replica / DynamoDB cache
- Realtime: AWS AppSync (GraphQL subscriptions) for live tiles
- Live water-quality map: Leaflet + GeoJSON sourced from DynamoDB cache

**Data freshness**:
| Tile | Source | Lag |
|---|---|---|
| Sensor heatmap | DynamoDB cache (refreshed by Lambda from IoT) | < 5 s |
| Feed / harvest KPIs | RDS read replica via API | < 60 s |
| Trends | Athena over S3 data lake | hourly |

---

## 2. Role-Based Access Control (RBAC)

**Roles → Permissions matrix**:

| Permission | Admin | Regional Mgr | Operator | Vet | Compliance |
|---|---|---|---|---|---|
| View any region | ✅ | ❌ own only | ❌ own farm only | ❌ assigned ponds | ✅ |
| Manage users | ✅ | ❌ | ❌ | ❌ | ❌ |
| Create batch | ✅ | ✅ | ✅ | ❌ | ❌ |
| Log feed | ✅ | ✅ | ✅ | ❌ | ❌ |
| Record health/treatment | ✅ | ✅ | ❌ | ✅ | ❌ |
| Approve harvest | ✅ | ✅ | ❌ | ❌ | ❌ |
| View audit logs | ✅ | ❌ | ❌ | ❌ | ✅ |
| Export reports | ✅ | ✅ own region | ❌ | ✅ medical only | ✅ |

**Implementation**:
- **Cognito User Pool** with groups: `admin`, `regional_mgr`, `operator`, `vet`, `compliance`.
- Cognito-issued JWT carries groups + `region_id` custom claim.
- API Gateway Lambda authorizer reads JWT; ABAC condition (region match) enforced.
- DB rows also have `region_id` for row-level filtering.
- MFA mandatory for `admin` and `regional_mgr`.

---

## 3. Reporting & Analytics

**Three report categories**:

### Operational (daily)
- Daily water-quality summary (cron-generated → S3 → emailed)
- Mortality report by pond
- Feed consumption vs plan

### Tactical (weekly / monthly)
- FCR trends by species and region
- Cost per kg harvested
- Sensor uptime / maintenance backlog

### Strategic (quarterly)
- Region-on-region performance
- Forecast vs actual revenue
- Compliance posture summary

**Stack**:
- **Athena** queries the S3 data lake (Parquet, partitioned by `region/date`).
- **AWS Glue** ETL from RDS → S3 (CDC nightly).
- **QuickSight** SPICE for fast dashboard rendering.
- **Scheduled email**: QuickSight email delivery or Lambda + SES.

---

## 4. Workflow Management

**Use cases**:
- Harvest approval chain: Operator → Regional Mgr → Finance.
- Treatment authorization: Operator notes → Vet approves treatment + dosage.
- Feed purchase request: Operator request → Regional Mgr → Procurement.

**Implementation (lightweight, in-app)**:
- DB tables: `workflows`, `workflow_instances`, `workflow_approvals` (see `04-databases/schema.sql`).
- Notification: when step transitions, Lambda publishes to SNS → approver email + in-app inbox.
- SLA timers: EventBridge schedule fires if a step is pending > 24 h → escalation.

**Future**: migrate complex multi-step flows to **AWS Step Functions** for visual, durable orchestration.

---

## 5. Monitoring & Alerting Dashboards

Already detailed in `07-monitoring/`. Key product-facing views:

- **Ops Hub** (CloudWatch + custom widgets): live infra + IoT health.
- **Manager Hub** (QuickSight): business KPIs + drill-down.
- **Compliance Hub**: read-only audit log explorer (CloudWatch Logs Insights with saved queries).

Alert routing matrix (severity → channel) lives in `07-monitoring/monitoring.md §6`.

---

## 6. Database-backed Operational Records

- **Source of truth**: RDS MySQL `fishnet` schema (see `04-databases/schema.sql`).
- **Auditability**: every write goes through API layer that inserts into `audit_log` table (immutable; `INSERT`-only IAM policy + `chattr +a` semantically enforced at app layer).
- **Compliance archival**: `audit_log` exported nightly to S3 Glacier Deep Archive (7-year retention for regulatory requirements).
- **Data integrity**:
  - Foreign keys enforced.
  - Application-level validation (Zod / Pydantic schemas).
  - Idempotency keys on POST endpoints (DynamoDB-backed) to prevent duplicate writes.

---

## 7. Executive Reporting Portal

**Audience**: C-suite, board.

**Components**:
- Single-page summary URL (`exec.fishnet.cloud`) with weekly auto-refresh.
- 6 hero metrics: revenue MTD, gross margin, total kg harvested, FCR, regions active, incidents (sev1).
- Side-by-side region comparison.
- Downloadable PDF (Lambda + headless Chrome) sent to board email list every Monday 06:00 IST.
- "Drill into anomaly" links jump from a chart back into QuickSight detail.

**Access**:
- Hosted via separate Cognito user pool (smaller, MFA mandatory).
- WAF rule: only allow access from corporate office IPs + named devices.

---

## 8. Scalability & Expansion Management

**Three scaling axes**:

### 8.1 Geographic (new region)
- Terraform module `fishnet-region` provisions VPC + RDS + ECS in any AWS region.
- Code/config region-agnostic via SSM Parameter Store.
- New region added in ~3 days (provision → seed → smoke test → cutover DNS).

### 8.2 Operational (more farms / ponds in existing region)
- IoT Core scales to millions of devices — pond growth handled natively.
- ECS Fargate desired-count auto-scales on CPU/RPS.
- RDS read replicas can be added without downtime.
- Storage autoscaling on RDS (gp3 grows automatically to ceiling).

### 8.3 Data (longer retention, more sensors)
- Timestream's tiered storage already separates hot from cold → cheap horizon expansion.
- S3 lifecycle automatically moves cold data to Glacier.
- Athena scans only the requested partitions → query cost stays bounded.

### 8.4 Capacity planning runbook
- Monthly review: peak CPU/RAM, RDS connections, IoT message rate.
- Trigger: scale-up when sustained > 70% of any ceiling.
- Cost-aware: choose larger instances over more instances when memory-bound; opposite when CPU-bound.
