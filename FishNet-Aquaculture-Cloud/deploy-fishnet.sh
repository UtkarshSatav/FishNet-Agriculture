#!/bin/bash
#
# deploy-fishnet.sh
# Consolidates STEP-BY-STEP-GUIDE.md sections 5 + 7 + 10.2 + 11 + 12.
# Run on the EC2 fishnet-web-01 (Amazon Linux 2023) as ec2-user with sudo.
# Idempotent: safe to re-run.
#
set -euo pipefail
exec > >(tee -a /tmp/fishnet-deploy.log) 2>&1

echo "=== FishNet Deploy — $(date -Is) ==="

# ---------- 0. preflight ----------
need() { command -v "$1" >/dev/null 2>&1 || { echo "MISSING TOOL: $1"; exit 1; }; }
need aws; need docker; need nginx; need jq; need mysql; need mysqldump; need curl

ACCT=$(aws sts get-caller-identity --query Account --output text)
REGION=$(aws configure get region 2>/dev/null || true); REGION=${REGION:-ap-south-1}
BUCKET="fishnet-backups-${ACCT}"
SECRET_ID="fishnet/mysql/admin"

echo "Account=$ACCT  Region=$REGION  Bucket=$BUCKET"

# Locate RDS endpoint by identifier
RDS_ENDPOINT=$(aws rds describe-db-instances --db-instance-identifier fishnet-db \
  --query 'DBInstances[0].Endpoint.Address' --output text 2>/dev/null || true)
if [ -z "$RDS_ENDPOINT" ] || [ "$RDS_ENDPOINT" = "None" ]; then
  echo "ERROR: RDS instance 'fishnet-db' not found in region $REGION"
  exit 1
fi
echo "RDS endpoint: $RDS_ENDPOINT"

# Locate SNS topic ARN (optional — only used by backup script for failure alerts)
SNS_TOPIC=$(aws sns list-topics \
  --query "Topics[?contains(TopicArn,'fishnet-alerts')].TopicArn" --output text || true)
echo "SNS topic: ${SNS_TOPIC:-<none — backup failure emails disabled>}"

# Verify S3 bucket exists
if ! aws s3api head-bucket --bucket "$BUCKET" >/dev/null 2>&1; then
  echo "ERROR: S3 bucket '$BUCKET' missing. Run Guide §8 first."
  exit 1
fi

# Ensure Secrets Manager has DB creds — prompt once if missing
if ! aws secretsmanager describe-secret --secret-id "$SECRET_ID" >/dev/null 2>&1; then
  echo
  echo "Secret '$SECRET_ID' not found. Enter RDS admin password (input hidden):"
  read -rs DBPASS
  aws secretsmanager create-secret \
    --name "$SECRET_ID" \
    --secret-string "{\"username\":\"admin\",\"password\":\"$DBPASS\",\"host\":\"$RDS_ENDPOINT\"}" \
    >/dev/null
  unset DBPASS
  echo "Secret created."
else
  echo "Secret exists — patching host field with current RDS endpoint."
  CUR=$(aws secretsmanager get-secret-value --secret-id "$SECRET_ID" --query SecretString --output text)
  NEW=$(echo "$CUR" | jq --arg h "$RDS_ENDPOINT" '.host=$h')
  aws secretsmanager put-secret-value --secret-id "$SECRET_ID" --secret-string "$NEW" >/dev/null
fi

# ---------- 1. dirs ----------
sudo mkdir -p /opt/fishnet/{app,logs,config,scripts,backups}
sudo chown -R ec2-user:ec2-user /opt/fishnet

