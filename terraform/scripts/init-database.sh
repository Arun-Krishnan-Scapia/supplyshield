#!/usr/bin/env bash
set -euo pipefail

# Initialize the SupplyShield database schema on RDS.
# Run this ONCE after terraform apply, before starting ECS services.
#
# Usage: ./init-database.sh <rds-endpoint> <db-username> <db-password>
#
# Example:
#   ./init-database.sh supplyshield-prod-postgres.xxx.ap-south-1.rds.amazonaws.com scancodeio mypassword
#
# Prerequisites:
#   - psql client installed
#   - Network access to RDS (run from a bastion host or VPN-connected machine)

RDS_ENDPOINT="${1:?Usage: $0 <rds-endpoint> <db-username> <db-password>}"
DB_USERNAME="${2:?Usage: $0 <rds-endpoint> <db-username> <db-password>}"
DB_PASSWORD="${3:?Usage: $0 <rds-endpoint> <db-username> <db-password>}"
INIT_SQL="$(cd "$(dirname "$0")/../.." && pwd)/etc/initdb/init.sql"

export PGPASSWORD="${DB_PASSWORD}"

echo "==> Creating packagedb database..."
psql -h "${RDS_ENDPOINT}" -U "${DB_USERNAME}" -d scancodeio -c \
  "SELECT 'CREATE DATABASE packagedb' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'packagedb')" \
  | grep -q "CREATE DATABASE" && \
  psql -h "${RDS_ENDPOINT}" -U "${DB_USERNAME}" -d postgres -c "CREATE DATABASE packagedb;" || \
  echo "    packagedb already exists"

echo "==> Applying libinv schema (init.sql)..."
# Strip the \restrict / \unrestrict lines which are pgdump-specific
grep -v '\\restrict\|\\unrestrict' "${INIT_SQL}" | \
  psql -h "${RDS_ENDPOINT}" -U "${DB_USERNAME}" -d scancodeio

echo ""
echo "==> Database initialized. Now run ScanCode.io migrations:"
echo ""
echo "    aws ecs run-task \\"
echo "      --cluster supplyshield-prod-cluster \\"
echo "      --task-definition supplyshield-prod-scancode-migrate \\"
echo "      --launch-type FARGATE \\"
echo "      --network-configuration '{\"awsvpcConfiguration\": {\"subnets\": [\"<private-subnet-id>\"], \"securityGroups\": [\"<ecs-sg-id>\"]}}'"
