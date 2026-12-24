# proxy-droplet

[![CI](https://github.com/luka22/proxy-droplet/actions/workflows/ci.yml/badge.svg)](https://github.com/luka22/proxy-droplet/actions/workflows/ci.yml)

Spin up a disposable DigitalOcean SOCKS5 proxy in seconds. A single command provisions a minimal Debian droplet via Terraform, opens an SSH SOCKS5 tunnel on port 1337, and tears everything down automatically when you're done.

![Simulated walkthrough of create-droplet.sh: selecting a region, provisioning the droplet, opening the tunnel, then destroying it on Ctrl+C](assets/demo.gif)

> Simulated walkthrough — mocked output with compressed timings, not a live recording (droplet creation normally takes ~30-60s to reach SSH-ready).

## How it works

1. `create-droplet.sh` prompts you to choose a region, then provisions a Debian 13 droplet with Terraform
2. An SSH SOCKS5 tunnel is opened on `localhost:1337`
3. Configure your browser or system to use `SOCKS5 localhost:1337`
4. Press `Ctrl+C` — the tunnel closes and the droplet is destroyed automatically

## Prerequisites

- [Terraform](https://developer.hashicorp.com/terraform/install) ≥ 1.0
- A [DigitalOcean](https://www.digitalocean.com/) account with:
  - A [Personal Access Token](https://docs.digitalocean.com/reference/api/create-personal-access-token/) — this is `DO_PAT`. Prefer **custom scopes** over full read/write: `droplet` (create, read, delete), `firewall` (create, read, update, delete), `tag` (create, read, delete), `ssh_key` (read), `image` (read), `regions` (read), `sizes` (read). Set an expiry date too, so a leaked token doesn't let someone control your whole account indefinitely
  - An SSH key [uploaded to your account](https://docs.digitalocean.com/platform/teams/how-to/upload-ssh-keys/) — its **name** in DigitalOcean is `DO_SSH_KEY`
- The corresponding SSH **private key file** on your local machine — its **path** is `SSH_KEY_PATH`

> `DO_SSH_KEY` and `SSH_KEY_PATH` refer to the same key pair but aren't interchangeable: `DO_SSH_KEY` is the name shown in your DigitalOcean account, while `SSH_KEY_PATH` is the local file path to the matching private key (e.g. `~/.ssh/my-key`, not `~/.ssh/my-key.pub`).

## Setup

### 1. Initialize Terraform

```bash
terraform init
```

> The `.terraform.lock.hcl` file is committed to this repo — it pins the provider version so you get consistent behaviour without needing to re-resolve dependencies.

### 2. Set environment variables

```bash
export DO_PAT="your_digitalocean_api_token"
export DO_SSH_KEY="name-of-your-ssh-key-in-digitalocean"

# Optional — defaults to ~/.ssh/id_ed25519
export SSH_KEY_PATH="$HOME/.ssh/your_key"

# Optional — defaults to 1337
export SOCKS_PORT=1337
```

### 3. Start the proxy

```bash
./create-droplet.sh
```

Select a region when prompted. The script will provision the droplet, wait for SSH, and open the tunnel.

### 4. Configure your browser

Point your browser's SOCKS5 proxy to `localhost:1337` (or whichever port you set).

- **Firefox**: Settings → Network Settings → Manual proxy → SOCKS Host `127.0.0.1`, Port `1337`, SOCKS v5, and tick **Proxy DNS when using SOCKS v5**
- **Chrome/macOS**: System Preferences → Network → Proxies → SOCKS Proxy → `127.0.0.1:1337`

> **DNS leaks:** unless DNS goes through the proxy too, your local resolver (ISP, or Wi-Fi operator) still sees every hostname you visit. Firefox needs the checkbox above. Chrome resolves remotely when launched with `--proxy-server="socks5://127.0.0.1:1337"`. For other apps, check that they resolve hostnames through the proxy, or use `curl --socks5-hostname`.

### 5. Stop

Press `Ctrl+C`. The tunnel closes and the droplet is destroyed automatically. The droplet is also destroyed if the script fails partway or the tunnel drops.

To destroy manually (e.g. after an unexpected exit):

```bash
./destroy-droplet.sh
```

## Configuration reference

| Variable       | Required | Default              | Description                                      |
|----------------|----------|----------------------|--------------------------------------------------|
| `DO_PAT`       | ✅       | —                    | DigitalOcean API token                           |
| `DO_SSH_KEY`   | ✅       | —                    | SSH key name in your DigitalOcean account        |
| `SSH_KEY_PATH` | —        | `~/.ssh/id_ed25519`  | Path to the local SSH private key file           |
| `SOCKS_PORT`   | —        | `1337`               | Local port to bind the SOCKS5 tunnel             |
| `SKIP_FORTUNE` | —        | `0`                  | Set to `1` to skip the fortune install (~30s)    |
| `LOG_LEVEL`    | —        | `connections`        | `connections`: one line per proxied connection, failures name the host; `quiet`: ssh errors only; `debug`: raw `ssh -vv` |
| `ALLOWED_SSH_CIDR` | —    | detected IP `/32`    | CIDR allowed to SSH in; skips IP detection       |

## Available regions

| Slug    | Location      |
|---------|---------------|
| `sfo3`  | San Francisco |
| `nyc3`  | New York      |
| `ams3`  | Amsterdam     |
| `sgp1`  | Singapore     |
| `lon1`  | London        |
| `fra1`  | Frankfurt     |
| `tor1`  | Toronto       |
| `blr1`  | Bangalore     |

## Security notes

- The droplet allows **SSH inbound only** (firewall blocks all other ports), and only from your detected public IP (the script aborts if detection fails — see below)
- The firewall is created before the droplet and attached by tag, so the droplet is never reachable from the internet without it
- Password and keyboard-interactive auth are disabled, root is key-only, and agent forwarding is off, via an `sshd_config.d/00-hardening.conf` drop-in written by `cloud-init` before sshd first starts
- The droplet's SSH host key is generated locally for each session and handed over via `cloud-init`, so it is pinned before the first connection (no trust-on-first-use window for a MITM). The key pair lives in a private temp dir that is deleted on exit; the private key also passes through Terraform state and droplet metadata, both destroyed with the droplet
- The SOCKS port binds to `127.0.0.1` only, so other devices on your network can't use your tunnel
- The droplet is billed only for the time it exists (typically a few minutes per session)

### SSH firewall restriction

`create-droplet.sh` detects your public IP (via `api.ipify.org`, falling back to `ifconfig.me`) and restricts the firewall's SSH rule to that `/32`. If detection fails, the script exits without creating anything. Set `ALLOWED_SSH_CIDR` to skip detection (e.g. `ALLOWED_SSH_CIDR=203.0.113.7/32`); setting it to `0.0.0.0/0` opens SSH to everyone and is not recommended.

Because the IP is captured once at `terraform apply` time, if your public IP changes mid-session (Wi-Fi drop, VPN toggle, carrier NAT reassignment) an already-open tunnel will likely keep working on its existing connection, but a fresh SSH connection would be blocked — you'd need to `destroy-droplet.sh` and re-run `create-droplet.sh` from the new IP.

## Limitations

- **Not anonymous:** websites see the droplet's IP instead of yours, but DigitalOcean can link that IP to your account. Logins, cookies and browser fingerprinting still identify you
- **TCP only:** `ssh -D` doesn't carry UDP, so QUIC/HTTP3, most voice/video calls and other UDP traffic won't go through the proxy
- **Per-app, no kill switch:** only apps configured to use the proxy go through it. Everything else on your machine uses your normal connection
- **Not suited to BitTorrent:** DHT and UDP trackers don't work, peers can't connect to you, and a misconfigured client exposes your real IP. Use a VPN with a kill switch instead

## Cost

Uses the smallest DigitalOcean droplet (`s-1vcpu-512mb-10gb`, ~$4/month). Since it's destroyed after each session, a typical 1-hour session costs less than a cent.
