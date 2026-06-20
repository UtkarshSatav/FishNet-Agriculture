# Docker & Containerization — FishNet Platform

Containerized microservices powering the FishNet platform. Local development uses `docker-compose`; production runs on **AWS ECS Fargate**.

---

## 1. Why Containers Here

- Multiple services (`feed-mgmt`, `harvest-svc`, `compliance-svc`, `notification-svc`) ship independently.
- Reproducible local dev → identical staging → identical prod.
- Fargate eliminates EC2 node management; we pay only for running tasks.
- Aquaculture seasonality (harvest months) → bursty traffic → fast scale-out via Fargate desired-count.

---

## 2. Container Inventory

| Container | Image | Purpose |
|---|---|---|
| `fishnet-web` | Custom (Nginx + PHP-FPM) | Web tier serving the dashboard |
| `fishnet-api` | Custom (Node.js 20) | REST API for ops modules |
| `fishnet-feed-svc` | Custom (Python 3.12 FastAPI) | Feed management microservice |
| `fishnet-harvest-svc` | Custom (Python 3.12 FastAPI) | Harvest microservice |
| `fishnet-notification-svc` | Custom (Node.js) | Email/SMS dispatcher |
| `fishnet-cache` | `redis:7-alpine` | Local dev cache |
| `fishnet-db` | `mysql:8.0` | Local dev only — prod uses RDS |
| `fishnet-monitor` | `grafana/grafana:latest` | Local-only Grafana for dev |

---

## 3. Dockerfile — Web Tier

`docker/web/Dockerfile`:
```dockerfile
FROM nginx:1.25-alpine

# Copy custom nginx config
COPY docker/web/nginx.conf /etc/nginx/nginx.conf
COPY docker/web/default.conf /etc/nginx/conf.d/default.conf

# Copy built static assets
COPY web/dist/ /usr/share/nginx/html/

# Healthcheck endpoint
RUN echo "OK" > /usr/share/nginx/html/healthz

EXPOSE 80

HEALTHCHECK --interval=30s --timeout=3s --retries=3 \
    CMD wget -q -O- http://localhost/healthz || exit 1

CMD ["nginx", "-g", "daemon off;"]
```

## 4. Dockerfile — Node API (multi-stage)

`docker/api/Dockerfile`:
```dockerfile
# ---- Build stage ----
FROM node:20-alpine AS build
WORKDIR /app
COPY api/package*.json ./
RUN npm ci
COPY api/ .
RUN npm run build && npm prune --omit=dev

# ---- Runtime stage ----
FROM node:20-alpine
WORKDIR /app
RUN addgroup -S app && adduser -S app -G app
COPY --from=build --chown=app:app /app/node_modules ./node_modules
COPY --from=build --chown=app:app /app/dist ./dist
COPY --from=build --chown=app:app /app/package.json ./
USER app
ENV NODE_ENV=production
EXPOSE 3000
HEALTHCHECK --interval=30s CMD wget -q -O- http://localhost:3000/healthz || exit 1
CMD ["node", "dist/server.js"]
```

## 5. Dockerfile — Python FastAPI Service

`docker/feed-svc/Dockerfile`:
```dockerfile
FROM python:3.12-slim AS build
WORKDIR /app
COPY services/feed/requirements.txt .
RUN pip install --no-cache-dir --user -r requirements.txt

FROM python:3.12-slim
WORKDIR /app
RUN useradd -m app
COPY --from=build /root/.local /home/app/.local
COPY --chown=app:app services/feed/ .
USER app
ENV PATH=/home/app/.local/bin:$PATH
EXPOSE 8000
HEALTHCHECK --interval=30s CMD curl -fsS http://localhost:8000/healthz || exit 1
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
```

---

## 6. docker-compose for Local Dev

