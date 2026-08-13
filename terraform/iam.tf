############################
# ECS Task Execution Role
# (pulling images, writing logs, reading secrets)
############################

resource "aws_iam_role" "ecs_execution" {
  name = "${local.name_prefix}-ecs-execution"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "ecs-tasks.amazonaws.com"
      }
    }]
  })

  tags = merge(local.service_tags["cluster"], {
    Name = "${local.name_prefix}-ecs-execution"
  })
}

resource "aws_iam_role_policy_attachment" "ecs_execution_base" {
  role       = aws_iam_role.ecs_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role_policy" "ecs_execution_secrets" {
  name = "${local.name_prefix}-read-secrets"
  role = aws_iam_role.ecs_execution.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue"
        ]
        Resource = [
          aws_secretsmanager_secret.db_password.arn,
          aws_secretsmanager_secret.django_secret_key.arn,
          aws_secretsmanager_secret.github_app_private_key.arn,
          aws_secretsmanager_secret.vulnerablecode_api_key.arn,
        ]
      },
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = [for lg in aws_cloudwatch_log_group.services : "${lg.arn}:*"]
      }
    ]
  })
}

############################
# ECS Task Role — Daemon
# (S3 + SQS access for the daemon/crons)
############################

resource "aws_iam_role" "ecs_task_daemon" {
  name = "${local.name_prefix}-ecs-task-daemon"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "ecs-tasks.amazonaws.com"
      }
    }]
  })

  tags = merge(local.service_tags["daemon"], {
    Name = "${local.name_prefix}-ecs-task-daemon"
  })
}

resource "aws_iam_role_policy" "daemon_s3" {
  name = "${local.name_prefix}-s3-access"
  role = aws_iam_role.ecs_task_daemon.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:PutObject",
          "s3:GetObject",
          "s3:ListBucket",
          "s3:DeleteObject"
        ]
        Resource = [
          aws_s3_bucket.sbom.arn,
          "${aws_s3_bucket.sbom.arn}/*"
        ]
      },
      {
        Effect   = "Allow"
        Action   = "s3:GeneratePresignedUrl"
        Resource = "${aws_s3_bucket.sbom.arn}/*"
      }
    ]
  })
}

resource "aws_iam_role_policy" "daemon_sqs" {
  name = "${local.name_prefix}-sqs-access"
  role = aws_iam_role.ecs_task_daemon.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "sqs:ReceiveMessage",
        "sqs:DeleteMessage",
        "sqs:GetQueueUrl",
        "sqs:GetQueueAttributes"
      ]
      Resource = [
        aws_sqs_queue.builds.arn,
        aws_sqs_queue.builds_dlq.arn,
      ]
    }]
  })
}

resource "aws_iam_role_policy" "daemon_codeartifact" {
  count = var.codeartifact_domain != "" ? 1 : 0
  name  = "${local.name_prefix}-codeartifact-access"
  role  = aws_iam_role.ecs_task_daemon.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "codeartifact:GetAuthorizationToken",
          "codeartifact:GetRepositoryEndpoint",
          "codeartifact:ReadFromRepository"
        ]
        Resource = "arn:aws:codeartifact:${var.aws_region}:${var.codeartifact_owner}:domain/${var.codeartifact_domain}"
      },
      {
        Effect   = "Allow"
        Action   = "sts:GetServiceBearerToken"
        Resource = "*"
        Condition = {
          StringEquals = {
            "sts:AWSServiceName" = "codeartifact.amazonaws.com"
          }
        }
      }
    ]
  })
}

############################
# ECS Task Role — Web / ScanCode.io / PurlDB
# (no AWS service access needed)
############################

resource "aws_iam_role" "ecs_task_default" {
  name = "${local.name_prefix}-ecs-task-default"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "ecs-tasks.amazonaws.com"
      }
    }]
  })

  tags = merge(local.service_tags["cluster"], {
    Name = "${local.name_prefix}-ecs-task-default"
  })
}

resource "aws_iam_role_policy" "default_s3_read" {
  name = "${local.name_prefix}-s3-read"
  role = aws_iam_role.ecs_task_default.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "s3:GetObject",
        "s3:ListBucket"
      ]
      Resource = [
        aws_s3_bucket.sbom.arn,
        "${aws_s3_bucket.sbom.arn}/*"
      ]
    }]
  })
}

resource "aws_iam_role_policy" "default_sqs_send" {
  name = "${local.name_prefix}-sqs-send"
  role = aws_iam_role.ecs_task_default.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "sqs:GetQueueUrl",
        "sqs:SendMessage"
      ]
      Resource = aws_sqs_queue.builds.arn
    }]
  })
}
