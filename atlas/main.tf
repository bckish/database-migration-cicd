terraform {
  required_version = ">= 1.7.0"
  required_providers {
    mongodbatlas = {
      source  = "mongodb/mongodbatlas"
      version = "= 2.22.0"
    }
  }
}

provider "mongodbatlas" {}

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
