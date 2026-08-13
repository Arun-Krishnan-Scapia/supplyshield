#!/bin/bash
set -e

echo ""
echo "  ╔═══════════════════════════════════════╗"
echo "  ║      SupplyShield Teardown             ║"
echo "  ║   Remove all AWS resources             ║"
echo "  ╚═══════════════════════════════════════╝"
echo ""

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

KEEP_DB=false
KEEP_IMAGES=false
for arg in "$@"; do
    case $arg in
        --keep-db) KEEP_DB=true ;;
        --keep-images) KEEP_IMAGES=true ;;
    esac
done

confirm() {
    read -rp "$(echo -e "${RED}$1${NC} [y/N]: ")" yn
    case $yn in
        [Yy]*) return 0 ;;
        *) return 1 ;;
    esac
}

if [ ! -f terraform/terraform.tfvars ]; then
    echo -e "${YELLOW}No terraform.tfvars found. Nothing to tear down.${NC}"
    exit 1
fi

AWS_REGION=$(grep 'aws_region' terraform/terraform.tfvars | head -1 | sed 's/.*= *"\(.*\)"/\1/')
AWS_REGION="${AWS_REGION:-ap-south-1}"

echo -e "${RED}WARNING: This will permanently delete SupplyShield resources:${NC}"
echo "  - ECS cluster and all services"
if [ "$KEEP_DB" = true ]; then
    echo -e "  - RDS database: ${GREEN}KEEPING (--keep-db)${NC}"
else
    echo "  - RDS database (all scan data)"
fi
echo "  - S3 bucket (all SBOMs)"
echo "  - SQS queues"
if [ "$KEEP_IMAGES" = true ]; then
    echo -e "  - ECR repositories: ${GREEN}KEEPING (--keep-images)${NC}"
else
    echo "  - ECR repositories (all Docker images)"
fi
echo "  - Lambda webhook"
echo "  - Secrets Manager secrets"
echo "  - IAM roles and policies"
echo "  - VPC endpoints"
echo ""

if ! confirm "Are you sure you want to proceed?"; then
    echo "Aborted."
    exit 0
fi

echo ""
if ! confirm "This cannot be undone. Type 'y' again to confirm."; then
    echo "Aborted."
    exit 0
fi

echo ""

# Scale down ECS services first
echo -e "${GREEN}Scaling down ECS services...${NC}"
cd terraform
CLUSTER=$(terraform output -raw ecs_cluster_name 2>/dev/null || echo "")
cd ..
if [ -n "$CLUSTER" ]; then
    for svc in daemon web scancodeio purldb crons; do
        aws ecs update-service --cluster "$CLUSTER" --service "$svc" \
            --desired-count 0 --region "$AWS_REGION" \
            --output text --query 'service.serviceName' 2>/dev/null && \
            echo "  Scaled down: $svc" || true
    done
    echo "Waiting for tasks to drain..."
    sleep 10
fi

# Empty S3 bucket (including versioned objects)
echo ""
echo -e "${GREEN}Emptying S3 bucket...${NC}"
cd terraform
BUCKET=$(terraform output -raw s3_bucket_name 2>/dev/null || echo "")
cd ..
if [ -n "$BUCKET" ]; then
    python3 -c "
import boto3
s3 = boto3.resource('s3', region_name='${AWS_REGION}')
try:
    bucket = s3.Bucket('${BUCKET}')
    bucket.object_versions.all().delete()
    print('  Emptied: ${BUCKET}')
except Exception as e:
    print(f'  Bucket already empty or not found: {e}')
" 2>/dev/null || echo "  Could not empty bucket"
fi

# Delete ECR images
echo ""
cd terraform
PROJECT=$(grep 'project_name' terraform.tfvars | head -1 | sed 's/.*= *"\(.*\)"/\1/')
PROJECT="${PROJECT:-supplyshield}"
cd ..
if [ "$KEEP_IMAGES" = true ]; then
    echo -e "${GREEN}Skipping ECR cleanup (--keep-images).${NC}"
else
    echo -e "${GREEN}Cleaning ECR repositories...${NC}"
    for repo in daemon web scancodeio purldb crons; do
        IMAGES=$(aws ecr list-images --repository-name "${PROJECT}/${repo}" --region "$AWS_REGION" \
            --query 'imageIds[*]' --output json 2>/dev/null || echo "[]")
        if [ "$IMAGES" != "[]" ] && [ -n "$IMAGES" ]; then
            aws ecr batch-delete-image --repository-name "${PROJECT}/${repo}" \
                --image-ids "$IMAGES" --region "$AWS_REGION" --output text 2>/dev/null && \
                echo "  Cleaned: ${PROJECT}/${repo}" || true
        fi
    done
fi

