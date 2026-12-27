locals {
  # Blank region => default region, blank key_name => instance ka naam (key pair root/KEY module me banti hai)
  with_region = {
    for k, v in var.ec2_instances : k => merge(v, {
      region   = coalesce(v.region, var.default_region)
      key_name = coalesce(v.key_name, k)
      # "" ya line na ho => koi userdata file nahi
      userdata_file = v.userdata_file == "" ? null : v.userdata_file
    })
  }

  # subnet_id, SG IDs aur data volumes resolve
  resolved = {
    for k, v in local.with_region : k => merge(v, {
      subnet_id          = var.network[k].subnet_id
      vpc_id             = var.network[k].vpc_id
      security_group_ids = var.network[k].security_group_ids

      # size khali/0 => entry skip. device khali => list position se (Linux xvdb.., Windows xvdf..)
      disks = [
        for i, d in(v.data_volumes == null ? [] : v.data_volumes) : {
          device     = d.device != null && d.device != "" ? d.device : "xvd${substr(v.os_type == "windows" ? "fghijklmnop" : "bcdefghijklmnop", i, 1)}"
          size       = tonumber(d.size)
          type       = d.type != null && d.type != "" ? d.type : (var.default_volume_type != "" ? var.default_volume_type : "gp3")
          iops       = d.iops == null || d.iops == "" ? null : tonumber(d.iops)
          throughput = d.throughput == null || d.throughput == "" ? null : tonumber(d.throughput)
        } if !contains(["", "0"], d.size == null ? "" : d.size)
      ]

      # null ya "" => AMI ka default
      root_volume_size = v.root_volume_size == null || v.root_volume_size == "" ? null : tonumber(v.root_volume_size)
      root_volume_type = v.root_volume_type == "" ? null : v.root_volume_type
    })
  }

  # Ek map entry = ek EC2. "-1" suffix rakha hai taaki pehle se bane resources replace na hon
  instances = {
    for name, v in local.resolved : "${name}-1" => merge(v, { base_name = name, index = 1 })
  }

  # Har instance ke har data volume ki ek entry: "<name>-1|xvdb"
  volumes = merge([
    for k, v in local.instances : {
      for d in v.disks : "${k}|${d.device}" => merge(d, {
        instance  = k
        base_name = v.base_name
        region    = v.region
        encrypted = v.ebs_encryption
        name      = "${v.tags.Name}-${v.index}"
      })
    }
  ]...)

  # Outputs ke liye: instance name => ["<name>-1", "<name>-2", ...]
  instance_keys = {
    for name, v in local.resolved : name => ["${name}-1"]
  }

  # Common tags ("Name" alag se lagta hai)
  common_tags = {
    for name, v in local.resolved : name => {
      "name"          = v.tags.name
      "project"       = v.tags.project
      "business unit" = v.tags.business_unit
      "environment"   = v.tags.environment
      "owner"         = v.tags.owner
      "application"   = v.tags.application
      "description"   = v.tags.description
    }
  }

  # IAM tag keys case-insensitive hote hain ("Name" aur "name" duplicate maane jate hain),
  # isliye IAM role/profile ke liye lowercase "name" tag hata dete hain (Name alag se lagta hai)
  iam_tags = {
    for name, t in local.common_tags : name => { for k, v in t : k => v if k != "name" }
  }
}

############################################################################
# IAM (global) - har instance name ka apna role + profile
############################################################################
resource "aws_iam_role" "role" {
  for_each = local.resolved

  name                  = "${each.key}-role"
  force_detach_policies = true

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })

  tags = merge(local.iam_tags[each.key], { Name = "${each.value.tags.Name}-role" })
}

