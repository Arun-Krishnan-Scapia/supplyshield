############################
# GitHub Webhook → Lambda → SQS
# Triggers SBOM scans when dependency files change on push to default branch
############################

locals {
  webhook_function_name = "${local.name_prefix}-webhook-handler"
  lambda_source_dir     = "${path.module}/../lambda/webhook_handler"
}

############################
# Webhook Secret (for HMAC signature verification)
############################

resource "random_password" "webhook_secret" {
  length  = 40
  special = false
}

resource "aws_secretsmanager_secret" "webhook_secret" {
  name                    = "${local.name_prefix}/github-webhook-secret"
  description             = "GitHub App webhook HMAC secret for SupplyShield"
  recovery_window_in_days = 0

  tags = merge(local.service_tags["cluster"], {
    Name = "${local.name_prefix}-webhook-secret"
  })
}

resource "aws_secretsmanager_secret_version" "webhook_secret" {
  secret_id     = aws_secretsmanager_secret.webhook_secret.id
  secret_string = random_password.webhook_secret.result
}

############################
# Lambda Function
############################

data "archive_file" "webhook_lambda" {
  type        = "zip"
  source_dir  = local.lambda_source_dir
  output_path = "${path.module}/.build/webhook_handler.zip"
}

resource "aws_lambda_function" "webhook_handler" {
  function_name    = local.webhook_function_name
  filename         = data.archive_file.webhook_lambda.output_path
  source_code_hash = data.archive_file.webhook_lambda.output_base64sha256
  handler          = "index.handler"
  runtime          = "python3.12"
  architectures    = ["arm64"]
  memory_size      = 128
  timeout          = 30

  role = aws_iam_role.webhook_lambda.arn

  environment {
    variables = {
      SQS_QUEUE_URL      = aws_sqs_queue.builds.url
      WEBHOOK_SECRET_ARN = aws_secretsmanager_secret.webhook_secret.arn
      AWS_REGION_OVERRIDE = var.aws_region
    }
  }

  tags = merge(local.service_tags["cluster"], {
    Name = local.webhook_function_name
  })
}

############################
# IAM Role for Lambda
############################

resource "aws_iam_role" "webhook_lambda" {
  name = "${local.name_prefix}-webhook-lambda"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "lambda.amazonaws.com"
      }
    }]
  })

  tags = merge(local.service_tags["cluster"], {
    Name = "${local.name_prefix}-webhook-lambda"
  })
}

resource "aws_iam_role_policy" "webhook_lambda" {
  name = "${local.name_prefix}-webhook-lambda-policy"
  role = aws_iam_role.webhook_lambda.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "sqs:SendMessage",
          "sqs:GetQueueUrl"
        ]
        Resource = aws_sqs_queue.builds.arn
      },
      {
        Effect = "Allow"
        Action = "secretsmanager:GetSecretValue"
        Resource = aws_secretsmanager_secret.webhook_secret.arn
      },
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "${aws_cloudwatch_log_group.webhook_lambda.arn}:*"
      }
    ]
  })
}

############################
# CloudWatch Log Group
############################

resource "aws_cloudwatch_log_group" "webhook_lambda" {
  name              = "/aws/lambda/${local.webhook_function_name}"
  retention_in_days = 14

  tags = merge(local.service_tags["cluster"], {
    Name = "${local.webhook_function_name}-logs"
  })
}

############################
# API Gateway v2 (HTTP API)
############################

resource "aws_apigatewayv2_api" "webhook" {
  name          = "${local.name_prefix}-webhook"
  protocol_type = "HTTP"
  description   = "GitHub webhook receiver for SupplyShield SBOM scanning"

  tags = merge(local.service_tags["cluster"], {
    Name = "${local.name_prefix}-webhook-api"
  })
}

resource "aws_apigatewayv2_integration" "webhook_lambda" {
  api_id                 = aws_apigatewayv2_api.webhook.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.webhook_handler.invoke_arn
  integration_method     = "POST"
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "webhook_post" {
  api_id    = aws_apigatewayv2_api.webhook.id
  route_key = "POST /github/webhook"
  target    = "integrations/${aws_apigatewayv2_integration.webhook_lambda.id}"
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.webhook.id
  name        = "$default"
  auto_deploy = true

  tags = merge(local.service_tags["cluster"], {
    Name = "${local.name_prefix}-webhook-stage"
  })
}

resource "aws_lambda_permission" "apigw" {
  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.webhook_handler.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.webhook.execution_arn}/*/*"
}

############################
# Outputs
############################

output "webhook_url" {
  description = "GitHub App webhook URL — set this in the App settings"
  value       = "${aws_apigatewayv2_api.webhook.api_endpoint}/github/webhook"
}

output "webhook_secret" {
  description = "GitHub App webhook secret — set this in the App settings"
  value       = random_password.webhook_secret.result
  sensitive   = true
}
