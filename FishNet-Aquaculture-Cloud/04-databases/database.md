# Cloud Databases — FishNet MySQL / MariaDB on RDS

Operational data store for farms, ponds, fish batches, feed, harvests, sensors, users, and compliance audit logs.

---

## 1. Database Choice

| Option | Verdict | Why |
|---|---|---|
| **RDS MySQL 8.0** ✅ | **Selected** | Wide ecosystem, JSON columns, Window functions, mature replication |
| RDS MariaDB | Acceptable alternative | Same SQL syntax; chose MySQL for AWS feature parity (RDS Proxy, Blue/Green deploy) |
| Aurora MySQL | Considered | 5× perf but ~2× cost — overkill for pilot; recommended for production at scale |

---

## 2. Schema Design

### 2.1 Entity overview
```
regions  ──< farms  ──< ponds  ──< batches  ──< harvests
                              │             └─< health_records
                              │             └─< feed_records
                              └─< sensors  ──< sensor_readings (→ Timestream, not RDS)
users  ──< user_roles  ──> roles ──< role_permissions
audit_log (append-only)
```

### 2.2 DDL — see `schema.sql` in this folder
Key tables, simplified:

```sql
CREATE TABLE regions (
  region_id    INT PRIMARY KEY AUTO_INCREMENT,
  name         VARCHAR(100) NOT NULL,
  country      VARCHAR(2) NOT NULL,
  manager_id   INT,
  created_at   TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE farms (
  farm_id      INT PRIMARY KEY AUTO_INCREMENT,
  region_id    INT NOT NULL,
  name         VARCHAR(100) NOT NULL,
  latitude     DECIMAL(10,7),
  longitude    DECIMAL(10,7),
  area_hectare DECIMAL(8,2),
  status       ENUM('active','inactive','maintenance') DEFAULT 'active',
  FOREIGN KEY (region_id) REFERENCES regions(region_id),
  INDEX idx_region (region_id)
);

CREATE TABLE ponds (
  pond_id      INT PRIMARY KEY AUTO_INCREMENT,
  farm_id      INT NOT NULL,
  code         VARCHAR(20) UNIQUE NOT NULL,        -- e.g., "P-MUM-001"
  area_m2      DECIMAL(8,2),
  depth_m      DECIMAL(4,2),
  species      VARCHAR(50),                         -- "Tilapia", "Rohu", "Shrimp"
  status       ENUM('stocked','empty','prep','quarantine') DEFAULT 'empty',
  FOREIGN KEY (farm_id) REFERENCES farms(farm_id),
  INDEX idx_farm (farm_id)
);

CREATE TABLE batches (
  batch_id     BIGINT PRIMARY KEY AUTO_INCREMENT,
  pond_id      INT NOT NULL,
  species      VARCHAR(50) NOT NULL,
  fingerling_count INT NOT NULL,
  stocked_on   DATE NOT NULL,
  expected_harvest_on DATE,
  status       ENUM('growing','harvested','lost') DEFAULT 'growing',
  FOREIGN KEY (pond_id) REFERENCES ponds(pond_id),
  INDEX idx_pond_status (pond_id, status)
);

CREATE TABLE feed_records (
  feed_id      BIGINT PRIMARY KEY AUTO_INCREMENT,
  batch_id     BIGINT NOT NULL,
  fed_at       TIMESTAMP NOT NULL,
  feed_type    VARCHAR(50),
  qty_kg       DECIMAL(8,2),
  cost_inr     DECIMAL(10,2),
  operator_id  INT,
  FOREIGN KEY (batch_id) REFERENCES batches(batch_id),
  INDEX idx_batch_date (batch_id, fed_at)
);

CREATE TABLE health_records (
  health_id    BIGINT PRIMARY KEY AUTO_INCREMENT,
  batch_id     BIGINT NOT NULL,
  observed_at  TIMESTAMP NOT NULL,
  mortality    INT DEFAULT 0,
  observation  TEXT,
  vet_id       INT,
  treatment    VARCHAR(200),
  FOREIGN KEY (batch_id) REFERENCES batches(batch_id),
  INDEX idx_batch_date (batch_id, observed_at)
);

CREATE TABLE harvests (
  harvest_id   BIGINT PRIMARY KEY AUTO_INCREMENT,
  batch_id     BIGINT NOT NULL UNIQUE,
  harvested_on DATE NOT NULL,
  total_kg     DECIMAL(10,2),
  avg_weight_g DECIMAL(8,2),
  revenue_inr  DECIMAL(12,2),
  buyer_name   VARCHAR(100),
  invoice_no   VARCHAR(50),
  FOREIGN KEY (batch_id) REFERENCES batches(batch_id)
);

CREATE TABLE sensors (
  sensor_id    INT PRIMARY KEY AUTO_INCREMENT,
  pond_id      INT NOT NULL,
  type         ENUM('DO','pH','TEMP','SALINITY','NH3') NOT NULL,
  serial_no    VARCHAR(50) UNIQUE,
  installed_on DATE,
  status       ENUM('active','faulty','retired') DEFAULT 'active',
  FOREIGN KEY (pond_id) REFERENCES ponds(pond_id)
);

CREATE TABLE users (
  user_id      INT PRIMARY KEY AUTO_INCREMENT,
  email        VARCHAR(150) UNIQUE NOT NULL,
  full_name    VARCHAR(100) NOT NULL,
  cognito_sub  VARCHAR(50) UNIQUE,                 -- maps to Cognito user
  region_id    INT,
  is_active    BOOLEAN DEFAULT TRUE,
  created_at   TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  INDEX idx_region (region_id)
);

CREATE TABLE roles (
  role_id      INT PRIMARY KEY AUTO_INCREMENT,
  name         VARCHAR(50) UNIQUE NOT NULL,        -- 'admin','regional_mgr','operator','vet','compliance'
  description  VARCHAR(200)
);

CREATE TABLE user_roles (
  user_id INT, role_id INT,
  PRIMARY KEY(user_id, role_id),
  FOREIGN KEY(user_id) REFERENCES users(user_id),
  FOREIGN KEY(role_id) REFERENCES roles(role_id)
);

CREATE TABLE audit_log (
  audit_id     BIGINT PRIMARY KEY AUTO_INCREMENT,
  user_id      INT,
  action       VARCHAR(100) NOT NULL,
  entity_type  VARCHAR(50),
  entity_id    BIGINT,
  ip_address   VARCHAR(45),
  details      JSON,
  occurred_at  TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  INDEX idx_user_time (user_id, occurred_at),
  INDEX idx_entity (entity_type, entity_id)
) ENGINE=InnoDB ROW_FORMAT=COMPRESSED;
```

