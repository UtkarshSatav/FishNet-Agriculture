# Pricing Strategy & TCO — FishNet Aquaculture Cloud

> All prices in **USD**, list-price for Mumbai (`ap-south-1`) unless noted. Pilot scale: **3 regions × ~50 ponds**, expanding to **enterprise (200+ ponds)**. Rates current as of Q2 2026 — verify with the AWS Pricing Calculator before commitment.

---

## 1. Pilot Estimate (Monthly) — Primary Region Only

| Category | Service | Spec | Qty | Monthly |
|---|---|---|---|---|
| **Compute** | EC2 (web) | t3.medium, RI 1-yr no-upfront | 2 baseline | $40 |
| | EC2 (web, on-demand peaks) | t3.medium | 1 avg (autoscaled) | $30 |
| | ECS Fargate | 0.5 vCPU / 1 GB × 4 svcs × ~$0.04/h | 24/7 | $115 |
| | Lambda | 5 M invocations, avg 200 ms × 512 MB | | $25 |
| **Storage** | EBS (gp3) | 100 GB × 3 EC2 | | $24 |
| | S3 Standard | 200 GB data lake | | $5 |
| | S3 IA + Glacier | 1 TB tiered | | $8 |
| | EFS | 50 GB (shared uploads) | | $15 |
| **Database** | RDS MySQL | db.r6g.large Multi-AZ, RI 1-yr | | $310 |
| | RDS storage | 200 GB gp3 + backups | | $30 |
| | RDS read replica | db.r6g.large | 1 | $155 |
| | ElastiCache Redis | cache.t4g.small × 2 | | $25 |
| | DynamoDB | on-demand, low volume | | $15 |
| | Amazon Timestream | 50 ponds × 6 sensors × 1/min = ~13 M writes/mo + queries | | $60 |
| **Networking** | NAT Gateway | 3 AZs × $0.045/h + data | | $130 |
| | ALB | 1 ALB + LCUs | | $25 |
| | Data transfer out | 500 GB | | $45 |
| | Route 53 hosted zones + queries | | | $5 |
| | VPC endpoints (interface) | 7 endpoints | | $50 |
| **IoT** | IoT Core | 300 devices, ~2 M messages | | $25 |
| | Kinesis Firehose | 30 GB/mo | | $5 |
| **Monitoring** | CloudWatch metrics + logs | | | $50 |
| | GuardDuty + Security Hub | | | $30 |
| | AWS Config | | | $20 |
| **Security** | KMS | 5 CMKs + req. | | $10 |
| | Secrets Manager | 20 secrets | | $8 |
| | WAF | rules + req | | $20 |
| **Backup / DR** | AWS Backup | 100 GB cross-region copy | | $15 |
| **Analytics** | Athena | 200 GB scanned/mo | | $1 |
| | QuickSight | 10 readers + 3 authors | | $90 |
| **Misc** | CloudTrail (trails > 1) + Config | | | $10 |
| | **PRIMARY TOTAL** | | | **≈ $1,365 / mo** |

### DR region (warm standby, ~35% of primary)
- 1× EC2, RDS cross-region read replica, replicated S3, minimal networking.
- **≈ $475 / mo**

### Second active region (Andhra/TN expansion)
- Roughly the same primary cost, slightly lower data transfer.
- **≈ $1,250 / mo**

### Pilot total (Primary + DR + 1 secondary): **≈ $3,090 / mo (~$37k / yr)**

---

## 2. Infrastructure Cost Breakdown by Tier

| Tier | % of monthly |
|---|---|
| Compute (EC2 + Fargate + Lambda) | 23% |
| Database (RDS + Cache + Timestream) | 26% |
| Networking (NAT + ALB + Egress + Endpoints) | 15% |
| Monitoring + Security | 11% |
| Storage (S3 + EBS + EFS + Backups) | 8% |
| Analytics (QuickSight + Athena) | 6% |
| IoT | 5% |
| DR + cross-region | 6% |

> NAT Gateway and data egress are silent killers — see `§5 Cost Optimization`.

---

## 3. Service Tier Pricing Options

| Service | Spec Tier | When to choose |
|---|---|---|
| **Compute** | t-family (burst) | low baseline, variable load (dev/test) |
| | m-family | steady production workloads |
| | r-family | memory-heavy (RDS, ElastiCache) |
| | c-family | CPU-heavy analytics |
| **Storage** | gp3 | default for most EBS — better than gp2 |
| | io2 Block Express | RDS at > 16k IOPS sustained |
| | S3 Standard | hot, < 30 d access |
| | S3 IA | warm, 30–90 d |
| | S3 Glacier Instant | infrequent but instant retrieval |
| | S3 Glacier Deep | compliance archive (7 y) |
| **DB** | RDS Single-AZ | dev/test only |
| | RDS Multi-AZ | prod (recommended) |
| | RDS Multi-AZ Cluster (3 instances) | low-latency reads + HA |
| | Aurora MySQL | future scale-up (5× throughput, ~2× cost) |

