# Cloud Architecture — FishNet Aquaculture Management Cloud

## 1. Design Principles

1. **Multi-AZ by default** — every stateful tier spans ≥ 2 Availability Zones.
2. **Multi-region for DR** — primary `ap-south-1` (Mumbai), warm-standby `ap-southeast-1` (Singapore).
3. **Stateless app tier** — all session/state lives in RDS, ElastiCache, or DynamoDB so EC2 instances are cattle, not pets.
4. **Defense in depth** — perimeter (WAF/CloudFront) → network (SG/NACL) → identity (IAM/Cognito) → data (KMS).
5. **Pay-as-you-grow** — Auto Scaling, Fargate, and S3 lifecycle policies match cost to actual load.
6. **IoT-first** — sensor ingestion is the heartbeat of the platform; designed for 10× growth from day one.

---

## 2. High-Level Architecture

```
                  ┌─────────────────────────────────────────┐
                  │            ROUTE 53 (DNS + Failover)    │
                  └──────────────┬────────────┬─────────────┘
                                 │            │
                       Primary   ▼            ▼   DR
                   ┌──────────────────┐  ┌──────────────────┐
                   │   CloudFront     │  │   CloudFront     │
                   │   + AWS WAF      │  │   + AWS WAF      │
                   └────────┬─────────┘  └─────────┬────────┘
                            │                      │
   ┌────────────────────────┴────────────┐ ┌──────┴──────────────────────┐
   │   REGION: ap-south-1 (Mumbai)       │ │  REGION: ap-southeast-1 (DR)│
   │                                     │ │                             │
   │   VPC 10.0.0.0/16                   │ │  VPC 10.1.0.0/16            │
   │   ┌─────────────────────────────┐   │ │  (mirrored, warm-standby)   │
   │   │  Public Subnets (3 AZs)     │   │ │                             │
   │   │  → ALB, NAT GW, Bastion     │   │ │                             │
   │   └─────────────────────────────┘   │ │                             │
   │   ┌─────────────────────────────┐   │ │                             │
   │   │  Private App (3 AZs)        │   │ │                             │
   │   │  → EC2 ASG + ECS Fargate    │   │ │                             │
   │   └─────────────────────────────┘   │ │                             │
   │   ┌─────────────────────────────┐   │ │                             │
   │   │  Private DB (3 AZs)         │   │ │                             │
   │   │  → RDS Multi-AZ + Read Rep. │   │ │                             │
   │   │  → ElastiCache, Timestream  │   │ │                             │
   │   └─────────────────────────────┘   │ │                             │
   │   ┌─────────────────────────────┐   │ │                             │
   │   │  IoT Subnet                 │   │ │                             │
   │   │  → IoT Core, Kinesis        │   │ │                             │
   │   └─────────────────────────────┘   │ │                             │
   └─────────────────────────────────────┘ └─────────────────────────────┘
                    │                                  ▲
                    │  S3 Cross-Region Replication     │
                    │  RDS Cross-Region Read Replica   │
                    └──────────────────────────────────┘
```

---

## 3. Compute Tier

### 3.1 EC2 Auto Scaling (Web/App)
- **AMI**: Amazon Linux 2023, hardened with CIS benchmark.
- **Instance type**: `t3.medium` (baseline), scales to `m5.large` under load.
- **Auto Scaling Group**: min 2 / desired 3 / max 10 across 3 AZs.
- **Scaling policy**: Target CPU 60% (scale-out) + ALB request-count-per-target.
- **Health check**: ALB HTTP 200 on `/healthz`, 2 unhealthy → terminate & replace.

### 3.2 ECS Fargate (Microservices)
- **Services**: `feed-mgmt`, `harvest-svc`, `compliance-svc`, `notification-svc`.
- **Why Fargate**: no node management; pay per task; scales 0 → N instantly.
- **Networking**: tasks in private subnets, behind internal ALB.

