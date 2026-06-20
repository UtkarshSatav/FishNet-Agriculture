# Cloud Networking — FishNet VPC, Subnets, Security

Network design isolates tiers, restricts blast radius, and provides secure paths for both end users and remote coastal-farm admins.

---

## 1. VPC Layout (per region)

| Item | Primary (Mumbai) | DR (Singapore) |
|---|---|---|
| VPC CIDR | `10.0.0.0/16` | `10.1.0.0/16` |
| AZs used | 3 | 2 |
| DNS hostnames | enabled | enabled |
| Tenancy | default | default |

### Subnet plan — Mumbai region

| Subnet | CIDR | AZ | Tier | Route Default |
|---|---|---|---|---|
| `pub-1a` | 10.0.1.0/24 | ap-south-1a | Public | IGW |
| `pub-1b` | 10.0.2.0/24 | ap-south-1b | Public | IGW |
| `pub-1c` | 10.0.3.0/24 | ap-south-1c | Public | IGW |
| `app-1a` | 10.0.11.0/24 | ap-south-1a | Private (app) | NAT GW (1a) |
| `app-1b` | 10.0.12.0/24 | ap-south-1b | Private (app) | NAT GW (1b) |
| `app-1c` | 10.0.13.0/24 | ap-south-1c | Private (app) | NAT GW (1c) |
| `db-1a` | 10.0.21.0/24 | ap-south-1a | Private (data) | No internet |
| `db-1b` | 10.0.22.0/24 | ap-south-1b | Private (data) | No internet |
| `db-1c` | 10.0.23.0/24 | ap-south-1c | Private (data) | No internet |
| `iot-1a` | 10.0.31.0/24 | ap-south-1a | Private (IoT) | NAT GW (1a) |
| `iot-1b` | 10.0.32.0/24 | ap-south-1b | Private (IoT) | NAT GW (1b) |

> /24 = 256 addresses, AWS reserves 5 → 251 usable per subnet. Plenty of room.

---

## 2. IP Addressing Strategy

- **Private CIDR** chosen from RFC 1918 (`10.0.0.0/8`) to avoid collisions with on-prem.
- **Non-overlapping** with DR region (`10.1.0.0/16`) so VPC peering / Transit Gateway is possible later.
- **CIDR reservations** for future use: `10.0.100.0/22` reserved for analytics expansion.
- **No public IPs on app/data tier** — only ALB and NAT have public IPs.
- **IPv6 dual-stack**: enabled on public subnets only.

---

## 3. Public vs Private Network Access

```
Internet ──▶ CloudFront ──▶ ALB (public subnet) ──▶ EC2/ECS (private app)
                                                            │
                                                            ▼
                                                  RDS / Cache (private data)

Outbound: EC2 (private) ──▶ NAT GW (public) ──▶ Internet
S3/DynamoDB: EC2 ──▶ VPC Gateway Endpoint (stays on AWS backbone)
```

### VPC Endpoints — keep traffic off public internet
| Endpoint | Type | Used by |
|---|---|---|
| `com.amazonaws.ap-south-1.s3` | Gateway | App + Backups |
| `com.amazonaws.ap-south-1.dynamodb` | Gateway | App |
| `com.amazonaws.ap-south-1.secretsmanager` | Interface | App |
| `com.amazonaws.ap-south-1.kms` | Interface | App + RDS |
| `com.amazonaws.ap-south-1.ssm` | Interface | Session Manager |
| `com.amazonaws.ap-south-1.ssmmessages` | Interface | Session Manager |
| `com.amazonaws.ap-south-1.ec2messages` | Interface | Session Manager |
| `com.amazonaws.ap-south-1.ecr.api` | Interface | ECS image pull |
| `com.amazonaws.ap-south-1.ecr.dkr` | Interface | ECS image pull |
| `com.amazonaws.ap-south-1.logs` | Interface | CloudWatch |

---

## 4. Firewall Rules / Security Groups

### Principle: deny by default, least privilege per service.

