locals {
  ssh_user = {
    name                = "ubuntu"
    shell               = "/bin/bash"
    sudo                = "ALL=(ALL) NOPASSWD:ALL"
    ssh_authorized_keys = [trimspace(var.public_key)]
  }
  web      = var.level >= 8 ? { "web-1" = "10.44.0.11", "web-2" = "10.44.0.12" } : {}
  extra    = var.level >= 8 ? 1 : 0
  probe_ip = "10.44.2.10"
}

data "yandex_compute_image" "ubuntu" {
  family = "ubuntu-2404-lts"
}

resource "yandex_vpc_network" "lab" {
  name = "ipr4-network"
}

resource "yandex_vpc_subnet" "vm" {
  name           = "ipr4-vm"
  network_id     = yandex_vpc_network.lab.id
  zone           = var.zone
  v4_cidr_blocks = ["10.44.0.0/24"]
}

resource "yandex_vpc_subnet" "probe" {
  name           = "ipr4-probe"
  network_id     = yandex_vpc_network.lab.id
  zone           = var.probe_zone
  v4_cidr_blocks = ["10.44.2.0/28"]
}

resource "yandex_vpc_security_group" "probe" {
  name       = "ipr4-probe"
  network_id = yandex_vpc_network.lab.id
  ingress {
    protocol       = "TCP"
    port           = 22
    v4_cidr_blocks = [var.admin_cidr]
  }
  # Allow the outbound test. The backend must enforce the inbound restriction.
  dynamic "egress" {
    for_each = yandex_alb_load_balancer.edge
    content {
      protocol       = "TCP"
      port           = 80
      v4_cidr_blocks = ["${egress.value.listener[0].endpoint[0].address[0].external_ipv4_address[0].address}/32"]
    }
  }
  dynamic "egress" {
    for_each = var.level >= 8 ? [22, 8080] : []
    content {
      protocol       = "TCP"
      port           = egress.value
      v4_cidr_blocks = yandex_vpc_subnet.vm.v4_cidr_blocks
    }
  }
}

resource "yandex_compute_instance" "probe" {
  name        = "ipr4-probe"
  hostname    = "ipr4-probe"
  platform_id = "standard-v3"
  zone        = var.probe_zone
  resources {
    cores         = 2
    core_fraction = 20
    memory        = 2
  }
  boot_disk {
    auto_delete = true
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.id
      type     = "network-hdd"
      size     = 10
    }
  }
  network_interface {
    subnet_id          = yandex_vpc_subnet.probe.id
    ip_address         = local.probe_ip
    nat                = true
    security_group_ids = [yandex_vpc_security_group.probe.id]
  }
  metadata = {
    ssh-keys  = "ubuntu:${trimspace(var.public_key)}"
    user-data = join("\n", ["#cloud-config", yamlencode({ users = [local.ssh_user] })])
  }
}

output "probe_public_ip" {
  value = yandex_compute_instance.probe.network_interface[0].nat_ip_address
}
output "subnet" {
  value = yandex_vpc_subnet.probe.v4_cidr_blocks
}
output "probe_private_ip" {
  value = yandex_compute_instance.probe.network_interface[0].ip_address
}
