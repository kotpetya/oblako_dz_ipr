data "yandex_compute_image" "ubuntu" {
  family = "ubuntu-2404-lts"
}

locals {
  ssh_key = trimspace(file(pathexpand("~/.ssh/id_ed25519.pub")))
}

resource "yandex_vpc_network" "cloud_net" {
  name = "cloud-net"
}

resource "yandex_vpc_subnet" "cloud_subnet" {
  name           = "cloud-subnet"
  network_id     = yandex_vpc_network.cloud_net.id
  v4_cidr_blocks = ["192.168.1.0/24"]
}

resource "yandex_vpc_security_group" "balancer_security_group" {
  name       = "balancer-security-group"
  network_id = yandex_vpc_network.cloud_net.id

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
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "yandex_vpc_security_group" "testing_security_group" {
  name       = "testing-security-group"
  network_id = yandex_vpc_network.cloud_net.id

  ingress {
    protocol       = "TCP"
    port           = 443
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "yandex_vpc_security_group" "backend_security_group" {
  name       = "backend-security-group"
  network_id = yandex_vpc_network.cloud_net.id

  ingress {
    protocol          = "TCP"
    port              = 8080
    security_group_id = yandex_vpc_security_group.balancer_security_group.id
  }

  ingress {
    protocol          = "TCP"
    port              = 22
    security_group_id = yandex_vpc_security_group.testing_security_group.id
  }

  egress {
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "yandex_compute_instance" "backend" {
  count       = 2
  name        = "vm-${count.index + 1}"
  platform_id = "standard-v3"

  resources {
    cores         = 2
    memory        = 1
    core_fraction = 20
  }

  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.id
    }
  }

  network_interface {
    subnet_id          = yandex_vpc_subnet.cloud_subnet.id
    security_group_ids = [yandex_vpc_security_group.backend_security_group.id]
  }

  metadata = {
    user-data = templatefile("${path.module}/backend-init.yaml", {
      name    = "vm-${count.index + 1}"
      ssh_key = local.ssh_key
    })
  }
}

resource "yandex_compute_instance" "testing_vm" {
  name        = "testing-vm"
  platform_id = "standard-v3"

  resources {
    cores         = 2
    memory        = 1
    core_fraction = 20
  }

  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.id
      type     = "network-ssd"
    }
  }

  network_interface {
    subnet_id          = yandex_vpc_subnet.cloud_subnet.id
    nat                = true
    security_group_ids = [yandex_vpc_security_group.testing_security_group.id]
  }

  metadata = {
    user-data = <<-EOT
      #cloud-config
      users:
        - name: ubuntu
          sudo: "ALL=(ALL) NOPASSWD:ALL"
          ssh_authorized_keys:
            - ${local.ssh_key}
      write_files:
        - path: /etc/ssh/sshd_config.d/99-port.conf
          content: |
            Port 443
      runcmd:
        - systemctl daemon-reload
        - systemctl restart ssh.socket || systemctl restart ssh
    EOT
  }
}

resource "yandex_alb_target_group" "target_group" {
  name = "target-group"

  dynamic "target" {
    for_each = yandex_compute_instance.backend
    content {
      subnet_id  = yandex_vpc_subnet.cloud_subnet.id
      ip_address = target.value.network_interface[0].ip_address
    }
  }
}

resource "yandex_alb_backend_group" "backend_group" {
  name = "backend-group"

  http_backend {
    name             = "knock-knock"
    port             = 8080
    target_group_ids = [yandex_alb_target_group.target_group.id]

    healthcheck {
      timeout  = "1s"
      interval = "2s"
      http_healthcheck {
        path = "/"
      }
    }
  }
}

resource "yandex_alb_http_router" "router" {
  name = "router"
}

resource "yandex_alb_virtual_host" "virtual_host" {
  name           = "virtual-host"
  http_router_id = yandex_alb_http_router.router.id

  route {
    name = "all"
    http_route {
      http_route_action {
        backend_group_id = yandex_alb_backend_group.backend_group.id
      }
    }
  }
}

resource "yandex_alb_load_balancer" "balancer" {
  name               = "balancer"
  network_id         = yandex_vpc_network.cloud_net.id
  security_group_ids = [yandex_vpc_security_group.balancer_security_group.id]

  allocation_policy {
    location {
      zone_id   = yandex_vpc_subnet.cloud_subnet.zone
      subnet_id = yandex_vpc_subnet.cloud_subnet.id
    }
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
        http_router_id = yandex_alb_http_router.router.id
      }
    }
  }
}

output "balancer_ip" {
  value = yandex_alb_load_balancer.balancer.listener[0].endpoint[0].address[0].external_ipv4_address[0].address
}

output "backend_ips" {
  value = { for vm in yandex_compute_instance.backend : vm.name => vm.network_interface[0].ip_address }
}

output "testing_vm_ip" {
  value = yandex_compute_instance.testing_vm.network_interface[0].nat_ip_address
}
