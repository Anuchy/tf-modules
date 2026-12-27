variable "ec2_keys" {
  description = "Key pairs (Terraform generate karta hai). Root instances se banata hai. Map key = <region>|<key name>"
  type = map(object({
    key_name           = string
    region             = string                 # root me resolve ho chuka (blank = default region)
    rsa_bits           = optional(number, 4096) # 2048 | 4096
    ssm_parameter_name = optional(string, "")   # blank = /ec2/keys/<key-name>/private-key
    kms_key_id         = optional(string, "")   # blank = AWS managed key (alias/aws/ssm)
  }))

  validation {
    condition     = alltrue([for k, v in var.ec2_keys : can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]$", v.region))])
    error_message = "Key region must be a valid region such as ap-southeast-2."
  }

  validation {
    condition     = alltrue([for k, v in var.ec2_keys : contains([2048, 4096], v.rsa_bits)])
    error_message = "rsa_bits must be 2048 or 4096."
  }

  validation {
    condition     = alltrue([for k, v in var.ec2_keys : v.ssm_parameter_name == "" || can(regex("^/[A-Za-z0-9_./-]+$", v.ssm_parameter_name))])
    error_message = "ssm_parameter_name must be blank or start with / (e.g. /ec2/keys/my-key/private-key)."
  }
}
