############################
# General
############################

variable "aws_region" {
  description = "AWS region to deploy into"
  type        = string
  default     = "ap-south-1"
}

variable "project_name" {
  description = "Project name used for resource naming"
  type        = string
  default     = "supplyshield"
}

variable "environment" {
  description = "Deployment environment"
  type        = string
  default     = "prod"
}

############################
# Networking — Existing infra
############################

variable "vpc_id" {
  description = "ID of the existing VPC to deploy into"
  type        = string
}

variable "private_subnet_ids" {
  description = "List of existing private subnet IDs for ECS tasks and RDS"
  type        = list(string)
}

variable "alb_arn" {
  description = "ARN of the existing ALB to attach listener rules to"
  type        = string
}

variable "alb_https_listener_arn" {
  description = "ARN of the existing HTTPS (443) listener on the ALB"
  type        = string
}

variable "alb_security_group_id" {
  description = "Security group ID of the existing ALB"
  type        = string
}

############################
# Database
############################

variable "db_instance_class" {
  description = "RDS instance class"
  type        = string
  default     = "db.t4g.small"
}

variable "db_name" {
  description = "Primary database name"
  type        = string
  default     = "scancodeio"
}

variable "db_username" {
  description = "Database master username"
  type        = string
  default     = "scancodeio"
}

variable "db_multi_az" {
  description = "Enable Multi-AZ for RDS"
  type        = bool
  default     = false
}

variable "db_allocated_storage" {
  description = "Allocated storage for RDS in GB"
  type        = number
  default     = 50
}

variable "db_max_allocated_storage" {
  description = "Maximum storage for RDS autoscaling in GB"
  type        = number
  default     = 200
}

############################
# GitHub App
############################

variable "github_app_id" {
  description = "GitHub App ID"
  type        = string
}

variable "github_app_installation_id" {
  description = "GitHub App Installation ID"
  type        = string
}

variable "github_org" {
  description = "GitHub organization name"
  type        = string
}

variable "github_app_private_key_path" {
  description = "Local path to the GitHub App private key PEM file"
  type        = string
  default     = "../etc/secrets/github_app_private_key.pem"
}

############################
# ECS — Resource allocation
############################

variable "daemon_cpu" {
  description = "CPU units for the daemon task (1024 = 1 vCPU)"
  type        = number
  default     = 2048
}

variable "daemon_memory" {
  description = "Memory in MiB for the daemon task"
  type        = number
  default     = 8192
}

variable "daemon_ephemeral_storage" {
  description = "Ephemeral storage in GiB for daemon (repo cloning + SBOM generation)"
  type        = number
  default     = 50
}

variable "scancodeio_cpu" {
  description = "CPU units for the ScanCode.io task"
  type        = number
  default     = 1024
}

variable "scancodeio_memory" {
  description = "Memory in MiB for the ScanCode.io task"
  type        = number
  default     = 8192
}

variable "scancodeio_workers" {
  description = "Number of gunicorn workers for ScanCode.io. Keep this proportional to scancodeio_cpu/scancodeio_memory: ScanCode.io's scan pipelines are memory-heavy per request, so too many workers on a small task will trigger OOM kills under load."
  type        = number
  default     = 3
}

variable "web_cpu" {
  description = "CPU units for the web task"
  type        = number
  default     = 512
}

variable "web_memory" {
  description = "Memory in MiB for the web task"
  type        = number
  default     = 1024
}

variable "web_workers" {
  description = "Number of gunicorn workers for the web app"
  type        = number
  default     = 4
}

variable "crons_cpu" {
  description = "CPU units for the crons task"
  type        = number
  default     = 512
}

variable "crons_memory" {
  description = "Memory in MiB for the crons task"
  type        = number
  default     = 1024
}

variable "purldb_cpu" {
  description = "CPU units for the PurlDB task"
  type        = number
  default     = 1024
}

variable "purldb_memory" {
  description = "Memory in MiB for the PurlDB task"
  type        = number
  default     = 2048
}

variable "purldb_workers" {
  description = "Number of gunicorn workers for PurlDB"
  type        = number
  default     = 8
}

############################
# Optional integrations
############################

variable "slack_webhook_url" {
  description = "Slack webhook URL for failure alerts (optional)"
  type        = string
  default     = ""
  sensitive   = true
}

variable "jira_url" {
  description = "Jira instance URL (optional)"
  type        = string
  default     = ""
}

variable "jira_user" {
  description = "Jira user email (optional)"
  type        = string
  default     = ""
}

variable "jira_token" {
  description = "Jira API token (optional)"
  type        = string
  default     = ""
  sensitive   = true
}

variable "vulnerablecode_api_key" {
  description = "VulnerableCode API key for vulnerability lookups"
  type        = string
  sensitive   = true
}

variable "go_private" {
  description = "GOPRIVATE setting for private Go modules (optional)"
  type        = string
  default     = ""
}

variable "excluded_repos" {
  description = "Comma-separated list of org/repo to exclude from scanning"
  type        = string
  default     = ""
}

variable "allowed_hosts" {
  description = "Django ALLOWED_HOSTS for ScanCode.io"
  type        = string
  default     = "*"
}

variable "priority_sqs_queue_name" {
  description = "SQS queue name for priority scans"
  type        = string
  default     = ""
}

variable "priority_queue_message_template" {
  description = "JSON template for priority scan queue messages"
  type        = string
  default     = ""
}

variable "fetch_license" {
  description = "Enable license fetching in scans"
  type        = string
  default     = "false"
}

variable "domain_name" {
  description = "Base domain for SupplyShield services (e.g., security.yourcompany.com)"
  type        = string
}

variable "google_client_id" {
  description = "Google OAuth Client ID for SSO"
  type        = string
  default     = ""
}

variable "google_client_secret" {
  description = "Google OAuth Client Secret for SSO"
  type        = string
  default     = ""
  sensitive   = true
}

variable "sso_allowed_domains" {
  description = "Comma-separated list of email domains allowed to sign in"
  type        = string
  default     = ""
}

variable "codeartifact_domain" {
  description = "AWS CodeArtifact domain name (optional, for Java private deps)"
  type        = string
  default     = ""
}

variable "codeartifact_owner" {
  description = "AWS account ID that owns the CodeArtifact domain"
  type        = string
  default     = ""
}
