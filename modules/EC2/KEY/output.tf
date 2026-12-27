
# Sab outputs "<region>|<key name> => value" map me aate hain

output "key_pair_aws_id" {
  description = "The ID of the created key pairs"
  value       = { for k, v in aws_key_pair.EC2_keypair : k => v.key_pair_id }
}

output "key_pair_name" {
  description = "The name of the created key pairs"
  value       = { for k, v in aws_key_pair.EC2_keypair : k => v.key_name }
}

output "key_pair_region" {
  description = "Region of the created key pairs"
  value       = { for k, v in aws_key_pair.EC2_keypair : k => v.region }
}

output "public_key_used" {
  description = "Public key registered in each AWS key pair"
  value       = { for k, v in aws_key_pair.EC2_keypair : k => v.public_key }
}

output "private_key_ssm_parameter" {
  description = "SSM parameter name + region where each private key is stored"
  value = {
    for k, v in aws_ssm_parameter.private_key : k => {
      name   = v.name
      region = v.region
    }
  }
}
