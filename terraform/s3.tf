############################
# S3 Bucket — SBOM storage
############################

resource "aws_s3_bucket" "sbom" {
  bucket = "${local.name_prefix}-sbom-storage"

  tags = merge(local.service_tags["storage"], {
    Name = "${local.name_prefix}-sbom-storage"
  })
}

resource "aws_s3_bucket_versioning" "sbom" {
  bucket = aws_s3_bucket.sbom.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "sbom" {
  bucket = aws_s3_bucket.sbom.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "aws:kms"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "sbom" {
  bucket = aws_s3_bucket.sbom.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "sbom" {
  bucket = aws_s3_bucket.sbom.id

  rule {
    id     = "expire-old-sboms"
    status = "Enabled"

    filter {}

    transition {
      days          = 90
      storage_class = "STANDARD_IA"
    }

    transition {
      days          = 365
      storage_class = "GLACIER"
    }

    expiration {
      days = 730
    }
  }
}
