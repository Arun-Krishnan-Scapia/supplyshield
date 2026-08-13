############################
# Networking
############################

output "web_url" {
  description = "SupplyShield dashboard URL"
  value       = "https://supplyshield.${var.domain_name}"
}

output "scancodeio_url" {
  description = "ScanCode.io URL"
  value       = "https://scancodeio.${var.domain_name}"
}

output "purldb_url" {
  description = "PurlDB URL"
  value       = "https://purldb.${var.domain_name}"
}

############################
# Database
############################

output "rds_endpoint" {
  description = "RDS PostgreSQL endpoint"
  value       = aws_db_instance.main.endpoint
}

output "rds_address" {
  description = "RDS hostname (without port)"
  value       = aws_db_instance.main.address
}

############################
# Storage & Queue
############################

output "s3_bucket_name" {
  description = "S3 bucket for SBOM storage"
  value       = aws_s3_bucket.sbom.id
}

output "sqs_queue_url" {
  description = "SQS queue URL — send CI/CD build messages here"
  value       = aws_sqs_queue.builds.url
}

output "sqs_queue_arn" {
  description = "SQS queue ARN"
  value       = aws_sqs_queue.builds.arn
}

output "sqs_dlq_url" {
  description = "SQS dead letter queue URL"
  value       = aws_sqs_queue.builds_dlq.url
}

############################
# ECR
############################

output "ecr_repository_urls" {
  description = "ECR repository URLs for building and pushing images"
  value = {
    for name, repo in aws_ecr_repository.services : name => repo.repository_url
  }
}

############################
# ECS
############################

output "ecs_cluster_name" {
  description = "ECS cluster name"
  value       = aws_ecs_cluster.main.name
}

output "migrate_task_definition" {
  description = "Task definition ARN for running database migrations"
  value       = aws_ecs_task_definition.scancode_migrate.arn
}

output "ecs_security_group_id" {
  description = "Security group ID for ECS tasks"
  value       = aws_security_group.ecs_tasks.id
}

############################
# Secrets
############################

output "db_password_secret_arn" {
  description = "Secrets Manager ARN for the database password"
  value       = aws_secretsmanager_secret.db_password.arn
}