### 3.3 Lambda (Event-driven)
- **Triggers**: IoT Rule (sensor threshold breach), S3 PUT (report generation), DynamoDB Stream (audit log).
- **Runtime**: Python 3.12, 512 MB, 15 s timeout.
- **Concurrency**: reserved 50 per critical function to guarantee alert delivery.

---

## 4. Storage Strategy

| Data Type | Service | Lifecycle |
|---|---|---|
| Web app static (JS/CSS/img) | S3 + CloudFront | Standard → IA after 30 d |
| Pond photos, drone footage | S3 | Standard → IA 30 d → Glacier 90 d |
| Operational DB | RDS EBS (gp3) | Snapshot daily, retain 35 d |
| Time-series sensor data | Timestream | Memory 24 h → Magnetic 12 mo |
| Application logs | CloudWatch Logs → S3 | Retain 30 d in CW, archive S3 1 yr |
| Compliance archive | S3 Glacier Deep Archive | 7-year retention (regulatory) |
| Shared NFS (legacy uploads) | EFS | Auto-tier to EFS-IA after 30 d |

---

## 5. Database Tier

### 5.1 RDS MySQL 8.0 (Operational)
- **Multi-AZ**: synchronous standby in another AZ; auto-failover < 60 s.
- **Instance**: `db.r6g.large` (2 vCPU, 16 GB) — graviton for cost savings.
- **Storage**: gp3 200 GB, autoscaling to 1 TB.
- **Read replicas**: 2 in primary region for analytics/reporting; 1 cross-region for DR.
- **Backups**: automated daily, PITR enabled (7-day window).

### 5.2 Amazon Timestream (Sensor Data)
- 50 ponds × 6 sensors × 1 reading/min = ~432k writes/day per region.
- Memory store: 24 h (hot queries, < 100 ms).
- Magnetic store: 12 months (analytics).
- Compressed ~95% vs. raw RDS rows.

### 5.3 DynamoDB
- **Tables**: `sessions`, `live-dashboard-cache`, `device-registry`, `audit-events`.
- On-demand billing (unpredictable bursts during harvest season).
- Global tables for cross-region read.

### 5.4 ElastiCache Redis
- Cluster mode: 1 primary + 2 replicas, `cache.t4g.small`.
- Use cases: dashboard KPI cache, rate-limiting, JWT denylist.

---

## 6. Networking (summary; full detail in `06-networking/`)

- **VPC**: 10.0.0.0/16 primary, 10.1.0.0/16 DR.
- **Subnets per region**: 12 (4 tiers × 3 AZs).
- **NAT Gateway**: 1 per AZ (HA outbound).
- **VPC Endpoints**: S3 (Gateway), DynamoDB (Gateway), Secrets Manager + KMS (Interface) — keeps traffic off public internet.
- **VPN/Direct Connect**: Site-to-Site VPN to each coastal farm office for admin access.

---

## 7. Security Architecture

### 7.1 Identity
- **IAM**: human users via SSO (AWS IAM Identity Center); services use IAM roles only.
- **Cognito**: end-user (farm staff, managers, executives) authentication with MFA mandatory for managers+.
- **RBAC roles** (Cognito groups → app policies):
  - `Administrator` — full platform
  - `RegionalManager` — read/write own region
  - `FarmOperator` — read/write own farm + sensors
  - `Veterinarian` — health records r/w, others read-only
  - `ComplianceOfficer` — audit logs, reports — read-only

### 7.2 Data Protection
- **At rest**: KMS CMK per data category (DB, S3, EBS, Secrets).
- **In transit**: TLS 1.2+ everywhere, ACM-managed certs.
- **Secrets**: Secrets Manager with 30-day rotation for DB credentials.

### 7.3 Perimeter
- **WAF**: OWASP Top 10 managed rules + custom rule for known bad IPs.
- **Shield Standard**: free L3/L4 DDoS protection (Shield Advanced if budget allows).
- **GuardDuty**: continuous threat detection across all accounts.
- **Security Hub**: aggregated findings dashboard.

