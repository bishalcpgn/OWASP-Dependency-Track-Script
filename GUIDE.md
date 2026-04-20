# Dependency-Track Implementation Guide

A comprehensive guide for understanding the architecture, configuration, and implementation of the Dependency-Track production deployment system.

## Table of Contents
1. [Architecture Overview](#architecture-overview)
2. [Component Breakdown](#component-breakdown)
3. [Implementation Details](#implementation-details)
4. [Configuration System](#configuration-system)
5. [Startup Process](#startup-process)
6. [Deployment Patterns](#deployment-patterns)
7. [Advanced Configuration](#advanced-configuration)

---

## Architecture Overview

### System Design

The Dependency-Track deployment follows a three-tier architecture pattern:

```
┌─────────────────────────────────────────────────────────────┐
│                    Docker Network (dtrack-network)           │
├─────────────────────────────────────────────────────────────┤
│                                                               │
│  ┌──────────────────┐  ┌──────────────────┐                │
│  │    Frontend      │  │   API Server     │                │
│  │  (Port 8080)     │◄─┤  (Port 8081)     │                │
│  │                  │  │                  │                │
│  │  nginx/nginx-    │  │  Java/Spring     │                │
│  │  alpine          │  │  Boot            │                │
│  └──────────────────┘  └────────┬─────────┘                │
│                                 │                           │
│                        ┌────────▼─────────┐                │
│                        │  PostgreSQL DB   │                │
│                        │ (Port 5432)      │                │
│                        │                  │                │
│                        │ Volume: dtrack-* │                │
│                        └──────────────────┘                │
│                                                               │
└─────────────────────────────────────────────────────────────┘
```

### Key Principles

1. **Service Isolation**: Each component runs in its own container
2. **Health Management**: Automated health checks ensure service reliability
3. **Dependency Management**: Services start in dependency order
4. **Data Persistence**: Docker volumes preserve data across restarts
5. **Secure Configuration**: Externalized secrets management via environment variables
6. **Scalability**: Connection pooling and resource limits for production loads

---

## Component Breakdown

### 1. API Server (apiserver)

**Purpose**: RESTful API backend for Dependency-Track

**Container Image**: `dependencytrack/apiserver:latest`

**Key Features**:
- Java/Spring Boot application
- PostgreSQL database connectivity
- HikariCP connection pooling
- RESTful API endpoints
- Health check endpoint: `/api/version`

**Port Mapping**:
- External: 8081
- Internal: 8080
- Exposed as: `http://localhost:8081` or `http://apiserver:8080` within network

**Environment Variables**:
```yaml
ALPINE_DATABASE_MODE: external        # Use external DB, not embedded H2
ALPINE_DATABASE_URL: jdbc:postgresql://postgres:5432/dtrack
ALPINE_DATABASE_DRIVER: org.postgresql.Driver
ALPINE_DATABASE_USERNAME: dtrack
ALPINE_DATABASE_PASSWORD: ${DATABASE_PASSWORD}

# Connection Pool Settings
ALPINE_DATABASE_POOL_ENABLED: true
ALPINE_DATABASE_POOL_MAX_SIZE: 20
ALPINE_DATABASE_POOL_MIN_IDLE: 5
ALPINE_DATABASE_POOL_IDLE_TIMEOUT: 300000
ALPINE_DATABASE_POOL_MAX_LIFETIME: 600000
```

**Health Check**:
```yaml
test: ["CMD", "curl", "-f", "http://localhost:8080/api/version"]
interval: 30s           # Check every 30 seconds
timeout: 10s            # Wait 10 seconds for response
retries: 3              # Mark unhealthy after 3 failures
start_period: 40s       # Give 40 seconds to startup
```

**Resource Allocation**:
- Soft Limit: 2GB memory, 1 CPU core
- Hard Limit: 4GB memory, 2 CPU cores
- Purpose: Prevent container from consuming all system resources

**Restart Policy**:
- Strategy: `unless-stopped`
- On-failure with exponential backoff:
  - Initial delay: 5 seconds
  - Max attempts: 5
  - Window: 120 seconds

**Data Persistence**:
- Volume: `dtrack-data:/data`
- Used for caching and runtime data
- Not primary data store (that's PostgreSQL)

**Logging**:
- Driver: JSON file (JSON-formatted logs)
- Max file size: 10MB
- Max files: 3 rotations
- Allows parsed log aggregation

---

### 2. Frontend (frontend)

**Purpose**: Web UI for Dependency-Track

**Container Image**: `dependencytrack/frontend:latest`

**Key Features**:
- Nginx-based static content server
- Single-page application (SPA)
- Browser-based API client
- Responsive UI design

**Port Mapping**:
- External: 8080
- Internal: 8080
- Exposed as: `http://localhost:8080`

**Environment Variables**:
```yaml
API_BASE_URL: http://localhost:8081
# Must be reachable from user browsers
# Examples:
# - Local: http://localhost:8081
# - Self-hosted: https://api-dt.company.com
# - AWS ALB: https://api-dt.example.com
```

**Health Check**:
```yaml
test: ["CMD", "wget", "--quiet", "--tries=1", "--spider", "http://localhost:8080/"]
interval: 30s
timeout: 10s
retries: 3
start_period: 20s
```

**Dependency Management**:
- Depends on: API Server (service_healthy condition)
- Waits for API to be healthy before starting
- Ensures API is ready before serving UI

**Resource Allocation**:
- Soft Limit: 256MB memory
- Hard Limit: 512MB memory
- CPU: Minimal allocation
- Purpose: Lightweight static server

**Restart Policy**:
- Same as API server: `unless-stopped`

---

### 3. PostgreSQL Database

**Purpose**: Primary data store for all Dependency-Track information

**Container Image**: `postgres:latest`

**Configuration**:
```yaml
POSTGRES_DB: dtrack              # Database name
POSTGRES_USER: dtrack            # Superuser for this DB
POSTGRES_PASSWORD: ${env var}    # Must be strong
```

**Port Mapping**:
- Internal: 5432
- Not exposed externally by default (internal network only)

**Data Persistence**:
- Volume: `dtrack-db-postgres:/var/lib/postgresql/data`
- Survives container restarts
- Location: Docker volume storage directory

**Network**:
- Runs on `dtrack-network`
- Not accessible from host machine (unless explicitly exposed)
- Accessible by hostname: `postgres` (service name resolution)

**Initialization**:
- On first run: Creates `dtrack` database
- Creates user with specified password
- Grants all privileges to user on database

---

## Implementation Details

### Docker Compose File Structure

#### Service Definition Pattern
```yaml
service_name:
    image: image:tag                    # Container image
    container_name: descriptive-name    # Human-readable name
    depends_on:                         # Service dependencies
      other_service:
        condition: service_healthy      # Wait for health check
    environment:                        # Environment variables
      VAR_NAME: ${PLACEHOLDER}         # Variable substitution
    ports:                              # Port mapping
      - "external:internal"
    volumes:                            # Storage persistence
      - named-volume:/path/in/container
    networks:                           # Network connectivity
      - network-name
    restart: unless-stopped             # Restart policy
    deploy:                             # Resource limits
      resources:
        limits/reservations:            # Memory & CPU
    logging:                            # Log configuration
```

### Health Check Implementation

**Purpose**: Ensure service readiness before dependent services start

**Types Used**:
1. **curl-based** (API Server):
   - Makes HTTP request to health endpoint
   - Requires `curl` in container
   - Suitable for REST APIs

2. **wget-based** (Frontend):
   - Lightweight alternative to curl
   - Suitable for basic HTTP services
   - Lower resource overhead

**Typical Sequence**:
```
Start Container → Wait (start_period) → Execute Health Check
     │
     ├─ Check Passes → Mark healthy → Dependent services start
     │
     └─ Check Fails → Retry (up to retries) → If all fail, mark unhealthy
```

### Volume Management

**Named Volumes**:
```yaml
volumes:
  dtrack-data:           # API server runtime data
  dtrack-db-postgres:    # PostgreSQL data files
```

**Benefits**:
- Docker manages storage location
- Persists beyond container lifecycle
- Easier to backup and restore
- Better performance than bind mounts

**Cleanup**:
```bash
docker-compose down -v  # Remove volumes with containers
```

---

## Configuration System

### Environment Variable Hierarchy

The configuration system uses layered variable resolution:

```
1. System Environment Variables
           ↓
2. .env file (docker-compose up)
           ↓
3. Environment section in compose file
           ↓
4. Hardcoded values (fallback)
```

### Variable Substitution in Docker Compose

**Syntax**: `${VARIABLE_NAME}`

**Example**:
```yaml
ALPINE_DATABASE_PASSWORD: ${DATABASE_PASSWORD}
```

**Resolution Process**:
1. Docker Compose reads `.env` file
2. Looks up `DATABASE_PASSWORD` key
3. Substitutes the value
4. Passes to container at startup

### .env File Format

**Standard Format**:
```
KEY=value
ANOTHER_KEY=another_value
QUOTED_KEY="quoted value with spaces"
```

**Important Notes**:
- No spaces around `=` character
- Values don't need quotes unless they contain special chars
- Lines starting with `#` are comments
- Empty lines are ignored

### Production Configuration

**Recommended .env Structure**:
```
# Database
POSTGRES_DB=dtrack
DATABASE_USER=dtrack
DATABASE_PASSWORD=[STRONG_PASSWORD]

# API Server
ALPINE_DATABASE_MODE=external
ALPINE_DATABASE_URL=[YOUR_DB_URL]
ALPINE_DATABASE_DRIVER=org.postgresql.Driver
ALPINE_DATABASE_USERNAME=dtrack
ALPINE_DATABASE_PASSWORD=[SAME_AS_ABOVE]

# Connection Pool
ALPINE_DATABASE_POOL_ENABLED=true
ALPINE_DATABASE_POOL_MAX_SIZE=[SIZE_FOR_YOUR_SCALE]
ALPINE_DATABASE_POOL_MIN_IDLE=[MIN_CONNECTIONS]

# Frontend
API_BASE_URL=[YOUR_API_ENDPOINT]

# AWS Secrets Manager (optional)
SECRET_ARN=[YOUR_SECRET_ARN]
```

---

## Startup Process

### Step-by-Step Execution Flow

#### 1. Direct Docker Compose Startup
```bash
docker-compose up -d
```

**Process**:
1. Read `docker-compose.yml` and `.env` files
2. Create network `dtrack-network`
3. Create named volumes (if not exist)
4. Start PostgreSQL container
   - Initialize database on first run
   - Wait for database to be ready
5. Start API Server container
   - Load environment variables
   - Connect to PostgreSQL
   - Initialize database schema
   - Start API server on port 8080
   - Run health checks
6. Start Frontend container
   - Wait for API Server to be healthy
   - Load API_BASE_URL configuration
   - Start Nginx server
   - Run health checks
7. Return control (containers run in background)

#### 2. AWS Secrets Manager Startup (start.sh)
```bash
./start.sh
```

**Process**:
1. Load `.env` file:
   ```bash
   set -a           # Export all variables
   source .env      # Load from file
   set +a           # Stop exporting
   ```

2. Retrieve secret from AWS Secrets Manager:
   ```bash
   aws secretsmanager get-secret-value \
     --secret-id "$SECRET_ARN" \
     --query SecretString \
     --output text
   ```
   - Fetches complete secret JSON from AWS
   - Example secret format:
   ```json
   {
     "username": "dtrack",
     "password": "your-secure-password"
   }
   ```

3. Parse JSON response and extract credentials:
   ```bash
   # Extract username
   export DATABASE_USERNAME=$(echo "$SECRET_JSON" | jq -r '.username // empty')
   
   # Extract password
   export DATABASE_PASSWORD=$(echo "$SECRET_JSON" | jq -r '.password // empty')
   ```
   - Extracts both `username` and `password` fields
   - `// empty` provides fallback if field missing
   - Exports as environment variables for Docker Compose

4. Clean and start:
   ```bash
   docker compose down -v   # Remove old containers & volumes
   docker compose up -d     # Start fresh with fetched credentials
   ```

**Benefits**:
- Credentials never stored in plain text files
- Single source of truth in AWS Secrets Manager
- Automatic rotation support
- Audit trail in CloudTrail

### Service Startup Dependencies

```
PostgreSQL Container starts
    │
    ├─ Initialize database
    ├─ Wait for port 5432
    └─ Health check: Connection successful
         │
         └─ API Server Container starts
            ├─ Connect to PostgreSQL
            ├─ Run migrations (schema setup)
            ├─ Health check: /api/version returns 200
            └─ Mark as healthy
                 │
                 └─ Frontend Container starts
                    ├─ Receive API_BASE_URL
                    ├─ Serve static files
                    └─ Health check: Root path returns 200
```

---

## Deployment Patterns

### Pattern 1: Local Development

**Configuration** (.env):
```env
POSTGRES_PASSWORD=dev123
DATABASE_PASSWORD=dev123
API_BASE_URL=http://localhost:8081
```

**Startup**:
```bash
docker-compose up
```

**Access**:
- UI: http://localhost:8080
- API: http://localhost:8081
- Database: localhost:5432 (via docker-compose exec)

**Best For**:
- Development and testing
- Running on developer machines
- Quick iteration

---

### Pattern 2: Self-Hosted (On-Premises)

**Architecture**:
```
External Users
    │
    ├─ https://dtrack.company.internal
    │
    └─ Reverse Proxy (nginx/Apache)
         │
         ├─ http://api-server:8081 (Frontend proxy)
         └─ http://api-server:8081 (API proxy)
```

**Configuration** (.env):
```env
POSTGRES_PASSWORD=[STRONG_PASSWORD]
DATABASE_PASSWORD=[SAME]
API_BASE_URL=https://dtrack-api.company.internal
ALPINE_DATABASE_URL=jdbc:postgresql://postgres:5432/dtrack
```

**Network Setup**:
- Place on internal network only
- Use reverse proxy (nginx/HAProxy) for external access
- Enable SSL/TLS at proxy layer

**Startup**:
```bash
docker-compose -f docker-compose.yml up -d
```

---

### Pattern 3: AWS Deployment (RDS + ECS/EC2)

**Architecture**:
```
Internet
    │
    └─ ALB (Application Load Balancer)
         │
         ├─ ECS Task / EC2 Instance
         │   ├─ API Server Container
         │   └─ Frontend Container
         │
         └─ AWS RDS PostgreSQL
```

**Configuration** (.env):
```env
POSTGRES_PASSWORD=[RDS_PASSWORD]         # For local testing only
DATABASE_PASSWORD=[RDS_PASSWORD]
ALPINE_DATABASE_URL=jdbc:postgresql://\
  mydb.xxxxx.us-east-1.rds.amazonaws.com:5432/dtrack?sslmode=require
ALPINE_DATABASE_DRIVER=org.postgresql.Driver
ALPINE_DATABASE_USERNAME=dtrack
API_BASE_URL=https://api-dtrack.example.com
SECRET_ARN=arn:aws:secretsmanager:us-east-1:123456789012:secret:dtrack/db-password
```

**Connection Pool Adjustment**:
```env
ALPINE_DATABASE_POOL_MAX_SIZE=50     # For medium scale
ALPINE_DATABASE_POOL_MIN_IDLE=10
```

**Startup**:
```bash
./start.sh  # Uses AWS Secrets Manager
```

**Security**:
- RDS endpoint uses SSL (sslmode=require)
- Database password in AWS Secrets Manager
- ALB provides public HTTPS endpoint
- EC2/ECS tasks in private subnet

---

### Pattern 4: Cloud-Native (Kubernetes)

**Considerations**:
- Use ConfigMaps for non-sensitive config
- Use Secrets for passwords
- Persistent Volumes for database
- Service mesh for networking
- Separate database (managed service)

**Conversion Steps**:
1. Create Docker images or use pre-built
2. Write Kubernetes manifests
3. Use Helm charts for templating
4. ConfigMaps: Non-secret environment variables
5. Secrets: Database passwords, API keys
6. StatefulSets: For databases
7. Deployments: For stateless services

---

## Advanced Configuration

### Connection Pool Tuning

**Purpose**: Optimize database performance for your workload

**HikariCP Parameters**:
- **max_size**: Maximum connections allowed
- **min_idle**: Minimum idle connections to keep
- **idle_timeout**: Time before closing idle connection
- **max_lifetime**: Maximum time connection exists

**Sizing Formula**:
```
pool_size = ((core_count * 2) + effective_spindle_count)
min_idle = pool_size * 0.3
```

**Examples**:

Small (< 100 projects):
```env
ALPINE_DATABASE_POOL_MAX_SIZE=20
ALPINE_DATABASE_POOL_MIN_IDLE=5
```

Medium (100-1000 projects):
```env
ALPINE_DATABASE_POOL_MAX_SIZE=50
ALPINE_DATABASE_POOL_MIN_IDLE=10
```

Large (> 1000 projects):
```env
ALPINE_DATABASE_POOL_MAX_SIZE=75
ALPINE_DATABASE_POOL_MIN_IDLE=20
```

### Resource Limits

**API Server Resource Allocation**:
```yaml
deploy:
  resources:
    limits:
      memory: 4g          # Hard limit
      cpus: "2"
    reservations:
      memory: 2g          # Guaranteed
      cpus: "1"
```

**Adjustment Guidance**:

For **high-frequency component scanning**:
- Memory: 4-6 GB
- CPU: 2-4 cores

For **large project catalogs (>1000 projects)**:
- Memory: 6-8 GB
- CPU: 4+ cores

For **real-time reporting**:
- Memory: 8+ GB
- CPU: 4+ cores, enable CPU reservations

### Custom Database Logging

**Enable SQL Query Logging** (add to environment):
```env
ALPINE_LOG_LEVEL=DEBUG
ALPINE_DATABASE_LOG_SQL=true
```

**Monitor Performance**:
```bash
docker-compose logs -f apiserver | grep "SELECT\|INSERT\|UPDATE"
```

### Metrics and Monitoring

**Enable Prometheus Metrics** (add to environment):
```env
ALPINE_METRICS_ENABLED=true
```

**Access Metrics**:
```
http://localhost:8081/actuator/prometheus
```

**Metrics Available**:
- HTTP request metrics
- Database connection pool metrics
- JVM memory and GC metrics
- Application-specific metrics

### Reverse Proxy Configuration

**Nginx Example**:
```nginx
upstream api_backend {
    server apiserver:8080;
}

upstream frontend_backend {
    server frontend:8080;
}

server {
    listen 80;
    server_name dtrack.example.com;
    
    # Redirect API requests
    location /api/ {
        proxy_pass http://api_backend;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
    }
    
    # Serve frontend
    location / {
        proxy_pass http://frontend_backend;
        proxy_set_header Host $host;
    }
}
```

---

## Troubleshooting Guide

### API Server Won't Start

**Symptom**: `docker-compose logs apiserver` shows connection errors

**Causes & Solutions**:

1. **PostgreSQL not healthy**:
   ```bash
   docker-compose logs postgres
   # Check if database initialized successfully
   ```

2. **Wrong database credentials**:
   ```bash
   # Verify in .env file
   grep DATABASE_PASSWORD .env
   grep ALPINE_DATABASE_PASSWORD .env
   # Must match POSTGRES_PASSWORD
   ```

3. **Database URL format error**:
   ```bash
   # Check ALPINE_DATABASE_URL format
   # Must be valid JDBC URL for your database
   grep ALPINE_DATABASE_URL .env
   ```

### Frontend Shows "Cannot Connect to API"

**Symptom**: Frontend loads but shows API error

**Causes & Solutions**:

1. **API_BASE_URL unreachable**:
   ```bash
   # From browser console, verify URL
   # http://localhost:8081/api/version should respond
   curl http://localhost:8081/api/version
   ```

2. **CORS issues**:
   - If using custom domain, ensure API_BASE_URL is accessible
   - No CORS issues in this setup (same-origin)

3. **API not healthy**:
   ```bash
   docker-compose exec apiserver curl http://localhost:8080/api/version
   # Should return version JSON
   ```

### Database Grows Too Large

**Symptom**: Disk space warnings

**Solutions**:
1. Clean old SBOM records (Dependency-Track UI)
2. Archive inactive projects
3. Backup and export data

```bash
# Backup before cleanup
docker-compose exec postgres pg_dump -U dtrack dtrack > backup.sql

# Connect and run maintenance
docker-compose exec postgres psql -U dtrack dtrack
# Run VACUUM command
```

---

## Summary

This deployment system provides:

✅ **Production-Ready**: Health checks, restart policies, resource limits
✅ **Scalable**: Connection pooling and configuration for growth
✅ **Secure**: Environment-based secrets, AWS Secrets Manager integration
✅ **Maintainable**: Clear structure, comprehensive logging
✅ **Flexible**: Support for local, self-hosted, and cloud deployments
✅ **Observable**: Health checks and metrics available

For more information, consult the [README.md](README.md) or official [Dependency-Track documentation](https://docs.dependencytrack.org/).
