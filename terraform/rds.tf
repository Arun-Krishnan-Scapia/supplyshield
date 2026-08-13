############################
# RDS Subnet Group (using existing private subnets)
############################

resource "aws_db_subnet_group" "main" {
  name       = "${local.name_prefix}-db-subnet"
  subnet_ids = var.private_subnet_ids

  tags = merge(local.service_tags["database"], {
    Name = "${local.name_prefix}-db-subnet"
  })
}

############################
# RDS PostgreSQL Instance
############################

resource "aws_db_instance" "main" {
  identifier = "${local.name_prefix}-postgres"

  engine         = "postgres"
  engine_version = "15"
  instance_class = var.db_instance_class

  db_name  = var.db_name
  username = var.db_username
  password = random_password.db_password.result

  allocated_storage     = var.db_allocated_storage
  max_allocated_storage = var.db_max_allocated_storage
  storage_type          = "gp3"
  storage_encrypted     = true

  multi_az               = var.db_multi_az
  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.rds.id]

  backup_retention_period = 7
  backup_window           = "03:00-04:00"
  maintenance_window      = "sun:04:00-sun:05:00"

  deletion_protection       = true
  skip_final_snapshot       = false
  final_snapshot_identifier = "${local.name_prefix}-final-snapshot"

  parameter_group_name = aws_db_parameter_group.main.name

  tags = merge(local.service_tags["database"], {
    Name = "${local.name_prefix}-postgres"
  })

  lifecycle {
    ignore_changes = [password, engine_version]
  }
}

############################
# RDS Parameter Group
############################

resource "aws_db_parameter_group" "main" {
  name_prefix = "${local.name_prefix}-pg15-"
  family      = "postgres15"

  parameter {
    name  = "log_min_duration_statement"
    value = "1000"
  }

  parameter {
    name  = "shared_preload_libraries"
    value = "pg_stat_statements"
  }

  tags = merge(local.service_tags["database"], {
    Name = "${local.name_prefix}-pg15-params"
  })

  lifecycle {
    create_before_destroy = true
  }
}