`docker-compose.yml`:
```yaml
version: "3.9"

services:
  web:
    build:
      context: .
      dockerfile: docker/web/Dockerfile
    ports: ["8080:80"]
    depends_on: [api]
    restart: unless-stopped

  api:
    build:
      context: .
      dockerfile: docker/api/Dockerfile
    environment:
      DB_HOST: db
      DB_USER: fishnet
      DB_PASS: fishnet_dev
      DB_NAME: fishnet
      REDIS_URL: redis://cache:6379
      AWS_REGION: ap-south-1
    ports: ["3000:3000"]
    depends_on:
      db: { condition: service_healthy }
      cache: { condition: service_started }
    restart: unless-stopped

  feed-svc:
    build:
      context: .
      dockerfile: docker/feed-svc/Dockerfile
    environment:
      DB_HOST: db
      DB_USER: fishnet
      DB_PASS: fishnet_dev
    ports: ["8001:8000"]
    depends_on:
      db: { condition: service_healthy }

  harvest-svc:
    build:
      context: .
      dockerfile: docker/harvest-svc/Dockerfile
    ports: ["8002:8000"]
    depends_on:
      db: { condition: service_healthy }

  notification-svc:
    build:
      context: .
      dockerfile: docker/notification-svc/Dockerfile
    environment:
      SMTP_HOST: smtp.dev.fishnet.cloud
    ports: ["8003:3000"]

  cache:
    image: redis:7-alpine
    ports: ["6379:6379"]
    volumes: [redis-data:/data]

  db:
    image: mysql:8.0
    environment:
      MYSQL_ROOT_PASSWORD: rootdev
      MYSQL_DATABASE: fishnet
      MYSQL_USER: fishnet
      MYSQL_PASSWORD: fishnet_dev
    volumes:
      - db-data:/var/lib/mysql
      - ./04-databases/schema.sql:/docker-entrypoint-initdb.d/01-schema.sql
    ports: ["3306:3306"]
    healthcheck:
      test: ["CMD", "mysqladmin", "ping", "-h", "localhost"]
      interval: 5s
      timeout: 3s
      retries: 10

  monitor:
    image: grafana/grafana:latest
    ports: ["3001:3000"]
    volumes: [grafana-data:/var/lib/grafana]

volumes:
  db-data:
  redis-data:
  grafana-data:
```

### Bring up
```bash
docker compose up -d --build
docker compose ps
docker compose logs -f api
```

---

## 7. Container Lifecycle Operations

```bash
# Pull from Docker Hub / ECR
docker pull mysql:8.0
docker pull public.ecr.aws/fishnet/api:v2.3.1

# Run ad-hoc
docker run -d --name dev-redis -p 6379:6379 redis:7-alpine

# Inspect
docker ps                                    # running
docker ps -a                                 # all
docker logs -f fishnet-api
docker exec -it fishnet-api sh               # shell into container
docker inspect fishnet-api                   # full JSON
docker stats                                 # live CPU/MEM per container

# Stop / start / remove
docker stop fishnet-api
docker start fishnet-api
docker restart fishnet-api
docker rm -f fishnet-api

# Images
docker images
docker rmi <image>
docker image prune -a                        # clean dangling
docker system prune -a --volumes             # full clean (careful!)

# Networks
docker network ls
docker network create fishnet-net
docker network inspect fishnet-net

# Volumes
docker volume ls
docker volume inspect db-data
docker volume rm db-data                     # ⚠ data loss

# Build with tag and push
docker build -t fishnet/api:v2.3.1 -f docker/api/Dockerfile .
docker tag fishnet/api:v2.3.1 public.ecr.aws/fishnet/api:v2.3.1
docker push public.ecr.aws/fishnet/api:v2.3.1
```

---

## 8. Pushing to AWS ECR

