#!/bin/bash
set -e

echo ""
echo "  ╔═══════════════════════════════════════╗"
echo "  ║       SupplyShield Setup Wizard        ║"
echo "  ║   Supply Chain Security for Your Org   ║"
echo "  ╚═══════════════════════════════════════╝"
echo ""

TFVARS_FILE="terraform/terraform.tfvars"

# Colors
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

prompt() {
    local var_name=$1
    local prompt_text=$2
    local default=$3
    if [ -n "$default" ]; then
        read -rp "$(echo -e "${CYAN}${prompt_text}${NC} [${default}]: ")" value
        eval "$var_name=\"${value:-$default}\""
    else
        read -rp "$(echo -e "${CYAN}${prompt_text}${NC}: ")" value
        eval "$var_name=\"$value\""
    fi
}

prompt_secret() {
    local var_name=$1
    local prompt_text=$2
    read -srp "$(echo -e "${CYAN}${prompt_text}${NC}: ")" value
    echo ""
    eval "$var_name=\"$value\""
}

confirm() {
    read -rp "$(echo -e "${YELLOW}$1${NC} [y/N]: ")" yn
    case $yn in
        [Yy]*) return 0 ;;
        *) return 1 ;;
    esac
}

# Step 0: Submodule init
echo -e "${GREEN}Initializing submodules...${NC}"
git submodule update --init --recursive 2>/dev/null || true
echo ""

echo -e "${GREEN}Step 1/6: AWS Configuration${NC}"
echo "─────────────────────────────"

prompt AWS_REGION "AWS Region" "ap-south-1"

# Check AWS credentials
if ! aws sts get-caller-identity --region "$AWS_REGION" > /dev/null 2>&1; then
    echo -e "${YELLOW}AWS credentials not found or expired. Please authenticate first.${NC}"
    echo "Run: aws sso login (or configure credentials)"
    exit 1
fi

ACCOUNT_ID=$(aws sts get-caller-identity --query 'Account' --output text --region "$AWS_REGION")
echo -e "  Account: ${GREEN}${ACCOUNT_ID}${NC}"

# Discover VPCs
echo ""
echo "Available VPCs:"
aws ec2 describe-vpcs --region "$AWS_REGION" \
    --query 'Vpcs[*].[VpcId, Tags[?Key==`Name`].Value | [0], CidrBlock]' \
    --output text | while read -r vid name cidr; do
    echo "  $vid  ${name:-unnamed}  ($cidr)"
done
echo ""
prompt VPC_ID "VPC ID"

# Discover private subnets
echo ""
echo "Private subnets in $VPC_ID:"
aws ec2 describe-subnets --region "$AWS_REGION" \
    --filters "Name=vpc-id,Values=$VPC_ID" "Name=map-public-ip-on-launch,Values=false" \
    --query 'Subnets[*].[SubnetId, AvailabilityZone, CidrBlock, Tags[?Key==`Name`].Value | [0]]' \
    --output text | while read -r sid az cidr name; do
    echo "  $sid  $az  $cidr  ${name:-unnamed}"
done
echo ""
prompt SUBNET_1 "Private Subnet 1 (ID)"
prompt SUBNET_2 "Private Subnet 2 (ID)"

# ALB
echo ""
echo "Available internal ALBs:"
aws elbv2 describe-load-balancers --region "$AWS_REGION" \
    --query 'LoadBalancers[?Scheme==`internal`].[LoadBalancerArn, LoadBalancerName, DNSName]' \
    --output text | while read -r arn name dns; do
    echo "  ${name}  (${dns})"
    echo "    ARN: $arn"
done
echo ""

if confirm "Use an existing ALB?"; then
    prompt ALB_ARN "ALB ARN"

    ALB_LISTENER_ARN=$(aws elbv2 describe-listeners --load-balancer-arn "$ALB_ARN" --region "$AWS_REGION" \
        --query 'Listeners[?Protocol==`HTTPS`] | [0].ListenerArn' --output text)
    echo -e "  HTTPS Listener: ${GREEN}${ALB_LISTENER_ARN}${NC}"

    ALB_SG=$(aws elbv2 describe-load-balancers --load-balancer-arns "$ALB_ARN" --region "$AWS_REGION" \
        --query 'LoadBalancers[0].SecurityGroups[0]' --output text)
    echo -e "  ALB Security Group: ${GREEN}${ALB_SG}${NC}"