# Default policy 1: AmazonSSMManagedInstanceCore
resource "aws_iam_role_policy_attachment" "ssm" {
  for_each   = aws_iam_role.role
  role       = each.value.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Default policy 2: CloudWatchAgentServerPolicy
resource "aws_iam_role_policy_attachment" "cloudwatch" {
  for_each   = aws_iam_role.role
  role       = each.value.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

# Optional extra policies (per instance, tfvars se)
resource "aws_iam_role_policy_attachment" "additional" {
  for_each = {
    for p in flatten([
      for name, v in local.resolved : [
        for arn in v.additional_policy_arns : { key = "${name}|${arn}", name = name, arn = arn }
      ]
    ]) : p.key => p
  }

  role       = aws_iam_role.role[each.value.name].name
  policy_arn = each.value.arn
}

resource "aws_iam_instance_profile" "profile" {
  for_each = local.resolved

  name = "${each.key}-profile"
  role = aws_iam_role.role[each.key].name

  tags = merge(local.iam_tags[each.key], { Name = "${each.value.tags.Name}-profile" })
}

############################################################################
# EC2
############################################################################
resource "aws_instance" "instance" {
  for_each = local.instances

  region                 = each.value.region
  ami                    = each.value.ami_id
  instance_type          = each.value.instance_type
  subnet_id              = each.value.subnet_id
  vpc_security_group_ids = each.value.security_group_ids
  key_name               = each.value.key_name
  iam_instance_profile   = aws_iam_instance_profile.profile[each.value.base_name].name
  monitoring             = true
  get_password_data      = (each.value.os_type == "windows" ? true : false)

  # Deletion protection toggle
  disable_api_termination = each.value.deletion_protection

  # CRLF hata duser_data_base64 = (
  each.value.userdata_file != null
  ? base64encode(
      replace(
        file("${path.module}/../userdata/${each.value.userdata_file}"),
        "\r",
        ""
      )
    )
  : null
)ete hain, warna Windows par edit ki hui .sh Linux me fail hoti hai
  

  root_block_device {
    encrypted   = each.value.ebs_encryption   # EBS encryption toggle
    volume_size = each.value.root_volume_size # null = AMI ka default
    volume_type = each.value.root_volume_type # null = AMI ka default
  }

  tags = merge(local.common_tags[each.value.base_name], {
    Name = "${each.value.tags.Name}-${each.value.index}"
  })

  lifecycle {
    # Prevents instance replacement on AMI change (optional, set to your liking)
    ignore_changes = [ami]

    precondition {
      condition     = var.network[each.value.base_name].subnet_id != null
      error_message = var.network[each.value.base_name].error
    }
  }

  depends_on = [
    aws_iam_role_policy_attachment.ssm,
    aws_iam_role_policy_attachment.cloudwatch,
    aws_iam_role_policy_attachment.additional
  ]
}

############################################################################
# Data volumes (har instance ke apne)
############################################################################
resource "aws_ebs_volume" "data" {
  for_each = local.volumes

  region            = each.value.region
  availability_zone = aws_instance.instance[each.value.instance].availability_zone
  size              = each.value.size
  type              = each.value.type
  iops              = each.value.iops
  throughput        = each.value.throughput
  encrypted         = each.value.encrypted

  tags = merge(local.common_tags[each.value.base_name], {
    Name = "${each.value.name}-${each.value.device}"
  })

  lifecycle {
    # Instance replace hone par data volume delete/recreate na ho
    ignore_changes = [availability_zone]
  }
}

resource "aws_volume_attachment" "data" {
  for_each = local.volumes

  region      = each.value.region
  device_name = each.value.device
  volume_id   = aws_ebs_volume.data[each.key].id
  instance_id = aws_instance.instance[each.value.instance].id

  stop_instance_before_detaching = true
}

############################################################################
# Elastic IP (enable_eip = true wale instances par)
############################################################################
resource "aws_eip" "eip" {
  for_each = { for k, v in local.instances : k => v if v.enable_eip }

  region   = each.value.region
  instance = aws_instance.instance[each.key].id
  domain   = "vpc"

  tags = merge(local.common_tags[each.value.base_name], {
    Name = "${each.value.tags.Name}-eip-${each.value.index}"
  })
}