---

## 4. Monitoring & Analytics — SLA-based pricing

| Tier | Description | Monthly add |
|---|---|---|
| **Bronze** | CloudWatch metrics 1-min + 30 d log retention; community support | Included |
| **Silver** | + GuardDuty + Security Hub + Config | +$80 |
| **Gold** | + Detective + Inspector + Macie + 1 yr log retention | +$200 |
| **Platinum** | + Shield Advanced ($3k/mo flat) + Enterprise support (3% of spend) | +$3,300 |

**Recommendation for FishNet at pilot**: **Silver** — enough for compliance & threat detection without Platinum's flat fees.

---

## 5. Backup & Disaster Recovery — RPO/RTO Tiers

| Strategy | RPO | RTO | Cost Multiplier | When |
|---|---|---|---|---|
| **Backup & Restore** | hours | hours | 1.05× | dev/test, non-critical |
| **Pilot Light** | 15 min | 1–4 h | 1.15× | small core stack running in DR |
| **Warm Standby** ⭐ | 5 min | 30 min | 1.35× | **recommended for FishNet** |
| **Multi-Site Active/Active** | < 1 min | < 1 min | 2.0× | future, when scale demands |

For an aquaculture business where data loss can mean lost-batch traceability (and a compliance issue), the **5-min RPO** of warm standby is the sweet spot.

---

## 6. Multi-Region / Multi-City Cost Model

| Topology | Setup | Approx. monthly |
|---|---|---|
| 1 region | Primary only | $1,365 |
| 1 region + DR | Primary + warm standby | $1,840 |
| 2 regions active + 1 DR (pilot) | Mumbai + AP/TN + Singapore | $3,090 |
| 4 regions + 1 DR (scale-out) | adds 2 more | ~$5,800 |
| Enterprise (8 regions, multi-site A/A) | global | $14k+ |

**Inter-region data transfer**: $0.02 / GB (Mumbai → SG) — keep replication chunky, not chatty.

---

## 7. Cost Optimization Recommendations (high impact first)

| Lever | Saving | Effort | Notes |
|---|---|---|---|
| **Graviton (ARM) instances** | ~20% on EC2 + RDS | low | Already in plan |
| **Reserved Instances (1 yr no-upfront)** for baseline EC2 + RDS | ~30% | low | Lock-in OK for steady baseline only |
| **Savings Plans** (Compute) for Fargate + Lambda | ~17% | low | Flexible across services |
| **S3 Intelligent-Tiering** | ~25% on S3 | low | Lets AWS pick tier |
| **NAT Gateway → VPC Endpoints** for S3/DynamoDB | ~40% of NAT cost | medium | Already specified |
| **Spot Fargate** for ETL / nightly reports | ~70% | medium | Tolerate interruption |
| **Right-sizing** via Compute Optimizer | varies | low | Monthly review |
| **Egress reduction**: CloudFront in front of API + cache | ~30% on transfer | medium | Pays back fast |
| **S3 lifecycle** to Glacier Deep Archive after 90 d | ~80% on cold | low | Already in plan |
| **Aurora Serverless v2** for unpredictable analytics replica | ~30% vs provisioned | medium | Future |
| **Stop dev/staging on weekends** (auto) | ~28% of non-prod | low | Lambda + tag-based scheduler |
| **CloudWatch logs retention** lower for verbose log groups | minor but cumulative | low | 7 d for nginx access, 90 d for audit |

### TCO summary (3-yr horizon, pilot scale)
- **Without optimization**: ~$111k
- **With listed levers**: ~$78k → **~30% reduction**, mostly from RI/Savings Plans + NAT reduction + Graviton

---

## 8. Quick-look Comparison vs On-prem

| Item | On-prem (3-yr) | AWS (3-yr, optimized) |
|---|---|---|
| Servers (capex + power + cooling) | $90k | included in usage |
| DB licenses + DBA support | $24k | $0 (managed) |
| Backup infra + offsite | $18k | $5k |
| Network + security gear | $25k | included |
| DR site lease | $36k | $17k |
| Engineering time (provisioning, patching) | 1 FTE = $60k | 0.3 FTE = $18k |
| **Total** | **$253k** | **~$118k** |

**~53% TCO reduction** while gaining HA, DR, global scale, and managed services — without buying a single rack.
