mock_provider "yandex" {}

variables {
  admin_cidr = "192.0.2.1/32"
  public_key = "ssh-ed25519 QUJDREVGRw== test-only"
}

run "single_vm" {
  command = plan
  variables { level = 6 }
  assert {
    condition     = length(yandex_compute_instance.web) == 0 && length(yandex_alb_load_balancer.edge) == 0 && yandex_compute_instance.probe.network_interface[0].nat
    error_message = "Level 6 must have only the probe VM."
  }
  assert {
    condition     = one(yandex_vpc_security_group.probe.ingress).port == 22 && one(one(yandex_vpc_security_group.probe.ingress).v4_cidr_blocks) == var.admin_cidr
    error_message = "SSH must be restricted to the specified client."
  }
}

run "private_backends" {
  # Resolve computed security-group fields using only the mock provider.
  command = apply
  variables { level = 8 }
  assert {
    condition     = length(yandex_compute_instance.web) == 2 && alltrue([for vm in yandex_compute_instance.web : !vm.network_interface[0].nat && vm.boot_disk[0].auto_delete && vm.resources[0].core_fraction == 20])
    error_message = "Expected two private 20% VMs with automatic disk cleanup."
  }
  assert {
    condition     = length(yandex_alb_target_group.web[0].target) == 2 && one(one(yandex_alb_backend_group.web[0].http_backend).healthcheck).http_healthcheck[0].path == "/health"
    error_message = "Both backends and the HTTP health check are required."
  }
  assert {
    condition     = length(yandex_vpc_security_group.web[0].ingress) == 2 && alltrue([for rule in yandex_vpc_security_group.web[0].ingress : (rule.port == 8080 && one(rule.v4_cidr_blocks) == "10.44.1.0/27") || (rule.port == 22 && one(rule.v4_cidr_blocks) == "10.44.2.10/32")])
    error_message = "Only the ALB subnet may reach the service and only the probe may connect over SSH."
  }
  assert {
    condition     = yandex_alb_load_balancer.edge[0].auto_scale_policy[0].max_size == 2
    error_message = "The ALB should be limited to two units."
  }
}

run "reject_open_ssh" {
  command = plan
  variables { admin_cidr = "0.0.0.0/0" }
  expect_failures = [var.admin_cidr]
}
