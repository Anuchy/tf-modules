data "aws_caller_identity" "current" {}

# Unique bucket name ke liye random suffix (jahan unique_suffix = true)
resource "random_id" "suffix" {
  for_each    = { for k, v in var.buckets : k => v if v.unique_suffix }
  byte_length = 4
}

locals {
  bucket_names = {
    for k, v in var.buckets : k => v.unique_suffix ? "${v.name}-${random_id.suffix[k].hex}" : v.name
  }

  common_tags = {
    for k, v in var.buckets : k => merge(v.extra_tags, {
      "name"          = v.tags.name
      "project"       = v.tags.project
      "business unit" = v.tags.business_unit
      "environment"   = v.tags.environment
      "owner"         = v.tags.owner
      "application"   = v.tags.application
      "description"   = v.tags.description
      "ManagedBy"     = "terraform"
    })
  }

  # Toggle ke hisaab se filtered maps
  acl_buckets       = { for k, v in var.buckets : k => v if v.acl != "" }
  enc_buckets       = { for k, v in var.buckets : k => v if v.encryption.enabled }
  lifecycle_buckets = { for k, v in var.buckets : k => v if v.lifecycle.enabled && length(v.lifecycle.rules) > 0 }
  cors_buckets      = { for k, v in var.buckets : k => v if v.cors.enabled && length(v.cors.rules) > 0 }
  policy_buckets    = { for k, v in var.buckets : k => v if v.policy != "" }
  logging_buckets   = { for k, v in var.buckets : k => v if v.logging.enabled }
  website_buckets   = { for k, v in var.buckets : k => v if v.website.enabled }
  repl_buckets      = { for k, v in var.buckets : k => v if v.replication.enabled }
 
  # Replication destination ARN: same tfvars ka bucket (dest_key) ya external bucket (dest_arn)
  repl_dest_arn = {
    for k, v in local.repl_buckets :
    k => v.replication.dest_key != "" ? aws_s3_bucket.this[v.replication.dest_key].arn : v.replication.dest_arn
  }
}

############################################################################
# BUCKET
resource "aws_s3_bucket" "this" {
  for_each = var.buckets

  region        = each.value.region
  bucket        = local.bucket_names[each.key]
  force_destroy = each.value.force_destroy

  tags = merge(local.common_tags[each.key], {
    Name = local.bucket_names[each.key]
  })
}

############################################################################
# OWNERSHIP + ACL (acl = "" -> ACLs disabled)
resource "aws_s3_bucket_ownership_controls" "this" {
  for_each = var.buckets

  region = each.value.region
  bucket = aws_s3_bucket.this[each.key].id

  rule {
    object_ownership = each.value.acl == "" ? "BucketOwnerEnforced" : "BucketOwnerPreferred"
  }
}

resource "aws_s3_bucket_acl" "this" {
  for_each = local.acl_buckets

  region = each.value.region
  bucket = aws_s3_bucket.this[each.key].id
  acl    = each.value.acl

  depends_on = [
    aws_s3_bucket_ownership_controls.this,
    aws_s3_bucket_public_access_block.this
  ]
}

############################################################################
# PUBLIC ACCESS BLOCK
resource "aws_s3_bucket_public_access_block" "this" {
  for_each = var.buckets

  region                  = each.value.region
  bucket                  = aws_s3_bucket.this[each.key].id
  block_public_acls       = each.value.public_access.block_acls
  block_public_policy     = each.value.public_access.block_policy
  ignore_public_acls      = each.value.public_access.ignore_acls
  restrict_public_buckets = each.value.public_access.restrict_buckets
}

############################################################################
# VERSIONING
resource "aws_s3_bucket_versioning" "this" {
  for_each = var.buckets

  region = each.value.region
  bucket = aws_s3_bucket.this[each.key].id

  versioning_configuration {
    status = each.value.versioning ? "Enabled" : "Suspended"
  }
}

############################################################################
# ENCRYPTION
resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  for_each = local.enc_buckets

  region = each.value.region
  bucket = aws_s3_bucket.this[each.key].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = each.value.encryption.type == "SSE-KMS" ? "aws:kms" : "AES256"
      kms_master_key_id = (each.value.encryption.type == "SSE-KMS" && each.value.encryption.kms_key_id != "") ? each.value.encryption.kms_key_id : null
    }
    bucket_key_enabled = each.value.encryption.type == "SSE-KMS"
  }
}

############################################################################
# LIFECYCLE (bucket-wide / folder / file - sab prefix se, ek list me)
resource "aws_s3_bucket_lifecycle_configuration" "this" {
  for_each = local.lifecycle_buckets

  region = each.value.region
  bucket = aws_s3_bucket.this[each.key].id

  dynamic "rule" {
    for_each = each.value.lifecycle.rules
    content {
      id     = rule.value.id
      status = rule.value.enabled ? "Enabled" : "Disabled"

      filter {
        prefix = rule.value.prefix
      }

      dynamic "transition" {
        for_each = (rule.value.transition_days > 0 && rule.value.storage_class != "") ? [1] : []
        content {
          days          = rule.value.transition_days
          storage_class = rule.value.storage_class
        }
      }

      dynamic "expiration" {
        for_each = rule.value.expire_days > 0 ? [1] : []
        content {
          days = rule.value.expire_days
        }
      }

      dynamic "noncurrent_version_expiration" {
        for_each = rule.value.noncurrent_expire_days > 0 ? [1] : []
        content {
          noncurrent_days = rule.value.noncurrent_expire_days
        }
      }

      dynamic "abort_incomplete_multipart_upload" {
        for_each = rule.value.abort_multipart_days > 0 ? [1] : []
        content {
          days_after_initiation = rule.value.abort_multipart_days
        }
      }
    }
  }

  depends_on = [aws_s3_bucket_versioning.this]
}

