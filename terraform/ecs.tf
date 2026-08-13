############################
# ECS Cluster
############################

resource "aws_ecs_cluster" "main" {
  name = "${local.name_prefix}-cluster"

  setting {
    name  = "containerInsights"
    value = "enabled"
  }

  tags = merge(local.service_tags["cluster"], {
    Name = "${local.name_prefix}-cluster"
  })
}

resource "aws_ecs_cluster_capacity_providers" "main" {
  cluster_name = aws_ecs_cluster.main.name

  capacity_providers = ["FARGATE", "FARGATE_SPOT"]

  default_capacity_provider_strategy {
    capacity_provider = "FARGATE"
    weight            = 1
  }
}

############################
# Cloud Map — Service Discovery
############################

resource "aws_service_discovery_private_dns_namespace" "main" {
  name = local.service_namespace
  vpc  = var.vpc_id

  tags = merge(local.service_tags["cluster"], {
    Name = "${local.name_prefix}-service-discovery"
  })
}

resource "aws_service_discovery_service" "scancodeio" {
  name = "scancodeio"

  dns_config {
    namespace_id = aws_service_discovery_private_dns_namespace.main.id

    dns_records {
      ttl  = 10
      type = "A"
    }

    routing_policy = "MULTIVALUE"
  }

  health_check_custom_config {
    failure_threshold = 1
  }

  tags = local.service_tags["scancodeio"]
}

resource "aws_service_discovery_service" "purldb" {
  name = "purldb"

  dns_config {
    namespace_id = aws_service_discovery_private_dns_namespace.main.id

    dns_records {
      ttl  = 10
      type = "A"
    }

    routing_policy = "MULTIVALUE"
  }

  health_check_custom_config {
    failure_threshold = 1
  }

  tags = local.service_tags["purldb"]
}

resource "aws_service_discovery_service" "web" {
  name = "web"

  dns_config {
    namespace_id = aws_service_discovery_private_dns_namespace.main.id

    dns_records {
      ttl  = 10
      type = "A"
    }

    routing_policy = "MULTIVALUE"
  }

  health_check_custom_config {
    failure_threshold = 1
  }

  tags = local.service_tags["web"]
}

############################
# Shared environment variables
############################

locals {
  db_env = [
    { name = "DB_HOSTNAME", value = aws_db_instance.main.address },
    { name = "DB_USERNAME", value = var.db_username },
    { name = "DB_NAME", value = var.db_name },
    { name = "SCANCODEIO_DB_HOST", value = aws_db_instance.main.address },
    { name = "SCANCODEIO_DB_NAME", value = var.db_name },
    { name = "SCANCODEIO_DB_USER", value = var.db_username },
    { name = "PACKAGEDB_DB_HOST", value = aws_db_instance.main.address },
    { name = "PACKAGEDB_DB_NAME", value = "packagedb" },
    { name = "PACKAGEDB_DB_USER", value = var.db_username },
  ]

  db_secrets = [
    {
      name      = "DB_PASSWORD"
      valueFrom = aws_secretsmanager_secret.db_password.arn
    },
    {
      name      = "SCANCODEIO_DB_PASSWORD"
      valueFrom = aws_secretsmanager_secret.db_password.arn
    },
    {
      name      = "PACKAGEDB_DB_PASSWORD"
      valueFrom = aws_secretsmanager_secret.db_password.arn
    },
  ]
}

############################
# Task Definition — ScanCode.io Migration (one-off)
############################

resource "aws_ecs_task_definition" "scancode_migrate" {
  family                   = "${local.name_prefix}-scancode-migrate"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 512
  memory                   = 1024
  execution_role_arn       = aws_iam_role.ecs_execution.arn
  task_role_arn            = aws_iam_role.ecs_task_default.arn
  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name      = "migrate"
    image     = "${aws_ecr_repository.services["scancodeio"].repository_url}:latest"
    essential = true
    command   = ["sh", "-c", "./manage.py migrate"]

    environment = concat(local.db_env, [
      { name = "ALLOWED_HOSTS", value = var.allowed_hosts },
      { name = "SCANCODEIO_PIPELINES_DIRS", value = "/opt/scancodeio/scanpipe/custom_pipelines" },
    ])

    secrets = concat(local.db_secrets, [
      { name = "SECRET_KEY", valueFrom = aws_secretsmanager_secret.django_secret_key.arn },
    ])

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.services["migrate"].name
        "awslogs-region"        = var.aws_region
        "awslogs-stream-prefix" = "migrate"
      }
    }
  }])

  tags = local.service_tags["scancodeio"]
}