else
    echo -e "${YELLOW}SupplyShield will create a new internal ALB. You'll need to configure DNS after deployment.${NC}"
    ALB_ARN=""
    ALB_LISTENER_ARN=""
    ALB_SG=""
fi

echo ""
echo -e "${GREEN}Step 2/6: Git Provider${NC}"
echo "─────────────────────────────"

echo "  1) GitHub"
echo "  2) Bitbucket"
prompt GIT_PROVIDER_CHOICE "Select git provider" "1"
case $GIT_PROVIDER_CHOICE in
    2) GIT_PROVIDER="bitbucket" ;;
    *) GIT_PROVIDER="github" ;;
esac

prompt GIT_ORG "Organization name (e.g., your-company)"

if [ "$GIT_PROVIDER" = "github" ]; then
    echo ""
    echo -e "${YELLOW}You need a GitHub App for SupplyShield to clone repos.${NC}"
    echo "Create one at: https://github.com/organizations/${GIT_ORG}/settings/apps/new"
    echo "Required permissions: Repository contents (Read)"
    echo ""
    prompt GITHUB_APP_ID "GitHub App ID"
    prompt GITHUB_APP_INSTALLATION_ID "GitHub App Installation ID"
    DEFAULT_PEM="etc/secrets/github_app_private_key.pem"
    if [ -f "$DEFAULT_PEM" ]; then
        GITHUB_APP_KEY_PATH="../${DEFAULT_PEM}"
        echo -e "  PEM file found: ${GREEN}${DEFAULT_PEM}${NC}"
    else
        prompt GITHUB_APP_KEY_PATH "Path to GitHub App private key (.pem file)"
        # Expand ~ to home directory
        GITHUB_APP_KEY_PATH="${GITHUB_APP_KEY_PATH/#\~/$HOME}"
        if [ ! -f "$GITHUB_APP_KEY_PATH" ]; then
            echo -e "${YELLOW}Warning: PEM file not found at $GITHUB_APP_KEY_PATH${NC}"
        fi
        # Use absolute path for terraform
        GITHUB_APP_KEY_PATH="$(cd "$(dirname "$GITHUB_APP_KEY_PATH")" 2>/dev/null && pwd)/$(basename "$GITHUB_APP_KEY_PATH")"
    fi
fi

echo ""
echo -e "${GREEN}Step 3/6: External Services${NC}"
echo "─────────────────────────────"

prompt VULNERABLECODE_KEY "VulnerableCode API key (get from public.vulnerablecode.io)" ""

echo ""
if confirm "Configure Slack notifications?"; then
    prompt SLACK_URL "Slack webhook URL"
else
    SLACK_URL=""
fi

echo ""
if confirm "Configure JIRA integration?"; then
    prompt JIRA_URL "JIRA URL (e.g., https://yourorg.atlassian.net)"
    prompt JIRA_USER "JIRA user email"
    prompt_secret JIRA_TOKEN "JIRA API token"
else
    JIRA_URL=""
    JIRA_USER=""
    JIRA_TOKEN=""
fi

echo ""
if confirm "Configure private CodeArtifact access (for internal Java packages)?"; then
    prompt CODEARTIFACT_DOMAIN "CodeArtifact domain name"
    prompt CODEARTIFACT_OWNER "CodeArtifact owner AWS account ID"
else
    CODEARTIFACT_DOMAIN=""
    CODEARTIFACT_OWNER=""
fi

echo ""
echo -e "${GREEN}Step 4/6: Authentication (Google SSO)${NC}"
echo "─────────────────────────────"

prompt DOMAIN_NAME "Base domain for services (e.g., security.yourcompany.com)"
if confirm "Enable Google SSO?"; then
    prompt GOOGLE_CLIENT_ID "Google OAuth Client ID"
    prompt_secret GOOGLE_CLIENT_SECRET "Google OAuth Client Secret"
    prompt SSO_ALLOWED_DOMAINS "Allowed email domains (comma-separated)" ""
fi

echo ""
echo -e "${GREEN}Step 5/6: Deployment Options${NC}"
echo "─────────────────────────────"

prompt ENVIRONMENT "Environment name" "prod"
prompt PROJECT_NAME "Project name (used as resource prefix)" "supplyshield"

echo ""
echo "Instance sizing:"
echo "  1) Small  — single developer, < 50 repos (lower cost)"
echo "  2) Medium — team, 50-300 repos (recommended)"
echo "  3) Large  — org-wide, 300+ repos"
prompt SIZE_CHOICE "Select size" "2"

