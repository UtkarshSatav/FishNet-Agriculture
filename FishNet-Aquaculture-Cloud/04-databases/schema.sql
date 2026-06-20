-- =============================================================================
-- FishNet Aquaculture Management Cloud — MySQL Schema
-- Target: RDS MySQL 8.0
-- =============================================================================

CREATE DATABASE IF NOT EXISTS fishnet
  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

USE fishnet;

-- -----------------------------------------------------------------------------
-- Geography
-- -----------------------------------------------------------------------------
CREATE TABLE regions (
  region_id    INT PRIMARY KEY AUTO_INCREMENT,
  name         VARCHAR(100) NOT NULL,
  country      CHAR(2) NOT NULL,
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
  created_at   TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (region_id) REFERENCES regions(region_id),
  INDEX idx_region (region_id)
);

CREATE TABLE ponds (
  pond_id      INT PRIMARY KEY AUTO_INCREMENT,
  farm_id      INT NOT NULL,
  code         VARCHAR(20) UNIQUE NOT NULL,
  area_m2      DECIMAL(8,2),
  depth_m      DECIMAL(4,2),
  species      VARCHAR(50),
  status       ENUM('stocked','empty','prep','quarantine') DEFAULT 'empty',
  FOREIGN KEY (farm_id) REFERENCES farms(farm_id),
  INDEX idx_farm (farm_id)
);

-- -----------------------------------------------------------------------------
-- Production
-- -----------------------------------------------------------------------------
CREATE TABLE batches (
  batch_id              BIGINT PRIMARY KEY AUTO_INCREMENT,
  pond_id               INT NOT NULL,
  species               VARCHAR(50) NOT NULL,
  fingerling_count      INT NOT NULL,
  stocked_on            DATE NOT NULL,
  expected_harvest_on   DATE,
  status                ENUM('growing','harvested','lost') DEFAULT 'growing',
  FOREIGN KEY (pond_id) REFERENCES ponds(pond_id),
  INDEX idx_pond_status (pond_id, status)
);

CREATE TABLE feed_records (
  feed_id     BIGINT PRIMARY KEY AUTO_INCREMENT,
  batch_id    BIGINT NOT NULL,
  fed_at      TIMESTAMP NOT NULL,
  feed_type   VARCHAR(50),
  qty_kg      DECIMAL(8,2),
  cost_inr    DECIMAL(10,2),
  operator_id INT,
  FOREIGN KEY (batch_id) REFERENCES batches(batch_id),
  INDEX idx_batch_date (batch_id, fed_at)
);

