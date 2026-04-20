# Dependency-Track Production Deployment

A production-ready Docker Compose setup for deploying Dependency-Track with PostgreSQL database and secure environment configuration.

## Overview

Dependency-Track is a supply chain component analysis platform that identifies and catalogs all components and their dependencies. This setup provides a complete, containerized production deployment with:

- **API Server**: REST API backend with PostgreSQL database support
- **Frontend**: Web UI for managing components and dependencies
- **Database**: PostgreSQL with HikariCP connection pooling
- **Security**: Environment-based configuration with AWS Secrets Manager integration

## Project Structure

```
dependency-track/
├── README.md                  # This file
├── GUIDE.md                   # Detailed implementation guide
├── docker-compose.yml         # Docker Compose configuration
├── start.sh                   # Startup script with AWS Secrets Manager integration
├── .env                       # Environment configuration (actual values)
└── .env.example               # Environment template for reference
```

## Quick Start

### Prerequisites
- Docker and Docker Compose installed
- AWS CLI configured (for production deployments using AWS Secrets Manager)
- 4GB+ available RAM for API server

### Setup Instructions

1. **Copy environment template**:
   ```bash
   cp .env.example .env
   ```

2. **Configure environment variables** in `.env`:
   - Update `POSTGRES_PASSWORD` with a strong password
   - Set `ALPINE_DATABASE_PASSWORD` to match
   - Configure `API_BASE_URL` for your deployment environment

3. **Start the services**:
   ```bash
   # Option 1: Using Docker Compose directly
   docker-compose up -d

   # Option 2: Using the startup script (with AWS Secrets Manager)
   chmod +x start.sh
   ./start.sh
   ```

4. **Access the application**:
   - Frontend: http://localhost:8080
   - API: http://localhost:8081
   - API Version: http://localhost:8081/api/version

## Service Architecture

### API Server (apiserver)
- **Image**: `dependencytrack/apiserver:latest`
- **Port**: 8081 (mapped to 8080 internally)
- **Database**: PostgreSQL with external connection
- **Memory**: 2-4GB allocated
- **Health Check**: API /version endpoint

### Frontend (frontend)
- **Image**: `dependencytrack/frontend:latest`
- **Port**: 8080 (mapped to 8080 internally)
- **Depends On**: API Server
- **Health Check**: HTTP GET to root endpoint

### Database (postgres)
- **Image**: `postgres:latest`
- **Database**: `dtrack`
- **Credentials**: Configured via environment
- **Storage**: Docker volume `dtrack-db-postgres` for persistence

## Configuration Details

### Environment Variables

#### Database Configuration
| Variable | Default | Purpose |
|----------|---------|---------|
| `POSTGRES_DB` | dtrack | PostgreSQL database name |
| `POSTGRES_USER` | dtrack | Database user |
| `POSTGRES_PASSWORD` | - | Database password (must change) |
| `ALPINE_DATABASE_MODE` | external | Use external PostgreSQL |
| `ALPINE_DATABASE_URL` | jdbc:postgresql://postgres:5432/dtrack | JDBC connection string |

#### Connection Pool Settings (HikariCP)
| Variable | Default | Recommendation |
|----------|---------|-----------------|
| `ALPINE_DATABASE_POOL_ENABLED` | true | Enable connection pooling |
| `ALPINE_DATABASE_POOL_MAX_SIZE` | 20 | <100 projects: 20, 100-1000: 50, >1000: 75+ |
| `ALPINE_DATABASE_POOL_MIN_IDLE` | 5 | 25-30% of max_size |
| `ALPINE_DATABASE_POOL_IDLE_TIMEOUT` | 300000 | Idle timeout (5 minutes) |
| `ALPINE_DATABASE_POOL_MAX_LIFETIME` | 600000 | Max lifetime (10 minutes) |

#### Frontend Configuration
| Variable | Default | Purpose |
|----------|---------|---------|
| `API_BASE_URL` | http://localhost:8081 | API endpoint for frontend clients |

### Cloud Database URLs

**AWS RDS PostgreSQL**:
```
jdbc:postgresql://mydb.xxxxx.us-east-1.rds.amazonaws.com:5432/dtrack?sslmode=require
```

**Azure Database for PostgreSQL**:
```
jdbc:postgresql://myserver.postgres.database.azure.com:5432/dtrack?sslmode=require&sslrootcert=/path/to/ca.pem
```

**GCP Cloud SQL PostgreSQL**:
```
jdbc:postgresql:///dtrack?cloudSqlInstance=PROJECT:REGION:INSTANCE&socketFactory=com.google.cloud.sql.postgres.SocketFactory
```

## File Descriptions

