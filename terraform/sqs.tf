############################
# SQS Queue — CI/CD build messages
############################

resource "aws_sqs_queue" "builds" {
  name = "${local.name_prefix}-builds"

  visibility_timeout_seconds = 900
  message_retention_seconds  = 1209600 # 14 days
  receive_wait_time_seconds  = 20      # Long polling (matches daemon's poll config)
  max_message_size           = 262144  # 256 KB

  tags = merge(local.service_tags["queue"], {
    Name = "${local.name_prefix}-builds"
  })
}

############################
# Dead Letter Queue
############################

resource "aws_sqs_queue" "builds_dlq" {
  name = "${local.name_prefix}-builds-dlq"

  message_retention_seconds = 1209600 # 14 days

  tags = merge(local.service_tags["queue"], {
    Name = "${local.name_prefix}-builds-dlq"
  })
}

resource "aws_sqs_queue_redrive_policy" "builds" {
  queue_url = aws_sqs_queue.builds.id

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.builds_dlq.arn
    maxReceiveCount     = 3
  })
}

resource "aws_sqs_queue_redrive_allow_policy" "builds_dlq" {
  queue_url = aws_sqs_queue.builds_dlq.id

  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.builds.arn]
  })
}
