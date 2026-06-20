# FishNet Aquaculture Management Cloud — Implementation Plan

> A 12-week roadmap from blank AWS account to a multi-region, IoT-enabled, monitored, DR-ready production platform.

---

## Phase 0 — Pre-flight (Week 0, before kickoff)

- [ ] AWS Organization + 3 accounts (`prod`, `staging`, `audit-log`)
- [ ] Cost & usage report → S3 + Athena enabled
- [ ] IAM Identity Center (SSO) with corporate IdP
- [ ] Domain registered (`fishnet.cloud`) + Route 53 hosted zone
- [ ] ACM certs requested for `*.fishnet.cloud`, `*.internal.fishnet.cloud`
- [ ] Slack channels + PagerDuty integration set up
- [ ] Terraform state bucket + DynamoDB lock table

---

## Phase 1 — Foundation (Weeks 1–2)

**Goal**: a secure, monitored, empty VPC ready to host workloads.

- [ ] Run `terraform apply` for VPC module:
  - 12 subnets (4 tiers × 3 AZs), IGW, NAT GWs, route tables
- [ ] Provision VPC endpoints (S3, DDB, KMS, SM, SSM, ECR, Logs)
- [ ] Baseline IAM roles (ec2, ecs-task, lambda, codedeploy, github-actions)
- [ ] KMS CMKs per data category (`rds`, `s3`, `ebs`, `secrets`)
- [ ] CloudTrail org-wide → audit-log account
- [ ] AWS Config + Security Hub + GuardDuty enabled
- [ ] Network ACLs + base Security Groups
- [ ] Bastion or SSM Session Manager configured

**Deliverables**: `01-architecture/`, `06-networking/` artifacts wired up.

---

## Phase 2 — Core Infrastructure (Weeks 3–4)

**Goal**: data + compute backbone running, no app yet.

- [ ] RDS MySQL Multi-AZ provisioned (`fishnet-prod-mysql`)
- [ ] Apply `04-databases/schema.sql`
- [ ] Read replica (analytics) in primary region
- [ ] ElastiCache Redis cluster
- [ ] Amazon Timestream database + table
- [ ] EC2 launch template with `08-automation-scripts/server-bootstrap.sh` as user-data
- [ ] Auto Scaling Group + ALB + Target Group + health check
- [ ] ECS cluster `fishnet-cluster` (Fargate-only)
- [ ] S3 buckets: `fishnet-static-assets`, `fishnet-data-lake`, `fishnet-backups`, `fishnet-compliance-archive`
- [ ] CloudFront distribution in front of ALB + S3
- [ ] WAF web ACL attached

**Verify**: `curl https://app.fishnet.cloud/healthz` returns 200 via ALB → EC2.

---

## Phase 3 — App + DB Layer (Weeks 5–6)

**Goal**: actual application running, migrated data, basic CRUD working.

- [ ] Web tier deployed (Apache/Nginx) via Git deploy script (`08-automation-scripts/deploy-web.sh`)
- [ ] First 4 ECS services deployed (`feed-svc`, `harvest-svc`, `compliance-svc`, `notification-svc`)
- [ ] Cognito user pool + groups (`admin`, `regional_mgr`, `operator`, `vet`, `compliance`)
- [ ] First admin user invited (you)
- [ ] Seed data: 3 regions, 12 farms, 50 ponds, sample batches
- [ ] Spreadsheets imported via one-shot ETL Lambda
- [ ] Smoke test all 8 product modules from `09-product-modules/`

---

## Phase 4 — IoT + Analytics (Weeks 7–8)

**Goal**: live pond sensors flowing data; first dashboards visible.

- [ ] IoT Core: register first 50 things (one per pond) with cert + policy
- [ ] IoT Greengrass image built for Raspberry Pi at each farm
- [ ] Field deployment: install Pi + sensors at pilot farm (in-person trip)
- [ ] IoT Rule: route to Timestream + Kinesis Firehose + Lambda alert handler
- [ ] DynamoDB live-dashboard cache populated
- [ ] QuickSight datasets (RDS + S3) created
- [ ] First 3 dashboards: Ops Hub, Manager Hub, Compliance Hub

---

## Phase 5 — Security Hardening (Week 9)

- [ ] Penetration test (external vendor)
- [ ] WAF rule audit (OWASP managed + custom rate limits)
- [ ] IAM Access Analyzer findings → 0 cross-account exposures
- [ ] Secrets Manager rotation enabled (30 d) for all DB users
- [ ] GuardDuty findings reviewed; runbook for each finding type
- [ ] Cognito MFA enforced for managers+
- [ ] CIS benchmark applied to AMIs (re-bake)
- [ ] Backup encryption verified end-to-end (KMS key audit)

---

## Phase 6 — Monitoring + Alerting (Week 10)

- [ ] CloudWatch dashboards for: web tier, DB, IoT, business KPIs
- [ ] All alarms from `07-monitoring/§3` provisioned via Terraform
- [ ] SNS topics + Slack/PagerDuty/SMS routing tested with synthetic alarm
- [ ] CloudWatch Logs Insights queries saved as named queries
- [ ] On-call rotation + runbook PRs merged
- [ ] Aquaculture-specific: water-quality SMS alert tested with low-DO simulation

---

## Phase 7 — DR Drill (Week 11)

- [ ] DR region (Singapore) deployed as warm-standby (Terraform `region=ap-southeast-1`)
- [ ] S3 Cross-Region Replication enabled on data-lake + backups
- [ ] RDS cross-region read replica
- [ ] DynamoDB Global Tables
- [ ] Route 53 health checks + failover record
- [ ] **Game day**: simulate primary region failure → measure actual RTO/RPO
- [ ] Update DR runbook based on observed gaps

---

## Phase 8 — Cutover + UAT (Week 12)

- [ ] User training (admins, managers, operators, vets, compliance)
- [ ] Pilot region (Maharashtra Coast) go-live
- [ ] Parallel run with old spreadsheets for 2 weeks
- [ ] Daily cutover-status standup
- [ ] Post-cutover review (what broke, what surprised us)
- [ ] Sign-off + handover doc

---

## Post-launch (ongoing)

| Cadence | Activity |
|---|---|
| Daily | Backup verification, alert triage |
| Weekly | Cost review, slow-query review |
| Monthly | Patch cycle, IAM access review, capacity check |
| Quarterly | DR drill, pen-test, RI/Savings Plan true-up |
| Yearly | Architecture review, compliance audit, AMI refresh cycle |

---

## RACI (abbreviated)

| Task | Resp | Accountable | Consulted | Informed |
|---|---|---|---|---|
| Infra Terraform | DevOps | Tech Lead | SRE | Mgmt |
| App code | App team | Engineering Mgr | Product | Ops |
| DB migration | DBA | Tech Lead | Compliance | All |
| IoT field deploy | Field eng | Ops Lead | Vendor | Mgmt |
| Security audit | Security | CISO | External pentester | Board |
| User training | Product | Customer Success | Ops | All users |

---

## Risk Register (top 5)

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Coastal connectivity drops | High | Med | Greengrass edge buffering, 24 h offline-capable |
| Sensor calibration drift | Med | High | Monthly calibration SOP + auto-detect drift via Athena |
| Cost overrun on data egress | Med | Med | CloudFront caching + budget alerts |
| Compliance audit gap | Low | High | Immutable audit_log + Glacier Deep Archive 7 y |
| Key-person dependency | Med | Med | Runbooks + IaC + pair-on-call |
