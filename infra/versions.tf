terraform {
  required_version = ">= 1.8.0, < 2.0.0"
  required_providers {
    yandex = {
      source  = "yandex-cloud/yandex"
      version = "= 0.266.0"
    }
  }
}

provider "yandex" {
  zone = var.zone
}

variable "zone" {
  type    = string
  default = "ru-central1-a"
}

variable "probe_zone" {
  type    = string
  default = "ru-central1-d"
}

variable "admin_cidr" {
  type        = string
  description = "Public IPv4 of the SSH client, in /32 notation"
  validation {
    condition     = can(cidrnetmask(var.admin_cidr)) && endswith(var.admin_cidr, "/32")
    error_message = "Use a single trusted IPv4 address with /32."
  }
}

variable "public_key" {
  type        = string
  description = "OpenSSH public key, never the private key"
  validation {
    condition     = can(regex("^ssh-(ed25519|rsa) [A-Za-z0-9+/=]+( |$)", trimspace(var.public_key)))
    error_message = "Expected an OpenSSH public key."
  }
}

variable "level" {
  type    = number
  default = 6
  validation {
    condition     = contains([6, 8], var.level)
    error_message = "Select 6 or 8."
  }
}