> Sensor *readings* deliberately go to **Timestream**, not RDS — at 50 ponds × 6 sensors × 1 reading/min, RDS would balloon to >10 GB/month per region with poor query patterns.

### 2.3 Sample queries

**Top 5 most productive farms last quarter:**
```sql
SELECT f.name, SUM(h.total_kg) AS yield_kg, SUM(h.revenue_inr) AS revenue
FROM harvests h
JOIN batches b ON h.batch_id = b.batch_id
JOIN ponds p ON b.pond_id = p.pond_id
JOIN farms f ON p.farm_id = f.farm_id
WHERE h.harvested_on BETWEEN '2026-01-01' AND '2026-03-31'
GROUP BY f.farm_id, f.name
ORDER BY yield_kg DESC
LIMIT 5;
```

**Feed Conversion Ratio per batch (key aquaculture KPI):**
```sql
SELECT b.batch_id,
       SUM(fr.qty_kg) AS total_feed_kg,
       h.total_kg AS harvest_kg,
       ROUND(SUM(fr.qty_kg) / NULLIF(h.total_kg,0), 2) AS fcr
FROM batches b
JOIN feed_records fr ON b.batch_id = fr.batch_id
JOIN harvests h ON b.batch_id = h.batch_id
GROUP BY b.batch_id, h.total_kg
HAVING fcr IS NOT NULL
ORDER BY fcr ASC;       -- lower FCR = more efficient
```

---

## 3. RDS Configuration

```bash
aws rds create-db-instance \
  --db-instance-identifier fishnet-prod-mysql \
  --engine mysql \
  --engine-version 8.0.36 \
  --db-instance-class db.r6g.large \
  --allocated-storage 200 \
  --max-allocated-storage 1000 \
  --storage-type gp3 \
  --storage-encrypted \
  --kms-key-id alias/fishnet-rds-cmk \
  --master-username fishnet_admin \
  --manage-master-user-password \
  --vpc-security-group-ids sg-0db1111 \
  --db-subnet-group-name fishnet-db-subnets \
  --multi-az \
  --backup-retention-period 7 \
  --preferred-backup-window 19:00-21:00 \    # off-peak IST
  --preferred-maintenance-window sun:21:30-sun:22:30 \
  --enable-performance-insights \
  --performance-insights-retention-period 7 \
  --enable-cloudwatch-logs-exports '["error","slowquery","audit"]' \
  --deletion-protection \
  --copy-tags-to-snapshot
```