############################
# Task Definition — ScanCode.io
############################

resource "aws_ecs_task_definition" "scancodeio" {
  family                   = "${local.name_prefix}-scancodeio"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.scancodeio_cpu
  memory                   = var.scancodeio_memory
  execution_role_arn       = aws_iam_role.ecs_execution.arn
  task_role_arn            = aws_iam_role.ecs_task_default.arn
  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name      = "scancodeio"
    image     = "${aws_ecr_repository.services["scancodeio"].repository_url}:latest"
    essential = true
    command = [
      "sh", "-c",
      "./manage.py collectstatic --no-input --verbosity 0 --clear && gunicorn scancodeio.wsgi:application --bind :8000 --timeout 3600 --workers ${var.scancodeio_workers}"
    ]

    portMappings = [{ containerPort = 8000, protocol = "tcp" }]

    environment = concat(local.db_env, [
      { name = "ALLOWED_HOSTS", value = var.allowed_hosts },
      { name = "VULNERABLECODE_URL", value = "https://public.vulnerablecode.io/" },
      { name = "SCANCODEIO_PIPELINES_DIRS", value = "/opt/scancodeio/scanpipe/custom_pipelines" },
      { name = "SUPPLYSHIELD_BASE", value = local.web_url },
    ])

    secrets = concat(local.db_secrets, [
      { name = "SECRET_KEY", valueFrom = aws_secretsmanager_secret.django_secret_key.arn },
      { name = "VULNERABLECODE_API_KEY", valueFrom = aws_secretsmanager_secret.vulnerablecode_api_key.arn },
    ])

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.services["scancodeio"].name
        "awslogs-region"        = var.aws_region
        "awslogs-stream-prefix" = "scancodeio"
      }
    }
  }])

  tags = local.service_tags["scancodeio"]
}

############################
# Task Definition — Daemon
############################

resource "aws_ecs_task_definition" "daemon" {
  family                   = "${local.name_prefix}-daemon"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.daemon_cpu
  memory                   = var.daemon_memory
  execution_role_arn       = aws_iam_role.ecs_execution.arn
  task_role_arn            = aws_iam_role.ecs_task_daemon.arn
  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  ephemeral_storage {
    size_in_gib = var.daemon_ephemeral_storage
  }

  container_definitions = jsonencode([{
    name      = "daemon"
    image     = "${aws_ecr_repository.services["daemon"].repository_url}:latest"
    essential = true
    command   = ["make", "run"]

    portMappings = [{ containerPort = 8000, protocol = "tcp" }]

    environment = concat(local.db_env, [
      { name = "AWS_DEFAULT_REGION", value = var.aws_region },
      { name = "S3_BUCKET_NAME", value = aws_s3_bucket.sbom.id },
      { name = "SQS_QUEUE_NAME", value = aws_sqs_queue.builds.name },
      { name = "SCANCODEIO_URL", value = local.scancodeio_url },
      { name = "PURLDB_URL", value = local.purldb_url },
      { name = "PURLDB_API_URL", value = local.purldb_api_url },
      { name = "SUPPLYSHIELD_BASE", value = local.web_url },
      { name = "GIT_PROVIDER", value = "github" },
      { name = "GIT_ORG", value = var.github_org },
      { name = "GITHUB_APP_APP_ID", value = var.github_app_id },
      { name = "GITHUB_APP_INSTALLATION_ID", value = var.github_app_installation_id },
      { name = "JAVA_HOME", value = local.java_home_json },
      { name = "GO_PRIVATE", value = var.go_private },
      { name = "GONOSUMCHECK", value = var.go_private },
      { name = "GONOSUMDB", value = var.go_private },
      { name = "EXCLUDED_REPOS", value = var.excluded_repos },
      { name = "HOME_DIR", value = "/root" },
      { name = "VULNERABLECODE_URL", value = "https://public.vulnerablecode.io/" },
      { name = "JIRA_URL", value = var.jira_url },
      { name = "JIRA_USER", value = var.jira_user },
      { name = "SLACK_URL", value = var.slack_webhook_url },
      { name = "PRIORITY_SQS_QUEUE_NAME", value = var.priority_sqs_queue_name },
      { name = "FETCH_LICENSE", value = var.fetch_license },
      { name = "CODEARTIFACT_DOMAIN", value = var.codeartifact_domain },
      { name = "CODEARTIFACT_OWNER", value = var.codeartifact_owner },
    ])

    secrets = concat(local.db_secrets, [
      { name = "GITHUB_APP_PRIVATE_KEY", valueFrom = aws_secretsmanager_secret.github_app_private_key.arn },
    ])

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.services["daemon"].name
        "awslogs-region"        = var.aws_region
        "awslogs-stream-prefix" = "daemon"
      }
    }
  }])

  tags = local.service_tags["daemon"]
}

