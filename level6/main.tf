# Образ Ubuntu 24.04 — берём последнюю версию из семейства
data "yandex_compute_image" "ubuntu" {
  family = "ubuntu-2404-lts"
}

# Своя виртуальная сеть
resource "yandex_vpc_network" "net" {
  name = "tom-york"
}

# Подсеть внутри сети
resource "yandex_vpc_subnet" "ok_computer" {
  name           = "paranoid-android"
  zone           = "ru-central1-a"
  network_id     = yandex_vpc_network.net.id
  v4_cidr_blocks = ["192.168.1.0/24"]
}

# Группа безопасности: входящий только SSH (22 и запасной 443), исходящий любой
resource "yandex_vpc_security_group" "the_bends" {
  name       = "my-iron-lung"
  network_id = yandex_vpc_network.net.id

  ingress {
    description    = "SSH"
    protocol       = "TCP"
    port           = 22
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description    = "SSH on 443 (22 blocked by ISP)"
    protocol       = "TCP"
    port           = 443
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description    = "all outgoing"
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

# Небольшая Linux-ВМ в нашей подсети
resource "yandex_compute_instance" "ohhh_linux" {
  name        = "kot-petya"
  hostname    = "sabaton"
  platform_id = "standard-v3"
  zone        = "ru-central1-a"

  resources {
    cores         = 2
    memory        = 1
    core_fraction = 20
  }

  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.id
      size     = 10
      type     = "network-hdd"
    }
  }

  network_interface {
    subnet_id          = yandex_vpc_subnet.ok_computer.id
    nat                = true
    security_group_ids = [yandex_vpc_security_group.the_bends.id]
  }

  # cloud-init: пользователь ubuntu с моим ключом + SSH дополнительно на порту 443
  metadata = {
    user-data = <<-EOT
      #cloud-config
      users:
        - name: ubuntu
          groups: sudo
          shell: /bin/bash
          sudo: "ALL=(ALL) NOPASSWD:ALL"
          ssh_authorized_keys:
            - ${trimspace(file(pathexpand("~/.ssh/id_ed25519.pub")))}
      write_files:
        - path: /etc/ssh/sshd_config.d/99-extra-port.conf
          content: |
            Port 22
            Port 443
      runcmd:
        - systemctl daemon-reload
        - systemctl restart ssh.socket || systemctl restart ssh
    EOT
  }
}

# Что вывести после apply — пригодится для отчёта
output "subnet_cidr" {
  value = yandex_vpc_subnet.ok_computer.v4_cidr_blocks[0]
}

output "vm_internal_ip" {
  value = yandex_compute_instance.ohhh_linux.network_interface[0].ip_address
}

output "vm_external_ip" {
  value = yandex_compute_instance.ohhh_linux.network_interface[0].nat_ip_address
}