CREATE TABLE health_records (
  health_id   BIGINT PRIMARY KEY AUTO_INCREMENT,
  batch_id    BIGINT NOT NULL,
  observed_at TIMESTAMP NOT NULL,
  mortality   INT DEFAULT 0,
  observation TEXT,
  vet_id      INT,
  treatment   VARCHAR(200),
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

-- -----------------------------------------------------------------------------
-- Sensors (metadata only — actual readings go to Timestream)
-- -----------------------------------------------------------------------------
CREATE TABLE sensors (
  sensor_id    INT PRIMARY KEY AUTO_INCREMENT,
  pond_id      INT NOT NULL,
  type         ENUM('DO','pH','TEMP','SALINITY','NH3') NOT NULL,
  serial_no    VARCHAR(50) UNIQUE,
  installed_on DATE,
  status       ENUM('active','faulty','retired') DEFAULT 'active',
  FOREIGN KEY (pond_id) REFERENCES ponds(pond_id)
);

CREATE TABLE alert_thresholds (
  threshold_id INT PRIMARY KEY AUTO_INCREMENT,
  pond_id      INT NOT NULL,
  sensor_type  ENUM('DO','pH','TEMP','SALINITY','NH3') NOT NULL,
  min_warn     DECIMAL(8,3),
  min_crit     DECIMAL(8,3),
  max_warn     DECIMAL(8,3),
  max_crit     DECIMAL(8,3),
  FOREIGN KEY (pond_id) REFERENCES ponds(pond_id),
  UNIQUE KEY uq_pond_type (pond_id, sensor_type)
);

-- -----------------------------------------------------------------------------
-- Identity & RBAC
-- -----------------------------------------------------------------------------
CREATE TABLE users (
  user_id     INT PRIMARY KEY AUTO_INCREMENT,
  email       VARCHAR(150) UNIQUE NOT NULL,
  full_name   VARCHAR(100) NOT NULL,
  cognito_sub VARCHAR(50) UNIQUE,
  region_id   INT,
  is_active   BOOLEAN DEFAULT TRUE,
  created_at  TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  INDEX idx_region (region_id)
);

CREATE TABLE roles (
  role_id     INT PRIMARY KEY AUTO_INCREMENT,
  name        VARCHAR(50) UNIQUE NOT NULL,
  description VARCHAR(200)
);

CREATE TABLE permissions (
  permission_id INT PRIMARY KEY AUTO_INCREMENT,
  code          VARCHAR(80) UNIQUE NOT NULL,
  description   VARCHAR(200)
);

CREATE TABLE user_roles (
  user_id INT, role_id INT,
  PRIMARY KEY(user_id, role_id),
  FOREIGN KEY(user_id) REFERENCES users(user_id),
  FOREIGN KEY(role_id) REFERENCES roles(role_id)
);

CREATE TABLE role_permissions (
  role_id INT, permission_id INT,
  PRIMARY KEY(role_id, permission_id),
  FOREIGN KEY(role_id) REFERENCES roles(role_id),
  FOREIGN KEY(permission_id) REFERENCES permissions(permission_id)
);

-- -----------------------------------------------------------------------------
-- Workflow / Approval Chain
-- -----------------------------------------------------------------------------
CREATE TABLE workflows (
  workflow_id  INT PRIMARY KEY AUTO_INCREMENT,
  name         VARCHAR(100) NOT NULL,
  entity_type  VARCHAR(50) NOT NULL,
  steps_json   JSON NOT NULL,
  is_active    BOOLEAN DEFAULT TRUE
);

CREATE TABLE workflow_instances (
  instance_id  BIGINT PRIMARY KEY AUTO_INCREMENT,
  workflow_id  INT NOT NULL,
  entity_id    BIGINT NOT NULL,
  current_step INT NOT NULL DEFAULT 0,
  status       ENUM('pending','approved','rejected','cancelled') DEFAULT 'pending',
  initiated_by INT,
  created_at   TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (workflow_id) REFERENCES workflows(workflow_id)
);

CREATE TABLE workflow_approvals (
  approval_id  BIGINT PRIMARY KEY AUTO_INCREMENT,
  instance_id  BIGINT NOT NULL,
  step         INT NOT NULL,
  approver_id  INT NOT NULL,
  decision     ENUM('approved','rejected') NOT NULL,
  comment      TEXT,
  decided_at   TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (instance_id) REFERENCES workflow_instances(instance_id)
);

-- -----------------------------------------------------------------------------
-- Auditing (append-only)
-- -----------------------------------------------------------------------------
CREATE TABLE audit_log (
  audit_id    BIGINT PRIMARY KEY AUTO_INCREMENT,
  user_id     INT,
  action      VARCHAR(100) NOT NULL,
  entity_type VARCHAR(50),
  entity_id   BIGINT,
  ip_address  VARCHAR(45),
  details     JSON,
  occurred_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  INDEX idx_user_time (user_id, occurred_at),
  INDEX idx_entity (entity_type, entity_id)
) ENGINE=InnoDB ROW_FORMAT=COMPRESSED;

-- =============================================================================
-- Seed data
-- =============================================================================
INSERT INTO regions (name, country) VALUES
  ('Maharashtra Coast', 'IN'),
  ('Andhra Pradesh East', 'IN'),
  ('Tamil Nadu Coast', 'IN');

INSERT INTO roles (name, description) VALUES
  ('admin',          'Full platform administration'),
  ('regional_mgr',   'Manage farms within assigned region'),
  ('operator',       'Daily farm operations'),
  ('veterinarian',   'Health records, treatment authority'),
  ('compliance',     'Read-only audit and compliance reports');

INSERT INTO permissions (code, description) VALUES
  ('farm.read',       'View farm data'),
  ('farm.write',      'Edit farm data'),
  ('pond.read',       'View pond data'),
  ('pond.write',      'Edit pond data'),
  ('batch.create',    'Create new batch'),
  ('feed.log',        'Record feed entry'),
  ('health.write',    'Record health observation'),
  ('harvest.record',  'Record harvest'),
  ('user.manage',     'Manage users & roles'),
  ('audit.read',      'View audit logs'),
  ('report.execute',  'Run reports');