# ---------- 2. frontend dashboard (Guide §12.3) ----------
sudo mkdir -p /var/www/fishnet
sudo tee /var/www/fishnet/index.html >/dev/null <<'HTML'
<!DOCTYPE html>
<html><head><meta charset="UTF-8">
<title>FishNet Dashboard</title>
<style>
  *{box-sizing:border-box;margin:0;padding:0;font-family:-apple-system,Arial}
  body{background:#0d4b6b;color:#fff;min-height:100vh}
  header{padding:24px 40px;border-bottom:1px solid rgba(255,255,255,.1);display:flex;justify-content:space-between;align-items:center}
  h1{font-size:24px}
  .badge{background:#16a085;padding:4px 10px;border-radius:12px;font-size:12px}
  main{padding:40px;max-width:1200px;margin:0 auto}
  .kpis{display:grid;grid-template-columns:repeat(auto-fit,minmax(180px,1fr));gap:16px;margin-bottom:30px}
  .kpi{background:rgba(255,255,255,.08);padding:20px;border-radius:8px;border-left:4px solid #16a085}
  .kpi .lbl{font-size:11px;text-transform:uppercase;opacity:.7;letter-spacing:1px}
  .kpi .val{font-size:36px;font-weight:bold;color:#16a085;margin-top:6px}
  .grid{display:grid;grid-template-columns:1fr 1fr;gap:20px}
  .card{background:rgba(255,255,255,.06);border-radius:8px;padding:20px}
  .card h2{font-size:16px;margin-bottom:14px;color:#9bdfd0}
  table{width:100%;border-collapse:collapse;font-size:14px}
  th,td{padding:8px;text-align:left;border-bottom:1px solid rgba(255,255,255,.08)}
  th{color:#9bdfd0;text-transform:uppercase;font-size:11px;letter-spacing:.5px}
  .err{background:#c0392b;padding:10px;border-radius:6px;margin:10px 0}
  footer{padding:20px;text-align:center;opacity:.6;font-size:12px}
  .pill{padding:2px 8px;border-radius:10px;font-size:11px;font-weight:bold}
  .pill-stocked{background:#16a085}
  .pill-empty{background:#7f8c8d}
  .pill-prep{background:#f39c12}
</style>
</head><body>
<header>
  <div><h1>FishNet Aquaculture Cloud</h1></div>
  <div><span class="badge">LIVE</span> <span id="srv"></span></div>
</header>
<main>
  <div class="kpis" id="kpis">Loading...</div>
  <div class="grid">
    <div class="card"><h2>Farms</h2><div id="farms">Loading...</div></div>
    <div class="card"><h2>Ponds</h2><div id="ponds">Loading...</div></div>
  </div>
</main>
<footer>Powered by AWS EC2 + RDS MySQL · Last refresh: <span id="ts"></span></footer>
<script>
async function load(){
  document.getElementById('ts').textContent=new Date().toLocaleTimeString();
  try{
    const s = await fetch('/api/summary').then(r=>r.json());
    document.getElementById('srv').textContent='Server: '+s.host;
    document.getElementById('kpis').innerHTML = [
      ['Active Farms',s.farms],['Total Ponds',s.ponds],
      ['Stocked Ponds',s.stocked_ponds],['Regions',s.regions]
    ].map(([l,v])=>`<div class="kpi"><div class="lbl">${l}</div><div class="val">${v}</div></div>`).join('');
    const f = (await fetch('/api/farms').then(r=>r.json())).farms;
    document.getElementById('farms').innerHTML='<table><tr><th>Name</th><th>Region</th><th>Area (ha)</th><th>Ponds</th></tr>'+
      f.map(r=>`<tr><td>${r.name}</td><td>${r.region||'-'}</td><td>${r.area_hectare||'-'}</td><td>${r.ponds}</td></tr>`).join('')+'</table>';
    const p = (await fetch('/api/ponds').then(r=>r.json())).ponds;
    document.getElementById('ponds').innerHTML='<table><tr><th>Code</th><th>Farm</th><th>Species</th><th>Status</th></tr>'+
      p.map(r=>`<tr><td>${r.code}</td><td>${r.farm}</td><td>${r.species||'-'}</td><td><span class="pill pill-${r.status}">${r.status}</span></td></tr>`).join('')+'</table>';
  }catch(e){
    document.getElementById('kpis').innerHTML='<div class="err">API error: '+e.message+'</div>';
  }
}
load(); setInterval(load,15000);
</script>
</body></html>
HTML
sudo chown -R ec2-user:ec2-user /var/www/fishnet

# ---------- 3. nginx vhost (Guide §5.2 + §7.4) ----------
sudo rm -f /etc/nginx/conf.d/default.conf
sudo tee /etc/nginx/conf.d/fishnet.conf >/dev/null <<'NGX'
server {
    listen 80 default_server;
    server_name _;
    root /var/www/fishnet;
    index index.html;

    access_log /var/log/nginx/fishnet-access.log;
    error_log  /var/log/nginx/fishnet-error.log;

    location /healthz {
        access_log off;
        return 200 "OK\n";
        add_header Content-Type text/plain;
    }

    location /api/ {
        proxy_pass http://127.0.0.1:8000/api/;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
    }

    location / { try_files $uri $uri/ =404; }
}
NGX
sudo nginx -t
sudo systemctl reload nginx

# ---------- 4. seed RDS schema if empty ----------
SECRET=$(aws secretsmanager get-secret-value --secret-id "$SECRET_ID" --query SecretString --output text)
DBUSER=$(echo "$SECRET" | jq -r .username)
DBPASS=$(echo "$SECRET" | jq -r .password)
DBHOST=$(echo "$SECRET" | jq -r .host)

TABLE_COUNT=$(mysql -h "$DBHOST" -u "$DBUSER" -p"$DBPASS" -N -B -e \
  "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='fishnet'" 2>/dev/null || echo 0)

if [ "${TABLE_COUNT:-0}" -lt 3 ]; then
  echo "Loading schema + seed data into RDS..."
  mysql -h "$DBHOST" -u "$DBUSER" -p"$DBPASS" fishnet <<'SQL'
CREATE TABLE IF NOT EXISTS regions (
  region_id INT AUTO_INCREMENT PRIMARY KEY,
  name VARCHAR(100) NOT NULL
);
CREATE TABLE IF NOT EXISTS farms (
  farm_id INT AUTO_INCREMENT PRIMARY KEY,
  region_id INT,
  name VARCHAR(100) NOT NULL,
  latitude DECIMAL(10,6),
  longitude DECIMAL(10,6),
  area_hectare DECIMAL(8,2),
  status VARCHAR(20) DEFAULT 'active',
  FOREIGN KEY (region_id) REFERENCES regions(region_id)
);
CREATE TABLE IF NOT EXISTS ponds (
  pond_id INT AUTO_INCREMENT PRIMARY KEY,
  farm_id INT,
  code VARCHAR(50) NOT NULL,
  area_m2 DECIMAL(10,2),
  depth_m DECIMAL(5,2),
  species VARCHAR(50),
  status VARCHAR(20) DEFAULT 'stocked',
  FOREIGN KEY (farm_id) REFERENCES farms(farm_id)
);
INSERT INTO regions (region_id, name) VALUES
 (1, 'Maharashtra Coast'),
 (2, 'Andhra Pradesh Coast'),
 (3, 'Tamil Nadu Coast')
ON DUPLICATE KEY UPDATE name=VALUES(name);
INSERT INTO farms (region_id, name, latitude, longitude, area_hectare) VALUES
 (1, 'Alibaug Farm A', 18.6414, 72.8722, 5.5),
 (1, 'Alibaug Farm B', 18.6500, 72.8800, 4.2),
 (2, 'Kakinada East',  16.9891, 82.2475, 8.0);
INSERT INTO ponds (farm_id, code, area_m2, depth_m, species, status) VALUES
 (1, 'P-MUM-001', 1500.00, 1.8, 'Tilapia', 'stocked'),
 (1, 'P-MUM-002', 1500.00, 1.8, 'Rohu',    'stocked'),
 (2, 'P-MUM-003', 2000.00, 2.0, 'Shrimp',  'prep');
SQL
  echo "Schema + seed loaded."
else
  echo "RDS already has tables — skipping seed."
fi

# ---------- 5. build + run API container (Guide §12.1) ----------
WORK=/opt/fishnet/app
mkdir -p "$WORK" && cd "$WORK"

cat > app.py <<'PYEOF'
import json, os, socket, boto3, pymysql
from http.server import BaseHTTPRequestHandler, HTTPServer

SECRET_ID = os.environ.get("DB_SECRET", "fishnet/mysql/admin")
REGION    = os.environ.get("AWS_REGION", "ap-south-1")

def get_conn():
    sm = boto3.client("secretsmanager", region_name=REGION)
    s = json.loads(sm.get_secret_value(SecretId=SECRET_ID)["SecretString"])
    return pymysql.connect(host=s["host"], user=s["username"], password=s["password"],
                           database="fishnet", cursorclass=pymysql.cursors.DictCursor,
                           connect_timeout=5)

def fetch(sql):
    with get_conn() as c, c.cursor() as cur:
        cur.execute(sql); return cur.fetchall()

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def _send(self, code, body, ctype="application/json"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        self.wfile.write(body if isinstance(body, bytes) else json.dumps(body, default=str).encode())

    def do_GET(self):
        try:
            if self.path == "/healthz":
                return self._send(200, b"OK", "text/plain")
            if self.path == "/api/summary":
                return self._send(200, {
                    "farms": fetch("SELECT COUNT(*) c FROM farms WHERE status='active'")[0]["c"],
                    "ponds": fetch("SELECT COUNT(*) c FROM ponds")[0]["c"],
                    "stocked_ponds": fetch("SELECT COUNT(*) c FROM ponds WHERE status='stocked'")[0]["c"],
                    "regions": fetch("SELECT COUNT(*) c FROM regions")[0]["c"],
                    "host": socket.gethostname()
                })
            if self.path == "/api/farms":
                return self._send(200, {"farms": fetch("""
                    SELECT f.farm_id, f.name, r.name region, f.area_hectare,
                           COUNT(p.pond_id) ponds
                    FROM farms f
                    LEFT JOIN regions r ON f.region_id=r.region_id
                    LEFT JOIN ponds p ON f.farm_id=p.farm_id
                    GROUP BY f.farm_id, f.name, r.name, f.area_hectare
                """)})
            if self.path == "/api/ponds":
                return self._send(200, {"ponds": fetch("""
                    SELECT p.code, p.species, p.status, p.area_m2, f.name farm
                    FROM ponds p JOIN farms f ON p.farm_id=f.farm_id
                """)})
            return self._send(404, {"error":"not found"})
        except Exception as e:
            return self._send(500, {"error": str(e)})

HTTPServer(("0.0.0.0", 8000), H).serve_forever()
PYEOF

cat > requirements.txt <<'EOF'
boto3==1.34.0
pymysql==1.1.0
EOF

cat > Dockerfile <<'EOF'
FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py .
RUN useradd -m app && chown -R app /app
USER app
EXPOSE 8000
HEALTHCHECK --interval=30s --timeout=5s CMD python -c "import urllib.request;urllib.request.urlopen('http://localhost:8000/healthz')"
CMD ["python","-u","app.py"]
EOF

sudo docker build -t fishnet-api:v2 .
sudo docker rm -f fishnet-api 2>/dev/null || true
sudo docker run -d --name fishnet-api -p 8000:8000 --restart unless-stopped \
  -e AWS_REGION="$REGION" fishnet-api:v2

echo "Waiting for API container to become healthy..."
for i in $(seq 1 30); do
  if curl -sf http://localhost:8000/healthz >/dev/null 2>&1; then echo "  ready."; break; fi
  sleep 1
done

# ---------- 6. CloudWatch agent (Guide §10.2) ----------
if [ -d /opt/aws/amazon-cloudwatch-agent ]; then
  sudo tee /opt/aws/amazon-cloudwatch-agent/etc/config.json >/dev/null <<'CW'
{
  "agent": { "metrics_collection_interval": 60, "run_as_user": "root" },
  "metrics": {
    "namespace": "FishNet/EC2",
    "metrics_collected": {
      "mem":  { "measurement": ["mem_used_percent"] },
      "disk": { "measurement": ["used_percent"], "resources": ["*"],
                "ignore_file_system_types": ["sysfs","devtmpfs","tmpfs"] }
    },
    "append_dimensions": { "InstanceId": "${aws:InstanceId}" }
  },
  "logs": {
    "logs_collected": {
      "files": {
        "collect_list": [
          { "file_path": "/var/log/nginx/fishnet-access.log",
            "log_group_name": "fishnet/web/access", "log_stream_name": "{instance_id}" },
          { "file_path": "/var/log/nginx/fishnet-error.log",
            "log_group_name": "fishnet/web/error",  "log_stream_name": "{instance_id}" },
          { "file_path": "/opt/fishnet/logs/backup.log",
            "log_group_name": "fishnet/ops/backup", "log_stream_name": "{instance_id}" }
        ]
      }
    }
  }
}
CW
  sudo /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
    -a fetch-config -m ec2 -s -c file:/opt/aws/amazon-cloudwatch-agent/etc/config.json
else
  echo "CloudWatch agent not installed — skipping. Install with:"
  echo "  sudo dnf install -y amazon-cloudwatch-agent"
fi

# ---------- 7. backup script + cron (Guide §11) ----------
sudo tee /opt/fishnet/scripts/backup-mysql-to-s3.sh >/dev/null <<'BAK'
#!/bin/bash
set -euo pipefail
LOG=/opt/fishnet/logs/backup.log
mkdir -p /opt/fishnet/logs
exec >> "$LOG" 2>&1

DATE=$(date -u +"%Y%m%d_%H%M%S")
ACCT=$(aws sts get-caller-identity --query Account --output text)
BUCKET="fishnet-backups-${ACCT}"
KEY="mysql/${DATE}.sql.gz"

SECRET=$(aws secretsmanager get-secret-value --secret-id fishnet/mysql/admin --query SecretString --output text)
USER=$(echo "$SECRET" | jq -r .username)
PASS=$(echo "$SECRET" | jq -r .password)
HOST=$(echo "$SECRET" | jq -r .host)

echo "[$(date -Is)] starting backup -> s3://${BUCKET}/${KEY}"

mysqldump -h "$HOST" -u "$USER" -p"$PASS" \
  --single-transaction --routines --triggers --set-gtid-purged=OFF \
  fishnet | gzip -9 | aws s3 cp - "s3://${BUCKET}/${KEY}" --storage-class STANDARD_IA

if aws s3api head-object --bucket "$BUCKET" --key "$KEY" >/dev/null 2>&1; then
    SIZE=$(aws s3api head-object --bucket "$BUCKET" --key "$KEY" --query ContentLength --output text)
    echo "[OK] backup verified, size=$SIZE"
else
    echo "[FAIL] backup not found in S3"
    [ -n "${SNS_TOPIC:-}" ] && aws sns publish --topic-arn "$SNS_TOPIC" \
      --subject "FishNet backup FAILED" --message "$(hostname) at $(date -Is)" || true
    exit 1
fi
BAK
sudo chmod +x /opt/fishnet/scripts/backup-mysql-to-s3.sh

sudo tee /etc/cron.d/fishnet >/dev/null <<EOF
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
SNS_TOPIC=${SNS_TOPIC:-}

# Daily 02:00 IST -- MySQL backup
0 2 * * * root /opt/fishnet/scripts/backup-mysql-to-s3.sh

# Every 5 min -- heartbeat (proves cron is alive)
*/5 * * * * ec2-user date >> /opt/fishnet/logs/heartbeat.log
EOF

# Seed S3 with one backup right now so the demo has evidence
echo "Running one backup immediately to populate S3..."
sudo SNS_TOPIC="${SNS_TOPIC:-}" /opt/fishnet/scripts/backup-mysql-to-s3.sh

# ---------- 8. verify ----------
echo
echo "=============== VERIFICATION ==============="
echo -n "nginx /healthz   : "; curl -sf http://localhost/healthz && echo
echo -n "api   /healthz   : "; curl -sf http://localhost:8000/healthz && echo
echo "api /api/summary  :"
curl -sf http://localhost/api/summary | jq .
echo
echo "S3 backups (last 5):"
aws s3 ls "s3://${BUCKET}/mysql/" --recursive | tail -5
echo
echo "docker ps:"
sudo docker ps --format '{{.Names}}\t{{.Image}}\t{{.Status}}'
echo
echo "cron file:"
cat /etc/cron.d/fishnet
echo
TOKEN=$(curl -sX PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 60" 2>/dev/null || true)
PUB=$(curl -s -H "X-aws-ec2-metadata-token: ${TOKEN:-}" http://169.254.169.254/latest/meta-data/public-ipv4 2>/dev/null || echo "<lookup-failed>")
echo "============================================"
echo "Dashboard URL:   http://${PUB}/"
echo "API summary:     http://${PUB}/api/summary"
echo "Health check:    http://${PUB}/healthz"
echo "Deploy log:      /tmp/fishnet-deploy.log"
echo "============================================"
