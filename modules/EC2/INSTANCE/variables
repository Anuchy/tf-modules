variable "default_region" {
  description = "Default region (jab instance ka region blank ho)"
  type        = string
}

variable "ec2_instances" {
  description = "EC2 instances. Map key = instance name"
  type = map(object({
    region          = optional(string, "")
    key_name        = optional(string, "") # blank = instance ke naam se key pair banegi
    ami_id          = string
    instance_type   = string
    os_type         = string
    subnet          = optional(string, "") # index ("0"), Name tag ya subnet ID. Khali = error
    vpc_id          = optional(string, "") # khali = region ka eklauta VPC
    security_groups = list(string)
    userdata_file   = optional(string, null)

    deletion_protection    = optional(bool, false)
    enable_eip             = optional(bool, false)
    ebs_encryption         = optional(bool, true)
    additional_policy_arns = optional(list(string), [])

    root_volume_size = optional(string) # null ya "" = AMI ka default
    root_volume_type = optional(string) # null ya "" = AMI ka default
    data_volumes = optional(list(object({
      size       = optional(string) # GiB. null/""/0 = skip
      device     = optional(string) # khali = list order se (Linux xvdb.., Windows xvdf..)
      type       = optional(string) # khali = default_volume_type
      iops       = optional(string)
      throughput = optional(string)
    })), [])

    tags = object({
      Name          = string
      name          = string
      project       = string
      business_unit = string
      environment   = string
      owner         = string
      application   = string
      description   = string
    })
  }))

  validation {
    condition     = alltrue([for k, v in var.ec2_instances : trimspace(v.subnet) != ""])
    error_message = "subnet khali nahi ho sakta: index, subnet Name ya subnet ID do."
  }

  validation {
    condition     = alltrue([for k, v in var.ec2_instances : trimspace(v.vpc_id) == "" || can(regex("^vpc-[a-f0-9]+$", trimspace(v.vpc_id)))])
    error_message = "vpc_id khali ho ya vpc-0abc1234 jaisa ho."
  }

  validation {
    condition     = alltrue([for k, v in var.ec2_instances : contains(["linux", "windows"], v.os_type)])
    error_message = "os_type should only be 'linux' or 'windows'."
  }

  validation {
    condition     = alltrue([for k, v in var.ec2_instances : can(regex("^ami-[a-f0-9]+$", v.ami_id))])
    error_message = "ami_id must be in a valid format such as ami-0abk1234."
  }

  validation {
    condition     = alltrue([for k, v in var.ec2_instances : v.region == null || v.region == "" || can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]$", v.region))])
    error_message = "Instance region must be blank or a valid region such as ap-southeast-2."
  }

  validation {
    condition = alltrue(flatten([for v in var.ec2_instances : [
      for d in(v.data_volumes == null ? [] : v.data_volumes) :
      can(regex(v.os_type == "windows" ? "^xvd[f-p]$" : "^xvd[b-p]$", d.device)) if d.device != null && d.device != ""
    ]]))
    error_message = "device: Linux xvdb-xvdp, Windows xvdf-xvdp."
  }

  validation {
    condition = alltrue([for v in var.ec2_instances : length(distinct([
      for i, d in(v.data_volumes == null ? [] : v.data_volumes) :
      d.device != null && d.device != "" ? d.device : "xvd${substr(v.os_type == "windows" ? "fghijklmnop" : "bcdefghijklmnop", i, 1)}"
    ])) == length(v.data_volumes == null ? [] : v.data_volumes)])
    error_message = "Ek instance me device name repeat nahi ho sakta."
  }
}

variable "default_volume_type" {
  description = "Data volume ka default type"
  type        = string
  default     = "gp3"
}

variable "network" {
  description = "Har instance ka resolved network (map: instance name => object)"
  type = map(object({
    vpc_id             = string
    subnet_id          = string
    security_group_ids = list(string)
    error              = string
  }))

  validation {
    condition     = alltrue(flatten([for n in var.network : [for id in n.security_group_ids : can(regex("^sg-[a-f0-9]+$", id))]]))
    error_message = "Each security group ID must be in a valid format such as sg-0abk1234."
  }
}
