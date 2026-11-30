mock_provider "mongodbatlas" {
  override_during = plan
  mock_resource "mongodbatlas_privatelink_endpoint" {
    defaults = {
      endpoint_service_name = "com.amazonaws.vpce.eu-central-1.vpce-svc-00000000000000001"
      private_link_id       = "000000000000000000000002"
    }
  }
}
mock_provider "aws" {
  override_during = plan
  mock_resource "aws_vpc_endpoint" {
    defaults = { id = "vpce-00000000000000001" }
  }
  mock_resource "aws_security_group" {
    defaults = { id = "sg-00000000000000002" }
  }
}

run "disabled_by_default" {
  command = plan
  assert {
    condition     = output.controls == null && length(mongodbatlas_advanced_cluster.checkout) == 0 && length(mongodbatlas_project.checkout) == 0
    error_message = "No Atlas project or cluster may be created by default."
  }
  assert {
    condition     = output.endpoint_controls == null && length(aws_vpc_endpoint.checkout) == 0 && length(mongodbatlas_privatelink_endpoint_service.checkout) == 0
    error_message = "No interface endpoint or association may exist by default."
  }
}

run "private_endpoint_and_scoped_iam" {
  command = plan
  variables {
    enable_atlas    = true
    org_id          = "000000000000000000000001"
    client_role_arn = "arn:aws:iam::123456789012:role/synthetic-checkout"
    endpoint_network = {
      vpc_id                   = "vpc-00000000000000001"
      subnet_ids               = ["subnet-00000000000000001", "subnet-00000000000000002"]
      client_security_group_id = "sg-00000000000000001"
    }
  }
  assert {
    condition     = output.controls.cluster_name == "checkout-qa" && output.controls.members == 3 && output.controls.backup && output.controls.point_in_time && output.controls.termination_protected
    error_message = "Require bounded replicated cluster, backup and deletion controls."
  }
  assert {
    condition     = output.controls.endpoint == "AWS" && output.controls.auth == "ROLE" && output.controls.auth_database == "$external" && output.controls.database == "checkout" && output.controls.scope == "CLUSTER"
    error_message = "Require private endpoint design and scoped IAM database user."
  }
  assert {
    condition     = output.endpoint_controls.type == "Interface" && !output.endpoint_controls.private_dns_enabled && output.endpoint_controls.subnet_ids == var.endpoint_network.subnet_ids && output.endpoint_controls.linked
    error_message = "AWS interface endpoint must link the Atlas service in both private subnet inputs."
  }
  assert {
    condition     = output.endpoint_controls.source_security_group_id == var.endpoint_network.client_security_group_id && output.endpoint_controls.from_port == 1024 && output.endpoint_controls.to_port == 65535
    error_message = "Only the approved application security group may reach dynamic Atlas endpoint ports."
  }
  assert {
    condition     = aws_vpc_endpoint.checkout[0].service_name == mongodbatlas_privatelink_endpoint.checkout[0].endpoint_service_name && mongodbatlas_privatelink_endpoint_service.checkout[0].private_link_id == mongodbatlas_privatelink_endpoint.checkout[0].private_link_id
    error_message = "The endpoint association must reference the actual modeled Atlas private link."
  }
}

run "reject_missing_network" {
  command = plan
  variables {
    enable_atlas    = true
    org_id          = "000000000000000000000001"
    client_role_arn = "arn:aws:iam::123456789012:role/synthetic-checkout"
  }
  expect_failures = [mongodbatlas_privatelink_endpoint.checkout[0]]
}

run "reject_single_subnet" {
  command = plan
  variables {
    endpoint_network = {
      vpc_id                   = "vpc-00000000000000001"
      subnet_ids               = ["subnet-00000000000000001"]
      client_security_group_id = "sg-00000000000000001"
    }
  }
  expect_failures = [var.endpoint_network]
}

run "reject_invalid_environment" {
  command = plan
  variables { environment = "invalid" }
  expect_failures = [var.environment]
}
