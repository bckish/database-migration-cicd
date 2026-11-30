mock_provider "mongodbatlas" {}

run "disabled_by_default" {
  command = plan
  assert {
    condition     = output.controls == null && length(mongodbatlas_advanced_cluster.checkout) == 0 && length(mongodbatlas_project.checkout) == 0
    error_message = "No Atlas project or cluster may be created by default."
  }
}

run "private_endpoint_and_scoped_iam" {
  command = plan
  variables {
    enable_atlas    = true
    org_id          = "000000000000000000000001"
    client_role_arn = "arn:aws:iam::123456789012:role/synthetic-checkout"
  }
  assert {
    condition     = output.controls.cluster_name == "checkout-qa" && output.controls.members == 3 && output.controls.backup && output.controls.point_in_time && output.controls.termination_protected
    error_message = "Require bounded replicated cluster, backup and deletion controls."
  }
  assert {
    condition     = output.controls.endpoint == "AWS" && output.controls.auth == "ROLE" && output.controls.auth_database == "$external" && output.controls.database == "checkout" && output.controls.scope == "CLUSTER"
    error_message = "Require private endpoint design and scoped IAM database user."
  }
}

run "reject_invalid_environment" {
  command = plan
  variables { environment = "invalid" }
  expect_failures = [var.environment]
}
