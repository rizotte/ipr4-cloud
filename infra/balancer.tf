# A separate subnet for the ALB keeps the application port private.
resource "yandex_vpc_subnet" "alb" {
  count          = local.extra
  name           = "ipr4-alb"
  zone           = var.zone
  network_id     = yandex_vpc_network.lab.id
  v4_cidr_blocks = ["10.44.1.0/27"]
}

resource "yandex_vpc_security_group" "edge" {
  count      = local.extra
  name       = "ipr4-alb"
  network_id = yandex_vpc_network.lab.id
  ingress {
    protocol       = "TCP"
    port           = 80
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    protocol          = "TCP"
    port              = 30080
    predefined_target = "loadbalancer_healthchecks"
  }
  egress {
    protocol       = "TCP"
    port           = 8080
    v4_cidr_blocks = [for ip in values(local.web) : "${ip}/32"]
  }
}

resource "yandex_vpc_security_group" "web" {
  count      = local.extra
  name       = "ipr4-private-web"
  network_id = yandex_vpc_network.lab.id
  ingress {
    protocol       = "TCP"
    port           = 8080
    v4_cidr_blocks = yandex_vpc_subnet.alb[0].v4_cidr_blocks
  }
  ingress {
    protocol       = "TCP"
    port           = 22
    v4_cidr_blocks = ["${local.probe_ip}/32"]
  }
}

resource "yandex_compute_instance" "web" {
  for_each    = local.web
  name        = "ipr4-${each.key}"
  hostname    = "ipr4-${each.key}"
  zone        = var.zone
  platform_id = "standard-v3"
  resources {
    cores         = 2
    core_fraction = 20
    memory        = 2
  }
  boot_disk {
    auto_delete = true
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.id
      size     = 10
      type     = "network-hdd"
    }
  }
  network_interface {
    subnet_id          = yandex_vpc_subnet.vm.id
    ip_address         = each.value
    nat                = false
    security_group_ids = [yandex_vpc_security_group.web[0].id]
  }
  metadata = {
    ssh-keys = "ubuntu:${trimspace(var.public_key)}"
    user-data = join("\n", ["#cloud-config", yamlencode({
      users = [local.ssh_user]
      write_files = [
        { path = "/opt/ipr4/web.py", permissions = "0644", content = file("${path.module}/web.py") },
        { path = "/etc/systemd/system/ipr4.service", permissions = "0644", content = file("${path.module}/web.service") }
      ]
      runcmd = ["systemctl daemon-reload", "systemctl enable --now ipr4.service"]
    })])
  }
}

resource "yandex_alb_target_group" "web" {
  count = local.extra
  name  = "ipr4-targets"
  dynamic "target" {
    for_each = yandex_compute_instance.web
    content {
      subnet_id  = yandex_vpc_subnet.vm.id
      ip_address = target.value.network_interface[0].ip_address
    }
  }
}

resource "yandex_alb_backend_group" "web" {
  count = local.extra
  name  = "ipr4-http"
  http_backend {
    name             = "ipr4-web"
    port             = 8080
    weight           = 1
    target_group_ids = [yandex_alb_target_group.web[0].id]
    load_balancing_config {
      mode            = "ROUND_ROBIN"
      panic_threshold = 0
    }
    healthcheck {
      interval            = "5s"
      timeout             = "2s"
      healthy_threshold   = 2
      unhealthy_threshold = 2
      http_healthcheck {
        path = "/health"
      }
    }
  }
}

resource "yandex_alb_http_router" "router" {
  count = local.extra
  name  = "ipr4-router"
}

resource "yandex_alb_virtual_host" "http" {
  count          = local.extra
  name           = "ipr4-host"
  http_router_id = yandex_alb_http_router.router[0].id
  authority      = ["*"]
  route {
    name = "ipr4-root"
    http_route {
      http_route_action {
        backend_group_id = yandex_alb_backend_group.web[0].id
        timeout          = "5s"
      }
    }
  }
}

resource "yandex_alb_load_balancer" "edge" {
  count              = local.extra
  name               = "ipr4-edge"
  network_id         = yandex_vpc_network.lab.id
  security_group_ids = [yandex_vpc_security_group.edge[0].id]
  allocation_policy {
    location {
      zone_id   = var.zone
      subnet_id = yandex_vpc_subnet.alb[0].id
    }
  }
  auto_scale_policy {
    min_zone_size = 2
    max_size      = 2
  }
  listener {
    name = "http"
    endpoint {
      address {
        external_ipv4_address {}
      }
      ports = [80]
    }
    http {
      handler {
        http_router_id = yandex_alb_http_router.router[0].id
      }
    }
  }
  depends_on = [yandex_alb_virtual_host.http]
}

output "backend_ips" {
  value = { for k, vm in yandex_compute_instance.web : k => vm.network_interface[0].ip_address }
}

output "alb_ip" {
  value = var.level >= 8 ? yandex_alb_load_balancer.edge[0].listener[0].endpoint[0].address[0].external_ipv4_address[0].address : null
}