############################
# Task Definition — Web
############################

resource "aws_ecs_task_definition" "web" {
  family                   = "${local.name_prefix}-web"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.web_cpu
  memory                   = var.web_memory
  execution_role_arn       = aws_iam_role.ecs_execution.arn
  task_role_arn            = aws_iam_role.ecs_task_default.arn
  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name      = "web"
    image     = "${aws_ecr_repository.services["web"].repository_url}:latest"
    essential = true
    command   = ["bash", "-c", "sh init.sh && make runserver"]

    portMappings = [{ containerPort = 5000, protocol = "tcp" }]

    environment = concat(local.db_env, [
      { name = "SCANCODEIO_URL", value = local.scancodeio_url },
      { name = "PURLDB_URL", value = local.purldb_url },
      { name = "PURLDB_API_URL", value = local.purldb_api_url },
      { name = "SUPPLYSHIELD_BASE", value = local.web_url },
      { name = "S3_BUCKET_NAME", value = aws_s3_bucket.sbom.id },
      { name = "SQS_QUEUE_NAME", value = aws_sqs_queue.builds.name },
      { name = "AWS_DEFAULT_REGION", value = var.aws_region },
      { name = "GIT_ORG", value = var.github_org },
      { name = "GITHUB_APP_APP_ID", value = var.github_app_id },
      { name = "GITHUB_APP_INSTALLATION_ID", value = var.github_app_installation_id },
      { name = "GOOGLE_CLIENT_ID", value = var.google_client_id },
      { name = "GOOGLE_CLIENT_SECRET", value = var.google_client_secret },
      { name = "SSO_ALLOWED_DOMAINS", value = var.sso_allowed_domains },
      { name = "PRIORITY_SQS_QUEUE_NAME", value = var.priority_sqs_queue_name },
      { name = "PRIORITY_QUEUE_MESSAGE_TEMPLATE", value = var.priority_queue_message_template },
    ])

    secrets = concat(local.db_secrets, [
      { name = "GITHUB_APP_PRIVATE_KEY", valueFrom = aws_secretsmanager_secret.github_app_private_key.arn },
      { name = "FLASK_SECRET_KEY", valueFrom = aws_secretsmanager_secret.django_secret_key.arn },
    ])

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.services["web"].name
        "awslogs-region"        = var.aws_region
        "awslogs-stream-prefix" = "web"
      }
    }
  }])

  tags = local.service_tags["web"]
}

############################
# Task Definition — Crons
############################

resource "aws_ecs_task_definition" "crons" {
  family                   = "${local.name_prefix}-crons"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.crons_cpu
  memory                   = var.crons_memory
  execution_role_arn       = aws_iam_role.ecs_execution.arn
  task_role_arn            = aws_iam_role.ecs_task_daemon.arn
  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name      = "crons"
    image     = "${aws_ecr_repository.services["crons"].repository_url}:latest"
    essential = true
    command   = ["make", "crons"]

    environment = concat(local.db_env, [
      { name = "JOBS", value = local.cron_jobs_json },
      { name = "SCANCODEIO_URL", value = local.scancodeio_url },
      { name = "PURLDB_URL", value = local.purldb_url },
      { name = "PURLDB_API_URL", value = local.purldb_api_url },
      { name = "VULNERABLECODE_URL", value = "https://public.vulnerablecode.io/" },
    ])

    secrets = local.db_secrets

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.services["crons"].name
        "awslogs-region"        = var.aws_region
        "awslogs-stream-prefix" = "crons"
      }
    }
  }])

  tags = local.service_tags["crons"]
}