---

## 8. High Availability & Scalability

| Component | HA Mechanism | Scale Mechanism |
|---|---|---|
| ALB | Multi-AZ by default | Auto |
| EC2 Web | ASG across 3 AZs | Target tracking + scheduled (harvest) |
| ECS Fargate | Tasks distributed across AZs | Service Auto Scaling |
| RDS | Multi-AZ standby | Vertical (instance type) + read replicas |
| Timestream | Managed, multi-AZ | Auto |
| S3 | 99.999999999% (11 nines) durability | Auto |
| DynamoDB | Multi-AZ | On-demand auto |
| Route 53 | Anycast, 100% SLA | Auto |

---

## 9. Disaster Recovery

### 9.1 Objectives
- **RPO**: 5 minutes (max acceptable data loss)
- **RTO**: 30 minutes (max acceptable downtime)

### 9.2 Strategy — **Warm Standby**
- DR region (Singapore) runs a smaller footprint always-on: 1× EC2, RDS cross-region read replica, replicated S3 buckets.
- On failure:
  1. Route 53 health check fails primary → DNS failover (TTL 60 s).
  2. Promote RDS read replica → primary.
  3. Scale ASG to production size (CloudFormation StackSet pre-staged).
  4. Repoint application config via Parameter Store.

### 9.3 Backup Cadence
| Resource | Frequency | Retention |
|---|---|---|
| RDS snapshot | Daily auto + on-demand pre-deploy | 35 days |
| RDS PITR | Continuous | 7 days |
| S3 versioning | On every write | Lifecycle to Glacier |
| EBS snapshot | Daily via DLM | 14 days |
| Config snapshots | Hourly | 1 year |

### 9.4 Drills
Quarterly DR game-day: actual Route 53 failover, RDS promotion, measure real RTO/RPO. Documented in `07-monitoring/dr-runbook.md`.

---

## 10. IoT Architecture (aquaculture-specific)

```
[Pond Sensors]──MQTT──▶[IoT Core]──▶[IoT Rule]──┬─▶ [Timestream]    (hot queries)
   DO, pH,                                      ├─▶ [Kinesis Firehose]──▶[S3] (data lake)
   temp, NH₃                                    ├─▶ [Lambda] threshold check
                                                │         │
                                                │         ▼
                                                │   [SNS] → SMS/Email to farm operator
                                                └─▶ [DynamoDB] live-dashboard-cache
```

- **Edge buffering**: IoT Greengrass on a Raspberry Pi at each farm caches up to 24 h of readings when connectivity drops.
- **Thresholds** (configurable per pond):
  - DO < 4 mg/L → WARN, < 3 mg/L → CRITICAL (auto-trigger aerator via IoT Job)
  - pH < 6.5 or > 8.5 → WARN
  - Temp Δ > 3°C in 1 h → WARN (thermal stress)

---

## 11. Multi-Region Deployment Model

| Region Role | Active Services | Cost Multiplier |
|---|---|---|
| **Primary** (Mumbai) | Full production stack | 1.0× |
| **DR** (Singapore) | Warm standby: 1× EC2, RDS read replica, replicated S3 | ~0.35× of primary |
| **Edge** (CloudFront PoPs) | Static cache, WAF | included |

Future expansion: replicate the primary pattern in `ap-northeast-1` (Tokyo) if FishNet enters Japanese/Korean markets.

---

## 12. Cost-Conscious Choices

- Graviton (ARM) instances wherever supported → ~20% cheaper.
- S3 Intelligent-Tiering for unpredictable access patterns.
- Spot instances for batch analytics / nightly reporting jobs.
- Reserved Instances for the 2 baseline RDS + 2 baseline EC2 (1-year, no upfront) → ~30% savings.
- See `10-pricing/` for full TCO model.
