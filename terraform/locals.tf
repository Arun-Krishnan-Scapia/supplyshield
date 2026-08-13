locals {
  name_prefix = "${var.project_name}-${var.environment}"

  common_tags = {
    CostCenter  = "security"
    Group       = "security"
    Pod         = "security"
    Environment = var.environment
    Project     = var.project_name
    ManagedBy   = "terraform"
  }

  # Per-service tags — only keys NOT in provider default_tags.
  # common_tags are applied automatically via the provider's default_tags block,
  # so resource-level tags must not duplicate them (breaks tag-on-create for
  # services like S3 where SCPs enforce tags at creation time).
  service_tags = {
    web        = { ServiceName = "${var.project_name}-web" }
    daemon     = { ServiceName = "${var.project_name}-daemon" }
    scancodeio = { ServiceName = "${var.project_name}-scancodeio" }
    purldb     = { ServiceName = "${var.project_name}-purldb" }
    crons      = { ServiceName = "${var.project_name}-crons" }
    database   = { ServiceName = "${var.project_name}-database" }
    queue      = { ServiceName = "${var.project_name}-queue" }
    storage    = { ServiceName = "${var.project_name}-storage" }
    network    = { ServiceName = "${var.project_name}-network" }
    cluster    = { ServiceName = "${var.project_name}-cluster" }
  }

  # Service discovery namespace
  service_namespace = "${var.project_name}.local"

  # Internal service URLs (via Cloud Map)
  scancodeio_url = "http://scancodeio.${local.service_namespace}:8000"
  purldb_url     = "http://purldb.${local.service_namespace}:8000"
  purldb_api_url = "http://purldb.${local.service_namespace}:8000/api"
  web_url        = "http://web.${local.service_namespace}:5000"

  # JAVA_HOME mapping for the daemon container
  java_home_json = jsonencode({
    "1.8"  = "/root/.sdkman/candidates/java/8.0.412-amzn"
    "8"    = "/root/.sdkman/candidates/java/8.0.412-amzn"
    "1.11" = "/root/.sdkman/candidates/java/11.0.23-amzn"
    "11"   = "/root/.sdkman/candidates/java/11.0.23-amzn"
    "1.17" = "/root/.sdkman/candidates/java/17.0.11-amzn"
    "17"   = "/root/.sdkman/candidates/java/17.0.11-amzn"
    "1.19" = "/root/.sdkman/candidates/java/19.0.2-zulu"
    "19"   = "/root/.sdkman/candidates/java/19.0.2-zulu"
    "1.21" = "/root/.sdkman/candidates/java/21.0.2-amzn"
    "21"   = "/root/.sdkman/candidates/java/21.0.2-amzn"
  })

  # Cron jobs configuration
  cron_jobs_json = jsonencode({
    populate_actionable_purl_versions = {
      command  = "libinv --debug populate-actionable-purl-versions"
      timeout  = 1400
      interval = 172800
    }
    update_latest_version_tag = {
      command  = "libinv update-latest-version-tag"
      timeout  = 600
      interval = 172800
    }
    scan_versions_in_use = {
      command  = "libinv --debug scan-versions-in-use"
      timeout  = 3600
      interval = 172800
    }
    scan_latest_versions = {
      command  = "libinv --debug scan-latest-versions"
      timeout  = 3600
      interval = 172800
    }
    populate_next_safe_versions = {
      command  = "libinv --debug populate-next-safe-versions"
      timeout  = 1400
      interval = 172800
    }
    epss_update = {
      command  = "libinv --debug epss-update --all-actionable-cves"
      timeout  = 3600
      interval = 86400
    }
    calculate_package_epss = {
      command  = "libinv --debug calculate-package-epss"
      timeout  = 3600
      interval = 86400
    }
  })
}