case $SIZE_CHOICE in
    1)
        DB_CLASS="db.t4g.micro"
        DAEMON_CPU=1024; DAEMON_MEM=4096
        WEB_CPU=256; WEB_MEM=512
        SCIO_CPU=512; SCIO_MEM=2048
        ;;
    3)
        DB_CLASS="db.t4g.medium"
        DAEMON_CPU=2048; DAEMON_MEM=8192
        WEB_CPU=512; WEB_MEM=1024
        SCIO_CPU=2048; SCIO_MEM=4096
        ;;
    *)
        DB_CLASS="db.t4g.small"
        DAEMON_CPU=2048; DAEMON_MEM=8192
        WEB_CPU=512; WEB_MEM=1024
        SCIO_CPU=1024; SCIO_MEM=4096
        ;;
esac

echo ""
echo -e "${GREEN}Step 6/6: Review${NC}"
echo "─────────────────────────────"
echo ""
echo "  AWS Region:         $AWS_REGION"
echo "  VPC:                $VPC_ID"
echo "  Subnets:            $SUBNET_1, $SUBNET_2"
echo "  ALB:                ${ALB_ARN:-will be created}"
echo ""
echo "  Git Provider:       $GIT_PROVIDER"
echo "  Organization:       $GIT_ORG"
echo "  GitHub App ID:      ${GITHUB_APP_ID:-N/A}"
echo ""
echo "  Environment:        $ENVIRONMENT"
echo "  DB Instance:        $DB_CLASS"
echo "  Daemon:             ${DAEMON_CPU} CPU / ${DAEMON_MEM} MB"
echo ""
echo "  Slack:              ${SLACK_URL:-not configured}"
echo "  JIRA:               ${JIRA_URL:-not configured}"
echo "  CodeArtifact:       ${CODEARTIFACT_DOMAIN:-not configured}"
echo ""

if ! confirm "Proceed with this configuration?"; then
    echo "Aborted."
    exit 1
fi

# Generate terraform.tfvars
echo ""
echo -e "${GREEN}Generating ${TFVARS_FILE}...${NC}"

cat > "$TFVARS_FILE" << EOF
aws_region  = "${AWS_REGION}"
environment = "${ENVIRONMENT}"
project_name = "${PROJECT_NAME}"

# Existing infrastructure
vpc_id             = "${VPC_ID}"
private_subnet_ids = ["${SUBNET_1}", "${SUBNET_2}"]
EOF

if [ -n "$ALB_ARN" ]; then
cat >> "$TFVARS_FILE" << EOF

# Existing ALB
alb_arn                = "${ALB_ARN}"
alb_https_listener_arn = "${ALB_LISTENER_ARN}"
alb_security_group_id  = "${ALB_SG}"
EOF
fi

cat >> "$TFVARS_FILE" << EOF

# GitHub App
github_org                  = "${GIT_ORG}"
github_app_id               = "${GITHUB_APP_ID}"
github_app_installation_id  = "${GITHUB_APP_INSTALLATION_ID}"
github_app_private_key_path = "${GITHUB_APP_KEY_PATH}"

# VulnerableCode
vulnerablecode_api_key = "${VULNERABLECODE_KEY}"

# Instance sizing
db_instance_class  = "${DB_CLASS}"
daemon_cpu         = ${DAEMON_CPU}
daemon_memory      = ${DAEMON_MEM}
web_cpu            = ${WEB_CPU}
web_memory         = ${WEB_MEM}
scancodeio_cpu     = ${SCIO_CPU}
scancodeio_memory  = ${SCIO_MEM}
EOF

if [ -n "$SLACK_URL" ]; then
    echo "slack_webhook_url = \"${SLACK_URL}\"" >> "$TFVARS_FILE"
fi

if [ -n "$JIRA_URL" ]; then
cat >> "$TFVARS_FILE" << EOF
jira_url   = "${JIRA_URL}"
jira_user  = "${JIRA_USER}"
jira_token = "${JIRA_TOKEN}"
EOF
fi

if [ -n "$DOMAIN_NAME" ]; then
    echo "domain_name = \"${DOMAIN_NAME}\"" >> "$TFVARS_FILE"
fi

if [ -n "$GOOGLE_CLIENT_ID" ]; then
cat >> "$TFVARS_FILE" << EOF
google_client_id     = "${GOOGLE_CLIENT_ID}"
google_client_secret = "${GOOGLE_CLIENT_SECRET}"
sso_allowed_domains  = "${SSO_ALLOWED_DOMAINS}"
EOF
fi

