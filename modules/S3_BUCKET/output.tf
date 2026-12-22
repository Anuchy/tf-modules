# Sab outputs "bucket-key => value" map me aate hain

output "bucket_names" {
  description = "Created bucket names"
  value       = { for k, v in aws_s3_bucket.this : k => v.bucket }
}

output "bucket_arns" {
  description = "Bucket ARNs"
  value       = { for k, v in aws_s3_bucket.this : k => v.arn }
}

output "bucket_regions" {
  description = "Bucket regions"
  value       = { for k, v in var.buckets : k => v.region }
}

output "versioning_status" {
  description = "Versioning status of each bucket"
  value       = { for k, v in aws_s3_bucket_versioning.this : k => v.versioning_configuration[0].status }
}

output "lifecycle_ids" {
  description = "Lifecycle configuration IDs (sirf jahan rules hain)"
  value       = { for k, v in aws_s3_bucket_lifecycle_configuration.this : k => v.id }
}

output "website_endpoints" {
  description = "Website endpoints (sirf jahan website enabled hai)"
  value       = { for k, v in aws_s3_bucket_website_configuration.this : k => v.website_endpoint }
}

output "replication_role_arns" {
  description = "IAM role ARNs for replication"
  value       = { for k, v in aws_iam_role.replication : k => v.arn }
}

output "replication_policy_arns" {
  description = "IAM policy ARNs for replication"
  value       = { for k, v in aws_iam_policy.replication : k => v.arn }
}

output "replication_configuration_ids" {
  description = "Replication configuration IDs"
  value       = { for k, v in aws_s3_bucket_replication_configuration.this : k => v.id }
}