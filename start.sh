#!/bin/bash 

set -euo pipefail

# Load all environment variables from .env file (excluding passwords)
set -a
source .env
set +a

# Fetch the secret value from AWS Secrets Manager
SECRET_JSON=$(aws secretsmanager get-secret-value --secret-id "$SECRET_ARN" --query SecretString --output text) || { echo "ERROR: AWS Secrets Manager retrieval failed"; exit 1; }

# Extract both username and password from the JSON response using jq
# These will OVERRIDE any values in .env file
export DATABASE_USERNAME=$(echo "$SECRET_JSON" | jq -r '.username // empty') || { echo "ERROR: jq parsing failed for username"; exit 1; }
export DATABASE_PASSWORD=$(echo "$SECRET_JSON" | jq -r '.password // empty') || { echo "ERROR: jq parsing failed for password"; exit 1; }

# Validate that credentials were extracted
if [[ -z "$DATABASE_USERNAME" || -z "$DATABASE_PASSWORD" ]]; then
  echo "ERROR: Failed to extract credentials from AWS Secrets Manager"
  echo "Ensure your secret contains both 'username' and 'password' fields"
  exit 1
fi

echo "✓ Credentials fetched from AWS Secrets Manager"
echo "Starting container..."
docker compose down -v
docker compose up -d