### docker-compose.yml
Production-grade Docker Compose configuration with:
- Service dependencies and health checks
- Resource limits (2-4GB memory, 1-2 CPU)
- Volume persistence
- Logging configuration (JSON driver with 10MB max file size)
- Restart policies with exponential backoff
- Network isolation

### start.sh
Startup wrapper script that:
1. Loads environment variables from `.env` file
2. Retrieves database credentials (username and password) from AWS Secrets Manager
3. Extracts both username and password from JSON response using `jq`
4. Exports credentials as environment variables
5. Cleans up previous containers
6. Starts fresh containers with fetched credentials

### .env
Production environment configuration file containing:
- Database credentials
- Connection pool settings
- API base URL
- AWS Secrets Manager ARN reference

### .env.example
Template file documenting all available configuration options with explanations and sizing recommendations.

## Deployment Scenarios

### Local Development
```env
POSTGRES_PASSWORD=dev_password
ALPINE_DATABASE_PASSWORD=dev_password
API_BASE_URL=http://localhost:8081
```

### Self-Hosted (On-Premises)
```env
ALPINE_DATABASE_URL=jdbc:postgresql://your-db-server:5432/dtrack
API_BASE_URL=https://dt-api.yourcompany.com
```

### AWS Deployment
```env
ALPINE_DATABASE_URL=jdbc:postgresql://your-rds-endpoint:5432/dtrack?sslmode=require
API_BASE_URL=https://api-dt.example.com
# Use start.sh with AWS Secrets Manager integration
```

## Logging and Monitoring

### View Logs
```bash
# API Server logs
docker-compose logs -f apiserver

# Frontend logs
docker-compose logs -f frontend

# Database logs
docker-compose logs -f postgres

# All services
docker-compose logs -f
```

### Health Status
```bash
# Check service health
docker-compose ps

# Test API endpoint
curl http://localhost:8081/api/version
```

## Troubleshooting

### Database Connection Issues
- Verify `ALPINE_DATABASE_URL` matches your database setup
- Check `ALPINE_DATABASE_USERNAME` and `ALPINE_DATABASE_PASSWORD`
- Ensure PostgreSQL is running and healthy

### API Server Fails to Start
- Check logs: `docker-compose logs apiserver`
- Verify health check interval (40s startup period)
- Ensure sufficient memory is available (2GB minimum)

### Frontend Cannot Reach API
- Verify `API_BASE_URL` is reachable from client browsers
- For cloud deployments, use full HTTPS URL with proper domain

### AWS Secrets Manager Issues
- Ensure AWS CLI is configured with proper credentials
- Verify `SECRET_ARN` points to correct secret
- Install `jq` if not already available: `apt-get install jq`
- Verify secret JSON contains both `username` and `password` fields
- Check IAM permissions for `secretsmanager:GetSecretValue` action

## Performance Tuning

### Connection Pool Sizing
**Small deployments (<100 projects)**:
```env
ALPINE_DATABASE_POOL_MAX_SIZE=20
ALPINE_DATABASE_POOL_MIN_IDLE=5
```

**Medium deployments (100-1000 projects)**:
```env
ALPINE_DATABASE_POOL_MAX_SIZE=50
ALPINE_DATABASE_POOL_MIN_IDLE=10
```

**Large deployments (>1000 projects)**:
```env
ALPINE_DATABASE_POOL_MAX_SIZE=75
ALPINE_DATABASE_POOL_MIN_IDLE=20
```

## Security Considerations

1. **Never commit `.env` to version control** - contains sensitive credentials
2. **Use AWS Secrets Manager** for production environments (start.sh integration)
3. **Enable HTTPS** by configuring reverse proxy (nginx, ALB)
4. **Restrict network access** using firewall rules and security groups
5. **Use strong database passwords** - avoid default credentials
6. **Keep images updated** - use specific version tags instead of `latest`

## Maintenance

### Backup Database
```bash
docker-compose exec postgres pg_dump -U dtrack dtrack > backup.sql
```

### Restore Database
```bash
docker-compose exec -T postgres psql -U dtrack dtrack < backup.sql
```

### Update Images
```bash
docker-compose pull
docker-compose up -d
```

## Documentation Links

- [Dependency-Track Official Docs](https://docs.dependencytrack.org/)
- [Configuration Guide](https://docs.dependencytrack.org/getting-started/configuration/)
- [Database Support](https://docs.dependencytrack.org/getting-started/database-support/)
- [HikariCP Wiki](https://github.com/brettwooldridge/HikariCP/wiki/About-Pool-Sizing)

## Support

For issues and questions, refer to:
- [Dependency-Track GitHub Issues](https://github.com/DependencyTrack/dependency-track/issues)
- [Dependency-Track Discussions](https://github.com/DependencyTrack/dependency-track/discussions)