```bash
# Auth
aws ecr get-login-password --region ap-south-1 | \
  docker login --username AWS --password-stdin 123456789012.dkr.ecr.ap-south-1.amazonaws.com

# Create repo
aws ecr create-repository --repository-name fishnet/api --image-scanning-configuration scanOnPush=true

# Tag + push
docker tag fishnet/api:v2.3.1 \
  123456789012.dkr.ecr.ap-south-1.amazonaws.com/fishnet/api:v2.3.1

docker push \
  123456789012.dkr.ecr.ap-south-1.amazonaws.com/fishnet/api:v2.3.1
```

---

## 9. ECS Fargate Task Definition

`ecs/feed-svc-task.json`:
```json
{
  "family": "fishnet-feed-svc",
  "networkMode": "awsvpc",
  "requiresCompatibilities": ["FARGATE"],
  "cpu": "512",
  "memory": "1024",
  "executionRoleArn": "arn:aws:iam::123:role/ecsTaskExecutionRole",
  "taskRoleArn": "arn:aws:iam::123:role/fishnet-feed-svc-task",
  "containerDefinitions": [
    {
      "name": "feed-svc",
      "image": "123.dkr.ecr.ap-south-1.amazonaws.com/fishnet/feed-svc:v1.4.0",
      "portMappings": [{ "containerPort": 8000, "protocol": "tcp" }],
      "essential": true,
      "environment": [{ "name": "AWS_REGION", "value": "ap-south-1" }],
      "secrets": [
        { "name": "DB_PASSWORD", "valueFrom": "arn:aws:secretsmanager:ap-south-1:123:secret:fishnet/feed-svc/db-xxxxxx" }
      ],
      "logConfiguration": {
        "logDriver": "awslogs",
        "options": {
          "awslogs-group": "/ecs/fishnet-feed-svc",
          "awslogs-region": "ap-south-1",
          "awslogs-stream-prefix": "feed"
        }
      },
      "healthCheck": {
        "command": ["CMD-SHELL", "curl -fsS http://localhost:8000/healthz || exit 1"],
        "interval": 30, "timeout": 5, "retries": 3, "startPeriod": 30
      }
    }
  ]
}
```

```bash
aws ecs register-task-definition --cli-input-json file://ecs/feed-svc-task.json

aws ecs create-service \
  --cluster fishnet-cluster \
  --service-name fishnet-feed-svc \
  --task-definition fishnet-feed-svc \
  --desired-count 3 \
  --launch-type FARGATE \
  --network-configuration "awsvpcConfiguration={subnets=[subnet-aaa,subnet-bbb,subnet-ccc],securityGroups=[sg-xxx],assignPublicIp=DISABLED}" \
  --load-balancers "targetGroupArn=arn:aws:elasticloadbalancing:...,containerName=feed-svc,containerPort=8000"
```

### Auto-scaling
```bash
aws application-autoscaling register-scalable-target \
  --service-namespace ecs \
  --resource-id service/fishnet-cluster/fishnet-feed-svc \
  --scalable-dimension ecs:service:DesiredCount \
  --min-capacity 2 --max-capacity 20

aws application-autoscaling put-scaling-policy \
  --policy-name cpu-tracking \
  --service-namespace ecs \
  --resource-id service/fishnet-cluster/fishnet-feed-svc \
  --scalable-dimension ecs:service:DesiredCount \
  --policy-type TargetTrackingScaling \
  --target-tracking-scaling-policy-configuration '{"TargetValue":60.0,"PredefinedMetricSpecification":{"PredefinedMetricType":"ECSServiceAverageCPUUtilization"}}'
```

---

## 10. Image Hardening Checklist

- [ ] Use official slim/alpine base images
- [ ] Multi-stage builds → no build tools in final image
- [ ] Run as non-root user
- [ ] No secrets in `ENV` (use Secrets Manager / SSM Parameter Store)
- [ ] Pin versions (`node:20.11.0-alpine`, not `node:latest`)
- [ ] `HEALTHCHECK` instruction in every Dockerfile
- [ ] Scan with `docker scout` or ECR scan-on-push before deploy
- [ ] Sign images with Notary v2 (optional, for higher security tiers)
