terraform {
  required_version = ">= 1.7.0"
  required_providers {
    mongodbatlas = {
      source  = "mongodb/mongodbatlas"
      version = "= 2.22.0"
    }
    aws = {
      source  = "hashicorp/aws"
      version = "= 5.100.0"
    }
  }
}

provider "mongodbatlas" {}
provider "aws" { region = "eu-central-1" }

variable "enable_atlas" {
  type    = bool
  default = false
}
variable "org_id" {
  type    = string
  default = null
  validation {
    condition     = var.org_id == null ? true : can(regex("^[0-9a-f]{24}$", var.org_id))
    error_message = "Provide an approved Atlas organization ID when enabled."
  }
}
variable "client_role_arn" {
  type    = string
  default = null
  validation {
    condition     = var.client_role_arn == null ? true : can(regex("^arn:aws:iam::[0-9]{12}:role/[A-Za-z0-9+=,.@_/-]+$", var.client_role_arn))
    error_message = "Provide an approved workload IAM role ARN when enabled."
  }
}
variable "environment" {
  type    = string
  default = "qa"
  validation {
    condition     = contains(["dev", "qa", "prod"], var.environment)
    error_message = "Use dev, qa or prod."
  }
}

variable "endpoint_network" {
  description = "Existing private VPC, two endpoint subnet IDs in distinct AZs and approved application security group."
  type = object({
    vpc_id                   = string
    subnet_ids               = set(string)
    client_security_group_id = string
  })
  default = null
  validation {
    condition = var.endpoint_network == null ? true : (
      can(regex("^vpc-[0-9a-f]{17}$", var.endpoint_network.vpc_id)) &&
      length(var.endpoint_network.subnet_ids) == 2 &&
      alltrue([for id in var.endpoint_network.subnet_ids : can(regex("^subnet-[0-9a-f]{17}$", id))]) &&
      can(regex("^sg-[0-9a-f]{17}$", var.endpoint_network.client_security_group_id))
    )
    error_message = "Provide valid VPC, two distinct endpoint subnets and one client security group ID."
  }
}

resource "mongodbatlas_project" "checkout" {
  count  = var.enable_atlas ? 1 : 0
  org_id = var.org_id
  name   = "portfolio-checkout-${var.environment}"
  lifecycle {
    precondition {
      condition     = var.org_id != null
      error_message = "An approved Atlas organization is required."
    }
  }
}

resource "mongodbatlas_advanced_cluster" "checkout" {
  count                          = var.enable_atlas ? 1 : 0
  project_id                     = mongodbatlas_project.checkout[0].id
  name                           = "checkout-${var.environment}"
  cluster_type                   = "REPLICASET"
  mongo_db_major_version         = "8.0"
  backup_enabled                 = true
  pit_enabled                    = true
  termination_protection_enabled = true
  replication_specs = [{
    region_configs = [{
      provider_name = "AWS"
      region_name   = "EU_CENTRAL_1"
      priority      = 7
      electable_specs = {
        instance_size = "M10"
        node_count    = 3
      }
      auto_scaling = { compute_enabled = false, disk_gb_enabled = false }
    }]
  }]
}

resource "mongodbatlas_privatelink_endpoint" "checkout" {
  count         = var.enable_atlas ? 1 : 0
  project_id    = mongodbatlas_project.checkout[0].id
  provider_name = "AWS"
  region        = "EU_CENTRAL_1"
  lifecycle {
    precondition {
      condition     = var.endpoint_network != null
      error_message = "An approved private endpoint network is required when enabling Atlas."
    }
  }
}

resource "aws_security_group" "endpoint" {
  count       = var.enable_atlas && var.endpoint_network != null ? 1 : 0
  name        = "portfolio-checkout-${var.environment}-atlas-endpoint"
  description = "Atlas PrivateLink ingress from the approved application security group"
  vpc_id      = var.endpoint_network.vpc_id
}

resource "aws_vpc_security_group_ingress_rule" "endpoint" {
  count                        = var.enable_atlas && var.endpoint_network != null ? 1 : 0
  security_group_id            = aws_security_group.endpoint[0].id
  referenced_security_group_id = var.endpoint_network.client_security_group_id
  ip_protocol                  = "tcp"
  from_port                    = 1024
  to_port                      = 65535
}

resource "aws_vpc_endpoint" "checkout" {
  count               = var.enable_atlas && var.endpoint_network != null ? 1 : 0
  vpc_id              = var.endpoint_network.vpc_id
  service_name        = mongodbatlas_privatelink_endpoint.checkout[0].endpoint_service_name
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = false
  subnet_ids          = var.endpoint_network.subnet_ids
  security_group_ids  = [aws_security_group.endpoint[0].id]
  depends_on          = [aws_vpc_security_group_ingress_rule.endpoint]
}

resource "mongodbatlas_privatelink_endpoint_service" "checkout" {
  count               = var.enable_atlas && var.endpoint_network != null ? 1 : 0
  project_id          = mongodbatlas_privatelink_endpoint.checkout[0].project_id
  private_link_id     = mongodbatlas_privatelink_endpoint.checkout[0].private_link_id
  endpoint_service_id = aws_vpc_endpoint.checkout[0].id
  provider_name       = "AWS"
}

resource "mongodbatlas_database_user" "checkout" {
  count              = var.enable_atlas ? 1 : 0
  project_id         = mongodbatlas_project.checkout[0].id
  username           = var.client_role_arn
  auth_database_name = "$external"
  aws_iam_type       = "ROLE"
  roles {
    role_name     = "readWrite"
    database_name = "checkout"
  }
  scopes {
    name = mongodbatlas_advanced_cluster.checkout[0].name
    type = "CLUSTER"
  }
  lifecycle {
    precondition {
      condition     = var.client_role_arn != null
      error_message = "An approved workload IAM role is required."
    }
  }
}

output "controls" {
  value = var.enable_atlas ? {
    cluster_name          = mongodbatlas_advanced_cluster.checkout[0].name
    backup                = mongodbatlas_advanced_cluster.checkout[0].backup_enabled
    point_in_time         = mongodbatlas_advanced_cluster.checkout[0].pit_enabled
    termination_protected = mongodbatlas_advanced_cluster.checkout[0].termination_protection_enabled
    members               = mongodbatlas_advanced_cluster.checkout[0].replication_specs[0].region_configs[0].electable_specs.node_count
    endpoint              = mongodbatlas_privatelink_endpoint.checkout[0].provider_name
    auth                  = mongodbatlas_database_user.checkout[0].aws_iam_type
    auth_database         = mongodbatlas_database_user.checkout[0].auth_database_name
    database              = one(mongodbatlas_database_user.checkout[0].roles).database_name
    scope                 = one(mongodbatlas_database_user.checkout[0].scopes).type
  } : null
  sensitive = true
}

output "endpoint_controls" {
  value = var.enable_atlas && var.endpoint_network != null ? {
    type                     = aws_vpc_endpoint.checkout[0].vpc_endpoint_type
    private_dns_enabled      = aws_vpc_endpoint.checkout[0].private_dns_enabled
    subnet_ids               = aws_vpc_endpoint.checkout[0].subnet_ids
    source_security_group_id = aws_vpc_security_group_ingress_rule.endpoint[0].referenced_security_group_id
    from_port                = aws_vpc_security_group_ingress_rule.endpoint[0].from_port
    to_port                  = aws_vpc_security_group_ingress_rule.endpoint[0].to_port
    linked                   = mongodbatlas_privatelink_endpoint_service.checkout[0].endpoint_service_id == aws_vpc_endpoint.checkout[0].id
  } : null
}