| SG Name | Inbound | Outbound |
|---|---|---|
| `sg-alb` | 443 from `0.0.0.0/0`<br>80 from `0.0.0.0/0` (redirect→443) | All to `sg-web` |
| `sg-web` | 80 from `sg-alb`<br>2222 from `sg-bastion` | 3306 to `sg-rds`<br>6379 to `sg-redis`<br>443 to `0.0.0.0/0` |
| `sg-rds` | 3306 from `sg-web`, `sg-feed-svc`, `sg-harvest-svc` | none |
| `sg-redis` | 6379 from `sg-web`, `sg-feed-svc` | none |
| `sg-bastion` | 22/2222 from corporate VPN CIDR only | 2222 to `sg-web` |
| `sg-iot-ingestion` | 8883 (MQTT/TLS) via IoT Core (managed) | 443 to AWS APIs |
| `sg-fargate` | task port from `sg-internal-alb` | 3306 to `sg-rds`, 443 to internet |

### NACLs (stateless, defense-in-depth)
- Public subnet NACL: allow inbound 80/443 from internet; allow ephemeral 1024-65535 outbound.
- Private DB NACL: deny all inbound from internet, allow only from VPC CIDR `10.0.0.0/16` on 3306.

---

## 5. Route Tables

| Route Table | Routes |
|---|---|
| `rt-public` | `10.0.0.0/16 → local` <br> `0.0.0.0/0 → igw-xxx` |
| `rt-app-1a` | `10.0.0.0/16 → local` <br> `0.0.0.0/0 → nat-1a` <br> `pl-s3 → vpce-s3` |
| `rt-app-1b` | same with `nat-1b` |
| `rt-app-1c` | same with `nat-1c` |
| `rt-db` | `10.0.0.0/16 → local` only (no internet) |

---

## 6. Secure Administrative Access — Options

### Option A: Bastion Host (SSH jump)
- Single hardened EC2 in public subnet
- SSH from corp VPN IPs only
- MFA via Duo PAM module
- Session logged via `script` + shipped to CloudWatch

### Option B: ⭐ AWS Systems Manager Session Manager (recommended)
- **No bastion, no open ports, no SSH keys to rotate**
- IAM-controlled access (`ssm:StartSession` permission required)
- All session traffic via VPC interface endpoints (no public network)
- Full session recording to S3 + CloudWatch

```bash
aws ssm start-session --target i-0web1234
# or with SSH-like port forwarding to access RDS:
aws ssm start-session --target i-0web1234 \
  --document-name AWS-StartPortForwardingSessionToRemoteHost \
  --parameters '{"host":["fishnet-prod.xxx.rds.amazonaws.com"],"portNumber":["3306"],"localPortNumber":["3307"]}'
```

### Option C: AWS Client VPN
For internal admin web tools (Grafana, Kibana, internal dashboards). Mutual TLS with per-user certs; logs to CloudWatch.

---

## 7. Connectivity to Coastal Farm Sites

| Site | Connection | Use |
|---|---|---|
| HQ Mumbai | Site-to-Site VPN | Office network → VPC |
| Coastal farms (12 sites) | IoT Greengrass + 4G cellular | Sensor data + remote management |
| DR site | Inter-region VPC Peering | Replication, failover |

### Transit Gateway (future)
When farm count > 25, replace point-to-point VPN with **AWS Transit Gateway** as a hub, attaching all VPCs + on-prem.

---

## 8. DNS — Route 53

| Record | Type | Routing | Purpose |
|---|---|---|---|
| `app.fishnet.cloud` | A (alias) | Failover (primary → ALB Mumbai, secondary → ALB SG) | Web app |
| `api.fishnet.cloud` | A (alias) | Latency-based | API endpoints |
| `*.internal.fishnet.cloud` | Private hosted zone | inside VPC | Service discovery |
| `monitor.fishnet.cloud` | A | weighted | Grafana / dashboards |

Health checks ping `/healthz` every 30 s from 3 regions; 3 consecutive failures → failover.

---

## 9. Threat Model — short summary

| Threat | Mitigation |
|---|---|
| Public web tier exploit | WAF (OWASP), CloudFront, Shield Standard |
| Lateral movement from compromised EC2 | Strict SG; data tier accepts only from app SG |
| Stolen long-lived credentials | IAM roles only; STS short tokens; Secrets Manager rotation |
| Data exfiltration via DNS | VPC DNS firewall + GuardDuty |
| DDoS | Shield + CloudFront + per-IP WAF rate limit |
| Insider misuse | CloudTrail + GuardDuty findings + audit_log table |
