# OpenTofu ignores required_version in a .tf file.
language {
  compatible_with {
    opentofu = "1.13.14"
  }
}

terraform {
  required_providers {
    grafana = {
      source  = "grafana/grafana"
      version = "5.3.0"
    }
  }

  # Cloudflare R2. The endpoint and credentials come from the environment, and
  # the skip_* settings turn off AWS features R2 does not have.
  backend "s3" {
    bucket                      = "homeserver"
    key                         = "opentofu/grafana-cloud.tfstate"
    region                      = "auto"
    use_lockfile                = true
    use_path_style              = true
    skip_credentials_validation = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_s3_checksum            = true
  }

  encryption {
    key_provider "pbkdf2" "passphrase" {
      passphrase = var.state_passphrase
    }

    method "aes_gcm" "default" {
      keys = key_provider.pbkdf2.passphrase
    }

    state {
      method   = method.aes_gcm.default
      enforced = true
    }

    plan {
      method   = method.aes_gcm.default
      enforced = true
    }
  }
}

variable "irm_username" {
  description = "Grafana username of the person IRM notifies."
  type        = string
  sensitive   = true
}

variable "state_passphrase" {
  description = "Passphrase that encrypts the state and plan files."
  type        = string
  sensitive   = true
}

# Reads GRAFANA_ONCALL_ACCESS_TOKEN and GRAFANA_ONCALL_URL.
provider "grafana" {}
