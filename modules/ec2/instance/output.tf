output "instance_ids" {
  description = "The IDs of the instances (map: instance name => list)"
  value = {
    for name, ks in local.instance_keys : name => [for k in ks : aws_instance.instance[k].id]
  }
}

output "instance_public_ips" {
  description = "Public IPs - EIP if enabled, otherwise auto-assigned public IP"
  value = {
    for name, ks in local.instance_keys : name => [
      for k in ks : try(aws_eip.eip[k].public_ip, aws_instance.instance[k].public_ip)
    ]
  }
}

output "instance_eips" {
  description = "Elastic IPs (empty list if enable_eip = false)"
  value = {
    for name, ks in local.instance_keys : name => [
      for k in ks : aws_eip.eip[k].public_ip if contains(keys(aws_eip.eip), k)
    ]
  }
}

output "instance_private_ips" {
  description = "Private IP addresses of instances"
  value = {
    for name, ks in local.instance_keys : name => [for k in ks : aws_instance.instance[k].private_ip]
  }
}

output "instance_regions" {
  description = "Region of each instance"
  value       = { for name, v in local.resolved : name => v.region }
}

output "iam_role_names" {
  description = "IAM role created per instance name"
  value       = { for name, r in aws_iam_role.role : name => r.name }
}

output "windows_password" {
  description = "Windows Administrator password (encrypted)"
  value = {
    for name, ks in local.instance_keys : name => [for k in ks : aws_instance.instance[k].password_data]
  }
  sensitive = true
}

output "data_volume_ids" {
  description = "Data volume IDs (\"<instance>|<device>\" => id)"
  value       = { for k, v in aws_ebs_volume.data : k => v.id }
}
output "instance_network" {
  description = "Har instance ka VPC aur subnet"
  value       = { for name, v in local.resolved : name => { vpc_id = v.vpc_id, subnet_id = v.subnet_id } }
}
