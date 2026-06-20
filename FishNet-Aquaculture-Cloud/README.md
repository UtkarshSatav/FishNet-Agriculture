# FishNet Aquaculture Management Cloud — AWS Case Study

> Centralized, multi-region, IoT-enabled cloud platform for enterprise aquaculture & marine farming operations.

---

## 1. Executive Summary

FishNet operates fish farms across multiple coastal regions but currently relies on spreadsheets, isolated apps, and manual reporting. This case study proposes a fully managed **AWS-based platform** that unifies operations, ingests real-time pond sensor data, supports role-based access for staff, and provides multi-region disaster recovery.

**Why aquaculture is different from a typical SaaS workload:**
- **Water quality is life-critical** — dissolved oxygen below 3 mg/L can kill an entire pond within hours. Real-time IoT ingestion and alerting are mandatory, not optional.
- **Highly regulated** — food traceability (batch → harvest → buyer) is a compliance requirement, so immutable audit logs and long-term archival matter.
- **Coastal connectivity is unreliable** — the edge tier must buffer locally and sync when connectivity returns.

This drives the architecture decisions throughout the document.

---

## 2. Solution Overview

| Layer | AWS Services | Purpose |
|---|---|---|
| **Edge / IoT** | AWS IoT Core, IoT Greengrass, Kinesis Data Streams | Pond sensor ingestion (DO, pH, temp, salinity, NH₃) |
| **Compute** | EC2 Auto Scaling, ECS Fargate, Lambda | Web app, microservices, event-driven alerts |
| **Storage** | S3 (data lake), EBS (block), EFS (shared), Glacier (archive) | Tiered storage by access pattern |
| **Database** | RDS MySQL Multi-AZ, Amazon Timestream, DynamoDB, ElastiCache | Operational, time-series, real-time, cache |
| **Networking** | VPC, Subnets (public/private/DB/IoT), ALB, NAT GW, Route 53, CloudFront | Secure, scalable network fabric |
| **Security** | IAM, Cognito, KMS, Secrets Manager, WAF, GuardDuty | Identity, encryption, threat detection |
| **Analytics** | Athena, Glue, QuickSight, EMR | Reporting, BI, executive dashboards |
| **Monitoring** | CloudWatch, CloudTrail, AWS Config, SNS | Metrics, logs, audit, alerting |
| **DR** | Cross-region replication, Route 53 failover | RPO 5 min / RTO 30 min |
| **DevOps** | CodePipeline, CodeBuild, CodeDeploy, Terraform | IaC, CI/CD |

---

## 3. Folder Map

```
FishNet-Aquaculture-Cloud/
├── README.md                       ← you are here
├── 01-architecture/                Cloud architecture, HA, multi-region, IoT
├── 02-linux-admin/                 Users, perms, packages, cron, logs
├── 03-vm-deployment/               EC2 + Apache/Nginx, SSH, SCP, git deploy
├── 04-databases/                   MySQL schema, backup, recovery, replication
├── 05-docker/                      Dockerfiles, docker-compose, lifecycle
├── 06-networking/                  VPC, subnets, SGs, NACLs, firewall
├── 07-monitoring/                  CloudWatch metrics, alarms, log queries
├── 08-automation-scripts/          Backup, deploy, maintenance shell scripts
├── 09-product-modules/             Dashboard, RBAC, workflow, reporting specs
├── 10-pricing/                     Cost breakdown, TCO, optimization
└── diagrams/                       ASCII architecture diagrams
```

---

## 4. Implementation Roadmap (12-week plan)

| Week | Phase | Deliverables |
|---|---|---|
| 1–2 | **Foundation** | AWS Organization, IAM baseline, VPC, Route 53 zones |
| 3–4 | **Core infra** | EC2 ASG, RDS Multi-AZ, S3 buckets, ALB, ACM certs |
| 5–6 | **App + DB layer** | Web tier deploy (Apache/Nginx), schema migration, Docker services |
| 7–8 | **IoT + Analytics** | IoT Core onboarding, Timestream ingestion, QuickSight dashboards |
| 9 | **Security hardening** | WAF, GuardDuty, SG audit, secret rotation |
| 10 | **Monitoring + alerting** | CloudWatch dashboards, SNS alert routing, runbooks |
| 11 | **DR drill** | Cross-region failover test, RPO/RTO validation |
| 12 | **Cutover + UAT** | Pilot region go-live, training, handover |

---

## 5. Success Metrics

- **Availability**: 99.95% monthly (multi-AZ + multi-region failover)
- **Sensor → alert latency**: < 30 seconds end-to-end
- **RPO**: 5 minutes  |  **RTO**: 30 minutes
- **Dashboard p95 load time**: < 2 seconds
- **Estimated infra cost**: ~$3.2k/month for pilot (3 regions, 50 ponds) — see `10-pricing/`

---

## 6. How to Read This Repo

Start with `01-architecture/architecture.md` for the big picture, then `diagrams/` for the visual layout. Each subsequent numbered folder maps 1:1 to a deliverable in the case study brief.
