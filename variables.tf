variable "do_token" {
  description = "DigitalOcean API token"
  type        = string
  sensitive   = true
}

variable "ssh_key_name" {
  description = "Name of the SSH key stored in your DigitalOcean account (Settings > Security > SSH Keys)"
  type        = string
}

variable "region" {
  description = "DigitalOcean region slug"
  type        = string
  default     = "sfo3"
}

# No default: callers must choose the CIDR explicitly so SSH is never opened to the internet by accident
variable "allowed_ssh_cidr" {
  description = "CIDR allowed to SSH into the droplet"
  type        = string

  validation {
    condition     = can(cidrhost(var.allowed_ssh_cidr, 0))
    error_message = "allowed_ssh_cidr must be a valid CIDR block, e.g. 203.0.113.7/32."
  }
}

# Generated fresh per session by create-droplet.sh and pinned client-side before the
# first connection, so the SSH host key is never trusted on first use
variable "host_key_private" {
  description = "OpenSSH ed25519 private host key for the droplet"
  type        = string
  sensitive   = true
}

variable "host_key_public" {
  description = "OpenSSH ed25519 public host key matching host_key_private"
  type        = string

  validation {
    condition     = startswith(var.host_key_public, "ssh-ed25519 ")
    error_message = "host_key_public must be an ssh-ed25519 public key."
  }
}