############################################################################
# CORS
resource "aws_s3_bucket_cors_configuration" "this" {
  for_each = local.cors_buckets

  region = each.value.region
  bucket = aws_s3_bucket.this[each.key].id

  dynamic "cors_rule" {
    for_each = each.value.cors.rules
    content {
      allowed_methods = cors_rule.value.methods
      allowed_origins = cors_rule.value.origins
      allowed_headers = cors_rule.value.headers
      expose_headers  = cors_rule.value.expose
      max_age_seconds = cors_rule.value.max_age
    }
  }
}

############################################################################
# BUCKET POLICY  (JSON me __BUCKET_ARN__ likhoge to asli bucket ARN se replace ho jayega)
resource "aws_s3_bucket_policy" "this" {
  for_each = local.policy_buckets

  region = each.value.region
  bucket = aws_s3_bucket.this[each.key].id
  policy = replace(each.value.policy, "__BUCKET_ARN__", aws_s3_bucket.this[each.key].arn)

  depends_on = [aws_s3_bucket_public_access_block.this]
}

############################################################################
# ACCESS LOGGING (target = isi tfvars ka bucket key YA existing bucket ka naam)
resource "aws_s3_bucket_logging" "this" {
  for_each = local.logging_buckets

  region        = each.value.region
  bucket        = aws_s3_bucket.this[each.key].id
  target_bucket = try(aws_s3_bucket.this[each.value.logging.target].id, each.value.logging.target)
  target_prefix = each.value.logging.prefix != "" ? each.value.logging.prefix : "${local.bucket_names[each.key]}/"

  # Log bucket ki delivery policy pehle apply ho jaye
  depends_on = [aws_s3_bucket_policy.this]
}

############################################################################
# STATIC WEBSITE
resource "aws_s3_bucket_website_configuration" "this" {
  for_each = local.website_buckets

  region = each.value.region
  bucket = aws_s3_bucket.this[each.key].id

  index_document {
    suffix = each.value.website.index
  }

  dynamic "error_document" {
    for_each = each.value.website.error != "" ? [1] : []
    content {
      key = each.value.website.error
    }
  }
}

############################################################################
# REPLICATION - IAM (har source bucket ke liye alag role/policy)
resource "aws_iam_role" "replication" {
  for_each = local.repl_buckets

  name = substr("s3-repl-role-${each.key}", 0, 64)

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "s3.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = {
        ArnLike = { "aws:SourceArn" = aws_s3_bucket.this[each.key].arn }
      }
    }]
  })

  tags = local.common_tags[each.key]
}

resource "aws_iam_policy" "replication" {
  for_each = local.repl_buckets

  name = substr("s3-repl-policy-${each.key}", 0, 128)

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:GetReplicationConfiguration", "s3:ListBucket"]
        Resource = [aws_s3_bucket.this[each.key].arn]
      },
      {
        Effect = "Allow"
        Action = [
          "s3:GetObjectVersion",
          "s3:GetObjectVersionAcl",
          "s3:GetObjectVersionForReplication",
          "s3:GetObjectVersionTagging"
        ]
        Resource = ["${aws_s3_bucket.this[each.key].arn}/*"]
      },
      {
        Effect = "Allow"
        Action = [
          "s3:ReplicateObject",
          "s3:ReplicateDelete",
          "s3:ReplicateTags",
          "s3:ObjectOwnerOverrideToBucketOwner"
        ]
        Resource = ["${local.repl_dest_arn[each.key]}/*"]
      }
    ]
  })

  tags = local.common_tags[each.key]
}

resource "aws_iam_role_policy_attachment" "replication" {
  for_each = local.repl_buckets

  role       = aws_iam_role.replication[each.key].name
  policy_arn = aws_iam_policy.replication[each.key].arn
}

############################################################################
# REPLICATION CONFIGURATION
resource "aws_s3_bucket_replication_configuration" "this" {
  for_each = local.repl_buckets

  region = each.value.region
  bucket = aws_s3_bucket.this[each.key].id
  role   = aws_iam_role.replication[each.key].arn

  rule {
    id       = "replication-${each.key}"
    status   = "Enabled"
    priority = 1

    filter {
      prefix = ""
    }

    delete_marker_replication {
      status = "Enabled"
    }

    destination {
      bucket        = local.repl_dest_arn[each.key]
      storage_class = each.value.replication.storage_class
      account       = each.value.replication.dest_account_id != "" ? each.value.replication.dest_account_id : data.aws_caller_identity.current.account_id

      # Sirf cross-account (dest_account_id diya ho) me
      dynamic "access_control_translation" {
        for_each = each.value.replication.dest_account_id != "" ? [1] : []
        content {
          owner = "Destination"
        }
      }
    }
  }

  depends_on = [
    aws_s3_bucket_versioning.this,
    aws_iam_role_policy_attachment.replication
  ]
}