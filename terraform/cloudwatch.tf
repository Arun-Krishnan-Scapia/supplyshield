############################
# CloudWatch Log Groups
############################

resource "aws_cloudwatch_log_group" "services" {
  for_each = toset(["daemon", "web", "scancodeio", "purldb", "crons", "migrate"])

  name              = "/ecs/${local.name_prefix}/${each.value}"
  retention_in_days = 30

  tags = merge(
    lookup(local.service_tags, each.value, { ServiceName = "${var.project_name}-${each.value}" }),
    { Name = "${local.name_prefix}-${each.value}-logs" }
  )
}