# Clean up security group cross-references
echo ""
echo -e "${GREEN}Cleaning up security group references...${NC}"
ECS_SG=$(aws ec2 describe-security-groups --filters "Name=group-name,Values=${PROJECT}-*-ecs-*" --region "$AWS_REGION" --query 'SecurityGroups[0].GroupId' --output text 2>/dev/null || echo "")
if [ -n "$ECS_SG" ] && [ "$ECS_SG" != "None" ]; then
    # Find and remove any rules in other SGs that reference the ECS SG
    REFERRING_SGS=$(aws ec2 describe-security-groups --filters "Name=ip-permission.group-id,Values=$ECS_SG" --region "$AWS_REGION" --query 'SecurityGroups[*].GroupId' --output text 2>/dev/null || echo "")
    for sg in $REFERRING_SGS; do
        if [ "$sg" != "$ECS_SG" ]; then
            RULES=$(aws ec2 describe-security-group-rules --filters "Name=group-id,Values=$sg" --region "$AWS_REGION" --query "SecurityGroupRules[?ReferencedGroupInfo.GroupId=='$ECS_SG'].SecurityGroupRuleId" --output text 2>/dev/null || echo "")
            for rule in $RULES; do
                aws ec2 revoke-security-group-ingress --group-id "$sg" --security-group-rule-ids "$rule" --region "$AWS_REGION" 2>/dev/null && \
                    echo "  Removed reference from $sg" || true
            done
        fi
    done
fi

# Terraform destroy
echo ""
if [ "$KEEP_DB" = true ]; then
    echo -e "${GREEN}Removing RDS from Terraform state (keeping database)...${NC}"
    cd terraform
    terraform state rm aws_db_instance.main 2>/dev/null || true
    terraform state rm aws_secretsmanager_secret.db_password 2>/dev/null || true
    terraform state rm aws_secretsmanager_secret_version.db_password 2>/dev/null || true
    terraform state rm aws_db_subnet_group.main 2>/dev/null || true
    terraform state rm aws_db_parameter_group.main 2>/dev/null || true
    terraform state rm aws_security_group.rds 2>/dev/null || true
    cd ..
    echo "  RDS will be preserved."
fi

if [ "$KEEP_IMAGES" = true ]; then
    echo -e "${GREEN}Removing ECR repositories from Terraform state (keeping images)...${NC}"
    cd terraform
    for repo in daemon web scancodeio purldb crons; do
        terraform state rm "aws_ecr_lifecycle_policy.services[\"$repo\"]" 2>/dev/null || true
        terraform state rm "aws_ecr_repository.services[\"$repo\"]" 2>/dev/null || true
    done
    cd ..
    echo "  ECR repositories and images will be preserved."
fi

echo ""
echo -e "${GREEN}Running terraform destroy...${NC}"
cd terraform
terraform destroy

# Force-delete secrets (skip recovery window so setup.sh can recreate them)
echo ""
echo -e "${GREEN}Force-deleting secrets (skip recovery window)...${NC}"
for secret in $(terraform state list 2>/dev/null | grep aws_secretsmanager_secret\\. | sed 's/aws_secretsmanager_secret\.\(.*\)/\1/'); do
    true  # secrets already destroyed by terraform
done
PROJECT=$(grep 'project_name' terraform.tfvars 2>/dev/null | head -1 | sed 's/.*= *"\(.*\)"/\1/')
PROJECT="${PROJECT:-supplyshield}"
ENV=$(grep 'environment' terraform.tfvars 2>/dev/null | head -1 | sed 's/.*= *"\(.*\)"/\1/')
ENV="${ENV:-prod}"
SECRETS_TO_DELETE="django-secret-key github-app-private-key vulnerablecode-api-key webhook-secret github-webhook-secret"
if [ "$KEEP_DB" = false ]; then
    SECRETS_TO_DELETE="$SECRETS_TO_DELETE db-password"
fi
for secret_name in $SECRETS_TO_DELETE; do
    aws secretsmanager delete-secret --secret-id "${PROJECT}-${ENV}/${secret_name}" \
        --force-delete-without-recovery --region "$AWS_REGION" 2>/dev/null && \
        echo "  Force-deleted: ${secret_name}" || true
done

cd ..

echo ""
echo -e "${GREEN}═══════════════════════════════════════${NC}"
echo -e "${GREEN}  SupplyShield has been removed.       ${NC}"
echo -e "${GREEN}═══════════════════════════════════════${NC}"
echo ""
if [ "$KEEP_DB" = true ]; then
    echo -e "${YELLOW}Note: RDS database was preserved. To delete it manually:${NC}"
    echo "  aws rds delete-db-instance --db-instance-identifier <name> --skip-final-snapshot --region $AWS_REGION"
    echo ""
fi
if [ "$KEEP_IMAGES" = true ]; then
    echo -e "${YELLOW}Note: ECR repositories and images were preserved. To delete them manually:${NC}"
    echo "  for repo in daemon web scancodeio purldb crons; do aws ecr delete-repository --repository-name ${PROJECT}/\$repo --force --region $AWS_REGION; done"
    echo ""
fi
echo "Remember to also:"
echo "  - Remove DNS records pointing to the ALB"
echo "  - Delete the GitHub App webhook configuration"
echo "  - Remove the Google OAuth redirect URI"
echo ""
