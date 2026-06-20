# FishNet Aquaculture Cloud — Deliverable Evidence Map




**Student:** Utkarsh · **Domain:** Aquaculture Management · **Region:** ap-south-1 (Mumbai)

**App:** FishNet Dashboard — live farm/pond KPIs served from RDS via a Docker API behind Nginx.




This document maps each deliverable required by the case-study brief to its **artifact in this repository** and the **screenshot evidence** in the report.




---




## A. Minimum Architecture (must-haves)




| # | Deliverable | AWS Resource | Repo Artifact | Screenshot Ref |

|---|---|---|---|---|

| 1 | **Compute — 1 EC2 Instance** | EC2 fishnet-web-01 (t2.micro, Amazon Linux 2023) | STEP-BY-STEP-GUIDE.md §4 · 08-automation-scripts/server-bootstrap.sh | SS-01-ec2-running.png |

| 2 | **Database — MySQL (RDS preferred)** | RDS fishnet-db (MySQL 8.0, db.t3.micro, encrypted, private) | 04-databases/schema.sql · Guide §6 | SS-02-rds-available.png, SS-03-mysql-tables.png |

| 3 | **Storage — S3 Bucket** | fishnet-backups-<acct> (versioned + encrypted + lifecycle → Glacier) · fishnet-reports-<acct> | Guide §8 | SS-04-s3-buckets.png, SS-05-s3-backup-objects.png |

| 4 | **Networking — VPC + Public Subnet + SG** | Custom VPC 10.0.0.0/16, 2 public + 2 private subnets across 2 AZs; SGs sg-web, sg-rds, sg-alb | 06-networking/networking.md · diagrams/architecture-diagram.txt · Guide §3 | SS-06-vpc-map.png, SS-07-security-groups.png |

| 5 | **Monitoring — CloudWatch Metrics** | CW Agent shipping mem/disk + log groups fishnet/web/*; alarms for EC2 CPU, disk %, RDS CPU; SNS topic fishnet-alerts | 07-monitoring/monitoring.md · Guide §10 | SS-08-cw-dashboard.png, SS-09-alarm-state.png, SS-10-alarm-email.png |

| 6 | **Security — IAM Users/Roles** | Admin IAM user utkarsh-admin + MFA; EC2 role FishNetEC2Role (S3, CW, SSM, Secrets) | Guide §1 + §9 | SS-11-iam-user-mfa.png, SS-12-iam-role-policies.png |

| 7 | **Linux Administration** | Groups fishnet-adminfishnet-app; service user fishnet; cron jobs in /etc/cron.d/fishnet; systemctl for nginx + docker; hardened SSH | 02-linux-admin/ · Guide §4.5–§4.6 | SS-13-linux-users.png, SS-14-cron-job.png, SS-15-systemctl-services.png |

| 8 | **Docker — Containerized App** | fishnet-api Python 3.12 container, Nginx reverse proxy at /api/, docker-compose (api+redis+visualizer), pushed to ECR | 05-docker/ · Guide §7 + §12 | SS-16-docker-ps.png, SS-17-curl-api.png, SS-18-ecr-image.png |

| 9 | **Automation — Shell Scripts** | 6 scripts: backup, deploy, disk-health, water-quality report, feed-inventory, server-bootstrap | 08-automation-scripts/ | SS-19-backup-script-run.png, SS-20-cron-log.png |

| 10 | **Documentation — Diagram + Cost + Screenshots** | Architecture diagram, pricing/TCO doc, this evidence map, HTML report | diagrams/architecture-diagram.txt (+ rendered PNG) · 10-pricing/pricing.md · FishNet-Report.html | SS-21-architecture-diagram.png, SS-22-cost-dashboard.png |




---




## B. Business Application




| Layer | Implementation | Evidence |

|---|---|---|

| Frontend | /var/www/fishnet/index.html — KPI cards, live farm + pond tables, 15 s refresh | SS-23-dashboard-browser.png |

| API | Python http.server in Docker — /api/summary, /api/farms, /api/ponds; reads creds from Secrets Manager | SS-24-api-json-response.png |

| Data | RDS MySQL seeded with regions, farms, ponds; live update demo (insert row → KPI changes) | SS-25-live-update-before.png, SS-26-live-update-after.png |




---




## C. Beyond-Minimum (extra credit)




| Capability | What it proves | Evidence |

|---|---|---|

| ALB + Auto Scaling Group across 2 AZs | High availability + horizontal scale | SS-27-alb-targets-healthy.png, SS-28-asg-config.png |

| Cognito User Pool + 5 RBAC groups | Authentication + role-based access | SS-29-cognito-groups.png |

| Secrets Manager fishnet/mysql/admin) | No hardcoded credentials | SS-30-secrets-manager.png |

| ECR repository | Production-style container registry | SS-18-ecr-image.png |

| Private subnets for RDS | Defense-in-depth network design | SS-06-vpc-map.png |

| Lifecycle policy (S3 → Glacier @ 90d) | Cost-optimized long-term retention | SS-31-s3-lifecycle.png |

| Cost guardrails ($5 budget + anomaly detector) | FinOps discipline | SS-22-cost-dashboard.png, SS-32-budget-alert.png |




---




## D. Demo Flow (for viva)




1. AWS Console → VPC resource map → explain 2-AZ public/private layout.

2. EC2 → Session Manager into fishnet-web-01 → run htop, cat /etc/cron.d/fishnet, systemctl status nginx docker, docker ps.

3. Browser → http://<alb-dns>/ → live FishNet dashboard with RDS-backed KPIs.

4. MySQL CLI → INSERT INTO ponds … → refresh browser → KPI changes (proves live).

5. CloudWatch → FishNet-Ops dashboard → metrics + log widget.

6. SSH → stress --cpu 2 --timeout 600 → watch CPU rise → alarm fires → email arrives.

7. S3 console → fishnet-backups-*/mysql/ → latest backup timestamp.

8. Billing → Budgets → spend at/near $0 inside Free Tier.




---




## E. Cleanup Checklist (post-demo)




Run guide §15 same day as demo to avoid ALB / ASG hourly charges. Order: ASG → LT → ALB → TG → EC2 → AMI/snapshot → RDS (disable deletion protection first) → RDS snapshots/subnet group → S3 empty+delete → Secrets Manager → CloudWatch → SNS → ECR → Cognito → VPC.




---




## F. Mapping at a Glance




```

Brief Requirement          →  Folder/Script                →  Screenshot

─────────────────────────────────────────────────────────────────────────

Cloud Architecture          →  01-architecture/, diagrams/  →  SS-21

Linux Administration        →  02-linux-admin/              →  SS-13..15

EC2/VM Deployment           →  03-vm-deployment/            →  SS-01

MySQL/MariaDB               →  04-databases/                →  SS-02, SS-03

Docker                      →  05-docker/                   →  SS-16..18

VPC & Networking            →  06-networking/               →  SS-06, SS-07

Monitoring                  →  07-monitoring/               →  SS-08..10

Automation Scripts          →  08-automation-scripts/       →  SS-19, SS-20

Pricing Analysis            →  10-pricing/pricing.md        →  SS-22

Reporting Dashboards        →  09-product-modules/, app UI  →  SS-23..26

```




**Status: All 10 case-study deliverables are implemented in AWS. Pending only: capture the 32 screenshots above, render the architecture diagram as PNG, paste both into FishNet-Report.html.**

Create documentation as in the format mentioned above and capture all the screenshots as mentioned and create this document in the notion. 