if [ -n "$CODEARTIFACT_DOMAIN" ]; then
cat >> "$TFVARS_FILE" << EOF
codeartifact_domain = "${CODEARTIFACT_DOMAIN}"
codeartifact_owner  = "${CODEARTIFACT_OWNER}"
EOF
fi

echo -e "${GREEN}Generated ${TFVARS_FILE}${NC}"
echo ""

if confirm "Run terraform init and apply now?"; then
    echo ""
    echo -e "${GREEN}Initializing terraform...${NC}"
    cd terraform
    terraform init

    # Import existing ECR repos (e.g. kept from a previous teardown --keep-images)
    echo ""
    echo -e "${GREEN}Creating ECR repositories...${NC}"
    for svc in daemon web crons scancodeio purldb; do
        if aws ecr describe-repositories --repository-names "${PROJECT_NAME}/${svc}" --region "$AWS_REGION" >/dev/null 2>&1; then
            if ! terraform state show "aws_ecr_repository.services[\"$svc\"]" >/dev/null 2>&1; then
                terraform import "aws_ecr_repository.services[\"$svc\"]" "${PROJECT_NAME}/${svc}" >/dev/null 2>&1 && echo "  Imported: ${PROJECT_NAME}/${svc}" || true
                terraform import "aws_ecr_lifecycle_policy.services[\"$svc\"]" "${PROJECT_NAME}/${svc}" >/dev/null 2>&1 || true
            fi
        fi
    done

    # Create ECR repos first (unblocks for_each dependencies on fresh state)
    terraform apply -auto-approve -target=aws_ecr_repository.services 2>/dev/null | grep -E "Apply complete|created" || true

    # Pre-create S3 bucket with tags (SCPs may block CreateBucket without tags)
    BUCKET_NAME="${PROJECT_NAME}-${ENVIRONMENT}-sbom-storage"
    if ! aws s3api head-bucket --bucket "$BUCKET_NAME" --region "$AWS_REGION" 2>/dev/null; then
        echo ""
        echo -e "${GREEN}Creating S3 bucket with tags...${NC}"
        TAGS_JSON='[{"Key":"CostCenter","Value":"security"},{"Key":"Group","Value":"security"},{"Key":"Pod","Value":"security"},{"Key":"Environment","Value":"'"${ENVIRONMENT}"'"},{"Key":"ServiceName","Value":"'"${PROJECT_NAME}"'-storage"},{"Key":"ManagedBy","Value":"terraform"},{"Key":"Project","Value":"'"${PROJECT_NAME}"'"},{"Key":"Name","Value":"'"${BUCKET_NAME}"'"}]'
        if [ "$AWS_REGION" = "us-east-1" ]; then
            BUCKET_CONFIG="{\"Tags\": ${TAGS_JSON}}"
        else
            BUCKET_CONFIG="{\"LocationConstraint\": \"${AWS_REGION}\", \"Tags\": ${TAGS_JSON}}"
        fi
        aws s3api create-bucket --bucket "$BUCKET_NAME" \
            --region "$AWS_REGION" \
            --create-bucket-configuration "$BUCKET_CONFIG" \
            --output text 2>&1 && echo "  Created: $BUCKET_NAME" || echo -e "${YELLOW}  Could not create bucket (may need SRE help)${NC}"
    fi
    if ! terraform state show aws_s3_bucket.sbom >/dev/null 2>&1; then
        terraform import aws_s3_bucket.sbom "$BUCKET_NAME" 2>/dev/null && echo "  Imported: $BUCKET_NAME" || true
    fi

    # Import existing resources (e.g. RDS kept from a previous teardown --keep-db)
    echo ""
    echo -e "${GREEN}Importing existing resources...${NC}"
    RDS_ID="${PROJECT_NAME}-${ENVIRONMENT}-postgres"
    if aws rds describe-db-instances --db-instance-identifier "$RDS_ID" --region "$AWS_REGION" >/dev/null 2>&1; then
        if ! terraform state show aws_db_instance.main >/dev/null 2>&1; then
            echo "  Importing existing RDS instance..."
            terraform import aws_db_instance.main "$RDS_ID" && echo "  Imported: $RDS_ID" || echo -e "${YELLOW}  RDS import failed${NC}"
            DB_SUBNET="${PROJECT_NAME}-${ENVIRONMENT}-db-subnet"
            terraform import aws_db_subnet_group.main "$DB_SUBNET" && echo "  Imported: $DB_SUBNET" || true

            # Import the parameter group and security group currently attached to the live instance
            # (otherwise fresh ones get created each cycle, forcing an unnecessary RDS modify)
            LIVE_PG=$(aws rds describe-db-instances --db-instance-identifier "$RDS_ID" --region "$AWS_REGION" \
                --query 'DBInstances[0].DBParameterGroups[0].DBParameterGroupName' --output text 2>/dev/null)
            if [ -n "$LIVE_PG" ] && [ "$LIVE_PG" != "None" ]; then
                terraform import aws_db_parameter_group.main "$LIVE_PG" && echo "  Imported: $LIVE_PG" || true
            fi
            LIVE_RDS_SG=$(aws rds describe-db-instances --db-instance-identifier "$RDS_ID" --region "$AWS_REGION" \
                --query 'DBInstances[0].VpcSecurityGroups[0].VpcSecurityGroupId' --output text 2>/dev/null)
            if [ -n "$LIVE_RDS_SG" ] && [ "$LIVE_RDS_SG" != "None" ]; then
                terraform import aws_security_group.rds "$LIVE_RDS_SG" && echo "  Imported: $LIVE_RDS_SG" || true
            fi
        else
            echo "  RDS already in state."
        fi
    else
        echo "  No existing RDS found (will create new)."
    fi

    # Import orphaned db-password secret (kept alive by teardown --keep-db, not destroyed)
    DB_PASSWORD_SECRET="${PROJECT_NAME}-${ENVIRONMENT}/db-password"
    if aws secretsmanager describe-secret --secret-id "$DB_PASSWORD_SECRET" --region "$AWS_REGION" >/dev/null 2>&1; then
        if ! terraform state show aws_secretsmanager_secret.db_password >/dev/null 2>&1; then
            terraform import aws_secretsmanager_secret.db_password "$DB_PASSWORD_SECRET" && echo "  Imported: $DB_PASSWORD_SECRET" || true
        fi
        if ! terraform state show aws_secretsmanager_secret_version.db_password >/dev/null 2>&1; then
            DB_PASSWORD_VERSION_ID=$(aws secretsmanager get-secret-value --secret-id "$DB_PASSWORD_SECRET" --region "$AWS_REGION" --query 'VersionId' --output text 2>/dev/null)
            if [ -n "$DB_PASSWORD_VERSION_ID" ]; then
                terraform import aws_secretsmanager_secret_version.db_password "${DB_PASSWORD_SECRET}|${DB_PASSWORD_VERSION_ID}" && echo "  Imported: ${DB_PASSWORD_SECRET} version" || true
            fi
        fi
    fi

    echo ""
    echo -e "${GREEN}Applying...${NC}"
    terraform apply -auto-approve
    echo ""
    cd ..

    # Build and push Docker images (skip if all images already exist, e.g. kept via teardown --keep-images)
    echo ""
    IMAGES_EXIST=true
    for svc in daemon web crons scancodeio purldb; do
        if ! aws ecr describe-images --repository-name "${PROJECT_NAME}/${svc}" --region "$AWS_REGION" \
            --query 'imageDetails[?contains(imageTags || `[]`, `latest`)]' --output text 2>/dev/null | grep -q .; then
            IMAGES_EXIST=false
            break
        fi
    done

    if [ "$IMAGES_EXIST" = true ]; then
        echo -e "${GREEN}Existing images found in ECR (kept from teardown --keep-images). Skipping build.${NC}"
        echo "To rebuild anyway: bash terraform/scripts/push-images.sh $ACCOUNT_ID $AWS_REGION"
    else
        echo -e "${GREEN}Building and pushing Docker images...${NC}"
        echo "This will take 10-20 minutes (daemon image is large)."
        echo ""
        if confirm "Build and push images now?"; then
            bash terraform/scripts/push-images.sh "$ACCOUNT_ID" "$AWS_REGION"
        else
            echo ""
            echo -e "${YELLOW}Skipped. Run manually:${NC}"
            echo "  bash terraform/scripts/push-images.sh $ACCOUNT_ID $AWS_REGION"
        fi
    fi

    # Initialize database
    echo ""
    echo -e "${GREEN}Initializing database...${NC}"
    cd terraform
    RDS_ENDPOINT=$(terraform output -raw rds_address 2>/dev/null || echo "")
    cd ..
    if [ -n "$RDS_ENDPOINT" ]; then
        DB_PASSWORD=$(aws secretsmanager get-secret-value \
            --secret-id "$(cd terraform && terraform output -raw db_password_secret_arn)" \
            --region "$AWS_REGION" \
            --query 'SecretString' --output text 2>/dev/null || echo "")
        if [ -n "$DB_PASSWORD" ] && command -v psql >/dev/null 2>&1; then
            echo "Running database schema initialization..."
            bash terraform/scripts/init-database.sh "$RDS_ENDPOINT" "${DB_USERNAME:-scancodeio}" "$DB_PASSWORD"
        elif [ -n "$DB_PASSWORD" ]; then
            echo -e "${YELLOW}psql not found. Run DB init manually from a machine with psql:${NC}"
            echo "  bash terraform/scripts/init-database.sh $RDS_ENDPOINT scancodeio <password>"
        else
            echo -e "${YELLOW}Could not retrieve DB password. Run manually:${NC}"
            echo "  bash terraform/scripts/init-database.sh <rds-endpoint> scancodeio <password>"
        fi
    else
        echo -e "${YELLOW}Could not get RDS endpoint. Run manually after terraform apply.${NC}"
    fi

    # Run ScanCode.io migrations
    echo ""
    echo -e "${GREEN}Running ScanCode.io migrations...${NC}"
    cd terraform
    CLUSTER_NAME=$(terraform output -raw ecs_cluster_name 2>/dev/null || echo "")
    MIGRATE_TASK=$(terraform output -raw migrate_task_definition 2>/dev/null || echo "")
    cd ..
    if [ -n "$CLUSTER_NAME" ] && [ -n "$MIGRATE_TASK" ]; then
        aws ecs run-task \
            --cluster "$CLUSTER_NAME" \
            --task-definition "$MIGRATE_TASK" \
            --launch-type FARGATE \
            --network-configuration "awsvpcConfiguration={subnets=[$SUBNET_1,$SUBNET_2],securityGroups=[$(cd terraform && terraform output -raw ecs_security_group_id 2>/dev/null)],assignPublicIp=DISABLED}" \
            --region "$AWS_REGION" \
            --output text --query 'tasks[0].taskArn' 2>/dev/null && \
            echo "Migration task started. Check ECS console for status." || \
            echo -e "${YELLOW}Could not start migration. Run manually from ECS console.${NC}"
    fi

    # Force new deployment to pick up images
    echo ""
    echo -e "${GREEN}Starting ECS services...${NC}"
    for svc in scancodeio purldb daemon web crons; do
        aws ecs update-service --cluster "$CLUSTER_NAME" --service "$svc" \
            --force-new-deployment --region "$AWS_REGION" \
            --output text --query 'service.serviceName' 2>/dev/null && \
            echo "  Started: $svc" || echo "  Skipped: $svc (may not exist yet)"
    done

    echo ""
    cd terraform
    WEBHOOK_URL=$(terraform output -raw webhook_url 2>/dev/null || echo "")
    WEB_URL=$(terraform output -raw web_url 2>/dev/null || echo "")
    cd ..

    echo ""
    echo -e "${GREEN}═══════════════════════════════════════${NC}"
    echo -e "${GREEN}  SupplyShield deployed successfully!  ${NC}"
    echo -e "${GREEN}═══════════════════════════════════════${NC}"
    echo ""
    echo "Next steps:"
    echo ""
    echo "1. Point DNS to your ALB:"
    echo "   supplyshield.${DOMAIN_NAME}"
    echo "   scancodeio.${DOMAIN_NAME}"
    echo "   purldb.${DOMAIN_NAME}"
    echo ""
    if [ -n "$WEBHOOK_URL" ]; then
        echo "2. Configure your GitHub App webhook:"
        echo "   URL:    $WEBHOOK_URL"
        echo "   Secret: $(cd terraform && terraform output -raw webhook_secret 2>/dev/null)"
        echo "   Events: Push"
        echo ""
    fi
    echo "3. Open SupplyShield: ${WEB_URL}"
    echo "4. Complete configuration at /setup in the web UI"
    echo ""
else
    echo ""
    echo "Configuration saved to ${TFVARS_FILE}"
    echo ""
    echo "To deploy manually:"
    echo "  1. cd terraform && terraform init && terraform apply"
    echo "  2. bash terraform/scripts/push-images.sh <account-id> <region>"
    echo "  3. bash terraform/scripts/init-database.sh <rds-endpoint> scancodeio <password>"
    echo "  4. Point DNS to ALB for supplyshield/scancodeio/purldb.${DOMAIN_NAME}"
    echo ""
fi
