# SupplyShield — Terraform Infrastructure

Infrastructure as Code for deploying SupplyShield on AWS using ECS Fargate.

## What gets created

| Resource | Service | Purpose |
|----------|---------|---------|
| VPC + Subnets | networking | Isolated network with public/private subnets, NAT gateway |
| RDS PostgreSQL 15 | database | Shared database for SupplyShield, ScanCode.io, and PurlDB |
| S3 Bucket | storage | SBOM file storage with lifecycle policies |
| SQS Queue + DLQ | queue | CI/CD build message queue with dead letter queue |
| ECR Repositories | container registry | Docker image storage for all 5 services |
| ECS Fargate Cluster | compute | Runs daemon, web, scancodeio, purldb, crons |
| ALB | networking | Public access to web (80), scancodeio (8002), purldb (8003) |
| Secrets Manager | secrets | DB password, GitHub App key, Django secret key |
| CloudWatch Logs | monitoring | Centralized logging for all services |
| IAM Roles | security | Least-privilege roles for ECS tasks |

## Prerequisites

- Terraform >= 1.5
- AWS CLI configured with appropriate credentials
- Docker (for building images)
- GitHub App created and installed on your org

## Deployment

### 1. Configure variables

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars with your values
```

### 2. Provision infrastructure

```bash
terraform init
terraform plan
terraform apply
```

### 3. Build and push Docker images

```bash
./scripts/push-images.sh <aws-account-id> <aws-region>
```

### 4. Initialize the database

Run from a machine with network access to the RDS instance (bastion host or VPN):

```bash
./scripts/init-database.sh <rds-endpoint> <db-username> <db-password>
```

The RDS endpoint and password are available in Terraform outputs:

```bash
terraform output rds_endpoint
terraform output -raw db_password_secret_arn
# Retrieve password: aws secretsmanager get-secret-value --secret-id <arn> --query SecretString --output text
```

### 5. Run ScanCode.io migrations

```bash
aws ecs run-task \
  --cluster $(terraform output -raw ecs_cluster_name) \
  --task-definition $(terraform output -raw migrate_task_definition) \
  --launch-type FARGATE \
  --network-configuration "$(terraform output -json | jq -r '{awsvpcConfiguration: {subnets: [.vpc_id.value], securityGroups: []}}')"
```

### 6. Verify

```bash
terraform output alb_url
# Open in browser — you should see the SupplyShield dashboard
```

## CI/CD Integration

Send build messages to the SQS queue:

```bash
# Get the queue URL
terraform output sqs_queue_url

# Send a test message
aws sqs send-message \
  --queue-url $(terraform output -raw sqs_queue_url) \
  --message-body '{
    "repository": {
      "url": "https://github.com/org/repo.git",
      "commit": "abc123...",
      "tag": "abc123"
    },
    "job_url": "https://jenkins/job/X/",
    "aws_environment": "prod",
    "type": "Bridge",
    "timestamp": "2025-01-01-00:00:00"
  }'
```

## Resource Sizing

Default allocations (adjustable via variables):

| Service | CPU | Memory | Notes |
|---------|-----|--------|-------|
| daemon | 2 vCPU | 8 GB | Heavy — clones repos, runs cdxgen/semgrep, 50GB ephemeral disk |
| scancodeio | 2 vCPU | 4 GB | 8 gunicorn workers |
| web | 0.5 vCPU | 1 GB | 4 gunicorn workers |
| crons | 1 vCPU | 2 GB | Scheduled jobs |
| purldb | 1 vCPU | 2 GB | 8 gunicorn workers |
| RDS | db.t3.medium | — | 50 GB gp3, autoscales to 200 GB |

## Tags

All resources are tagged with:

```hcl
CostCenter  = "security"
Group       = "security"
Pod         = "security"
Environment = "prod"
ServiceName = "supplyshield-<service>"
```

## Estimated Cost

Rough monthly estimate (ap-south-1, on-demand):

| Component | ~Monthly Cost |
|-----------|--------------|
| ECS Fargate (all tasks) | $150–250 |
| RDS db.t3.medium | $50–70 |
| NAT Gateway | $35–50 |
| ALB | $20–30 |
| S3 + SQS | < $5 |
| Secrets Manager | < $5 |
| **Total** | **$260–410** |
