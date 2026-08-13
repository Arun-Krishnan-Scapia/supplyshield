#!/usr/bin/env bash
set -euo pipefail

# Build and push all SupplyShield Docker images to ECR.
# Usage: ./push-images.sh <aws-account-id> <aws-region>
#
# Example:
#   ./push-images.sh 123456789012 ap-south-1

ACCOUNT_ID="${1:?Usage: $0 <aws-account-id> <aws-region> [project-name]}"
REGION="${2:-ap-south-1}"
PROJECT="${3:-supplyshield}"
REGISTRY="${ACCOUNT_ID}.dkr.ecr.${REGION}.amazonaws.com"
ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"

echo "==> Authenticating with ECR..."
aws ecr get-login-password --region "${REGION}" | \
  docker login --username AWS --password-stdin "${REGISTRY}"

echo "==> Building and pushing images..."

# Daemon
echo "--> daemon"
docker build --platform linux/amd64 \
  -t "${REGISTRY}/${PROJECT}/daemon:latest" \
  -f "${ROOT_DIR}/Dockerfile.daemon" \
  "${ROOT_DIR}"
docker push "${REGISTRY}/${PROJECT}/daemon:latest"

# Web
echo "--> web"
docker build --platform linux/amd64 \
  -t "${REGISTRY}/${PROJECT}/web:latest" \
  -f "${ROOT_DIR}/Dockerfile" \
  "${ROOT_DIR}"
docker push "${REGISTRY}/${PROJECT}/web:latest"

# Crons
echo "--> crons"
docker build --platform linux/amd64 \
  -t "${REGISTRY}/${PROJECT}/crons:latest" \
  -f "${ROOT_DIR}/Dockerfile.crons" \
  "${ROOT_DIR}"
docker push "${REGISTRY}/${PROJECT}/crons:latest"

# ScanCode.io
echo "--> scancodeio"
docker build --platform linux/amd64 \
  -t "${REGISTRY}/${PROJECT}/scancodeio:latest" \
  -f "${ROOT_DIR}/scancode.io/Dockerfile" \
  "${ROOT_DIR}/scancode.io"
docker push "${REGISTRY}/${PROJECT}/scancodeio:latest"

# PurlDB
echo "--> purldb"
docker build --platform linux/amd64 \
  -t "${REGISTRY}/${PROJECT}/purldb:latest" \
  "${ROOT_DIR}/purldb"
docker push "${REGISTRY}/${PROJECT}/purldb:latest"

echo ""
echo "==> All images pushed to ${REGISTRY}/${PROJECT}/"
