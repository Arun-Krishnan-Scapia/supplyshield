provider "aws" {
  region = var.aws_region

  default_tags {
    tags = local.common_tags
  }
}

resource "random_password" "db_password" {
  length  = 32
  special = false
}

resource "random_password" "django_secret_key" {
  length  = 50
  special = true
}