### Parameter group tuning
```
innodb_buffer_pool_size = 12884901888         # ~75% of 16 GB
slow_query_log = 1
long_query_time = 2
log_queries_not_using_indexes = 1
max_connections = 500
```

### Read replicas
```bash
# Analytics replica
aws rds create-db-instance-read-replica \
  --db-instance-identifier fishnet-prod-mysql-analytics \
  --source-db-instance-identifier fishnet-prod-mysql \
  --db-instance-class db.r6g.large

# Cross-region DR replica
aws rds create-db-instance-read-replica \
  --db-instance-identifier fishnet-dr-mysql \
  --source-db-instance-identifier arn:aws:rds:ap-south-1:123:db:fishnet-prod-mysql \
  --destination-region ap-southeast-1 \
  --kms-key-id alias/fishnet-rds-cmk-dr
```

---

## 4. Backup Procedures

| Tier | Mechanism | Frequency | Retention |
|---|---|---|---|
| **Automated snapshot** | RDS managed | Daily, off-peak | 7 days |
| **PITR** | Continuous WAL | Continuous | 7 days |
| **Manual snapshot** | Pre-deploy + monthly | On demand | Indefinite (manual cleanup) |
| **Logical export** | `mysqldump` → S3 | Weekly | 1 year |
| **Cross-region copy** | Snapshot copy | Daily | 30 days |

### Logical backup script (`/opt/fishnet/scripts/backup-mysql-to-s3.sh`)
```bash
#!/bin/bash
set -euo pipefail
DATE=$(date -u +"%Y%m%d_%H%M%S")
HOST=fishnet-prod-mysql.xxx.ap-south-1.rds.amazonaws.com
USER=fishnet_backup
DB=fishnet
S3="s3://fishnet-backups/mysql/$DATE.sql.gz"

# Fetch creds from Secrets Manager
SECRET=$(aws secretsmanager get-secret-value --secret-id fishnet/mysql/backup --query SecretString --output text)
PASSWORD=$(echo "$SECRET" | jq -r .password)

mysqldump -h $HOST -u $USER -p"$PASSWORD" \
  --single-transaction --quick --routines --triggers --events \
  --set-gtid-purged=OFF \
  $DB | gzip | aws s3 cp - $S3 \
    --sse aws:kms --sse-kms-key-id alias/fishnet-s3-cmk \
    --storage-class STANDARD_IA

# Verify
aws s3api head-object --bucket fishnet-backups --key "mysql/$DATE.sql.gz" >/dev/null \
    && echo "Backup ok: $S3" \
    || { echo "Backup verify failed"; exit 1; }
```

---

## 5. Recovery Strategies

### 5.1 Point-in-Time Recovery (PITR)
```bash
aws rds restore-db-instance-to-point-in-time \
  --source-db-instance-identifier fishnet-prod-mysql \
  --target-db-instance-identifier fishnet-recovered \
  --restore-time 2026-06-14T03:30:00Z \
  --db-instance-class db.r6g.large \
  --vpc-security-group-ids sg-0db1111 \
  --db-subnet-group-name fishnet-db-subnets
```

### 5.2 Restore from snapshot
```bash
aws rds restore-db-instance-from-db-snapshot \
  --db-instance-identifier fishnet-restored \
  --db-snapshot-identifier rds:fishnet-prod-mysql-2026-06-14
```

### 5.3 Logical restore from S3 dump
```bash
aws s3 cp s3://fishnet-backups/mysql/20260614_020000.sql.gz - | \
  gunzip | mysql -h fishnet-restored.xxx.rds.amazonaws.com -u fishnet_admin -p fishnet
```

### 5.4 Cross-region failover (DR)
1. Promote `fishnet-dr-mysql` read replica:
   ```bash
   aws rds promote-read-replica --db-instance-identifier fishnet-dr-mysql --region ap-southeast-1
   ```
2. Update app connection string via Parameter Store.
3. Route 53 failover record flips automatically once health check fails.

### 5.5 Recovery validation checklist
- [ ] Row count for top 5 tables matches expected baseline (±0.1%)
- [ ] Latest `audit_log.occurred_at` within RPO window
- [ ] App health check returns 200
- [ ] Background jobs resumed (cron, ECS schedules)
- [ ] Stakeholder sign-off email sent