############################
# Task Definition — PurlDB
############################

resource "aws_ecs_task_definition" "purldb" {
  family                   = "${local.name_prefix}-purldb"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.purldb_cpu
  memory                   = var.purldb_memory
  execution_role_arn       = aws_iam_role.ecs_execution.arn
  task_role_arn            = aws_iam_role.ecs_task_default.arn
  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name      = "purldb"
    image     = "${aws_ecr_repository.services["purldb"].repository_url}:latest"
    essential = true
    command = [
      "bash", "-c",
      "python manage_purldb.py migrate && python manage_purldb.py collectstatic --no-input --verbosity 0 --clear && gunicorn purldb_project.wsgi:application --bind :8000 --timeout 600 --workers ${var.purldb_workers}"
    ]

    portMappings = [{ containerPort = 8000, protocol = "tcp" }]

    environment = concat(local.db_env, [
      { name = "ALLOWED_HOSTS", value = var.allowed_hosts },
    ])

    secrets = concat(local.db_secrets, [
      { name = "SECRET_KEY", valueFrom = aws_secretsmanager_secret.django_secret_key.arn },
    ])

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.services["purldb"].name
        "awslogs-region"        = var.aws_region
        "awslogs-stream-prefix" = "purldb"
      }
    }
  }])

  tags = local.service_tags["purldb"]
}

############################
# ECS Services
############################

resource "aws_ecs_service" "scancodeio" {
  name            = "scancodeio"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.scancodeio.arn
  desired_count   = 1

  capacity_provider_strategy {
    capacity_provider = "FARGATE_SPOT"
    weight            = 1
  }

  network_configuration {
    subnets         = var.private_subnet_ids
    security_groups = [aws_security_group.ecs_tasks.id]
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.scancodeio.arn
    container_name   = "scancodeio"
    container_port   = 8000
  }

  service_registries {
    registry_arn = aws_service_discovery_service.scancodeio.arn
  }

  tags = local.service_tags["scancodeio"]
}

resource "aws_ecs_service" "daemon" {
  name            = "daemon"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.daemon.arn
  desired_count   = 1

  capacity_provider_strategy {
    capacity_provider = "FARGATE_SPOT"
    weight            = 1
  }

  network_configuration {
    subnets         = var.private_subnet_ids
    security_groups = [aws_security_group.ecs_tasks.id]
  }

  tags = local.service_tags["daemon"]
}

resource "aws_ecs_service" "web" {
  name            = "web"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.web.arn
  desired_count   = 1
  launch_type     = "FARGATE"

  network_configuration {
    subnets         = var.private_subnet_ids
    security_groups = [aws_security_group.ecs_tasks.id]
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.web.arn
    container_name   = "web"
    container_port   = 5000
  }

  service_registries {
    registry_arn = aws_service_discovery_service.web.arn
  }

  tags = local.service_tags["web"]
}

resource "aws_ecs_service" "crons" {
  name            = "crons"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.crons.arn
  desired_count   = 1

  capacity_provider_strategy {
    capacity_provider = "FARGATE_SPOT"
    weight            = 1
  }

  network_configuration {
    subnets         = var.private_subnet_ids
    security_groups = [aws_security_group.ecs_tasks.id]
  }

  tags = local.service_tags["crons"]
}

resource "aws_ecs_service" "purldb" {
  name            = "purldb"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.purldb.arn
  desired_count   = 1

  capacity_provider_strategy {
    capacity_provider = "FARGATE_SPOT"
    weight            = 1
  }

  network_configuration {
    subnets         = var.private_subnet_ids
    security_groups = [aws_security_group.ecs_tasks.id]
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.purldb.arn
    container_name   = "purldb"
    container_port   = 8000
  }

  service_registries {
    registry_arn = aws_service_discovery_service.purldb.arn
  }

  tags = local.service_tags["purldb"]
}
