############################
# Database password
############################

resource "aws_secretsmanager_secret" "db_password" {
  name                    = "${local.name_prefix}/db-password"
  description             = "SupplyShield PostgreSQL database password"
  recovery_window_in_days = 0

  tags = merge(local.service_tags["database"], {
    Name = "${local.name_prefix}-db-password"
  })
}

resource "aws_secretsmanager_secret_version" "db_password" {
  secret_id     = aws_secretsmanager_secret.db_password.id
  secret_string = random_password.db_password.result

  lifecycle {
    ignore_changes = [secret_string]
  }
}

############################
# Django secret key (for ScanCode.io)
############################

resource "aws_secretsmanager_secret" "django_secret_key" {
  name                    = "${local.name_prefix}/django-secret-key"
  description             = "Django SECRET_KEY for ScanCode.io"
  recovery_window_in_days = 0

  tags = merge(local.service_tags["scancodeio"], {
    Name = "${local.name_prefix}-django-secret-key"
  })
}

resource "aws_secretsmanager_secret_version" "django_secret_key" {
  secret_id     = aws_secretsmanager_secret.django_secret_key.id
  secret_string = random_password.django_secret_key.result
}

############################
# GitHub App private key
############################

resource "aws_secretsmanager_secret" "github_app_private_key" {
  name                    = "${local.name_prefix}/github-app-private-key"
  description             = "GitHub App private key PEM for SupplyShield"
  recovery_window_in_days = 0

  tags = merge(local.service_tags["daemon"], {
    Name = "${local.name_prefix}-github-app-key"
  })
}

resource "aws_secretsmanager_secret_version" "github_app_private_key" {
  secret_id     = aws_secretsmanager_secret.github_app_private_key.id
  secret_string = file(var.github_app_private_key_path)
}

############################
# VulnerableCode API key
############################

resource "aws_secretsmanager_secret" "vulnerablecode_api_key" {
  name                    = "${local.name_prefix}/vulnerablecode-api-key"
  description             = "VulnerableCode API key for vulnerability lookups"
  recovery_window_in_days = 0

  tags = merge(local.service_tags["scancodeio"], {
    Name = "${local.name_prefix}-vulnerablecode-api-key"
  })
}

resource "aws_secretsmanager_secret_version" "vulnerablecode_api_key" {
  secret_id     = aws_secretsmanager_secret.vulnerablecode_api_key.id
  secret_string = var.vulnerablecode_api_key
}

############################
# Optional — Jira token
############################

resource "aws_secretsmanager_secret" "jira_token" {
  count = var.jira_token != "" ? 1 : 0

  name                    = "${local.name_prefix}/jira-token"
  description             = "Jira API token for SupplyShield SecBug creation"
  recovery_window_in_days = 0

  tags = merge(local.service_tags["daemon"], {
    Name = "${local.name_prefix}-jira-token"
  })
}

resource "aws_secretsmanager_secret_version" "jira_token" {
  count = var.jira_token != "" ? 1 : 0

  secret_id     = aws_secretsmanager_secret.jira_token[0].id
  secret_string = var.jira_token
}
