# Fetch the Debian 13 image to use as the droplet OS
data "digitalocean_image" "debian" {
  slug = "debian-13-x64"
}

# Minimal droplet used as a SOCKS5 proxy — no provisioning needed
resource "digitalocean_droplet" "proxy" {
  image    = data.digitalocean_image.debian.id
  name     = "proxy-droplet"
  region   = var.region
  size     = "s-1vcpu-512mb-10gb"
  ssh_keys = [data.digitalocean_ssh_key.terraform.id]

  # The firewall targets this tag and is created first, so the droplet is never
  # reachable from the internet without it, not even for the seconds after boot
  tags       = [digitalocean_tag.proxy.id]
  depends_on = [digitalocean_firewall.proxy]

  # cloud-init applies ssh_keys and write_files before sshd first starts, so sshd
  # comes up already hardened and serving the host key the client pinned in advance.
  # sshd uses the first value it reads and sshd_config includes sshd_config.d/*.conf
  # at the top, so a 00- drop-in takes precedence over both the main file and cloud-init's
  user_data = "#cloud-config\n${yamlencode({
    ssh_deletekeys  = true
    ssh_genkeytypes = []
    ssh_keys = {
      ed25519_private = "${trimspace(var.host_key_private)}\n"
      ed25519_public  = var.host_key_public
    }
    write_files = [{
      path        = "/etc/ssh/sshd_config.d/00-hardening.conf"
      permissions = "0644"
      content     = <<-CONF
        PermitRootLogin prohibit-password
        PasswordAuthentication no
        KbdInteractiveAuthentication no
        PermitEmptyPasswords no
        X11Forwarding no
        AllowAgentForwarding no
        MaxAuthTries 3
        AllowTcpForwarding yes
        HostKey /etc/ssh/ssh_host_ed25519_key
      CONF
    }]
    # Belt and braces in case sshd started before cloud-init on some image version
    runcmd = [["sh", "-c", "sshd -t && systemctl restart ssh"]]
  })}"
}

# Expose the droplet's public IP for use in the SSH tunnel command
output "ipv4_address" {
  value = digitalocean_droplet.proxy.ipv4_address
}
