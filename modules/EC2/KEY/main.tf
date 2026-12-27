resource "tls_private_key" "key" {
  for_each = var.ec2_keys

  algorithm = "RSA"
  rsa_bits  = each.value.rsa_bits
}

resource "aws_key_pair" "EC2_keypair" {
  for_each = var.ec2_keys

  region     = each.value.region
  key_name   = each.value.key_name
  public_key = tls_private_key.key[each.key].public_key_openssh

  lifecycle {
    prevent_destroy = false
  }

  tags = {
    Name = each.value.key_name
  }
}

resource "aws_ssm_parameter" "private_key" {
  for_each = var.ec2_keys

  region      = each.value.region
  name        = coalesce(each.value.ssm_parameter_name, "/ec2/keys/${each.value.key_name}/private-key")
  description = "Private key (.pem) of EC2 key pair ${each.value.key_name}"
  type        = "SecureString"
  tier        = "Intelligent-Tiering"
  key_id      = each.value.kms_key_id != "" ? each.value.kms_key_id : null
  value       = tls_private_key.key[each.key].private_key_pem

  tags = {
    Name = each.value.key_name
  }
}
