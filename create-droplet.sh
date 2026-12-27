#! /bin/bash
# Creates a DigitalOcean droplet and opens a SOCKS5 proxy tunnel on port 1337.
# Automatically destroys the droplet when the tunnel is closed (Ctrl+C).
# The firewall is restricted to the machine's detected public IP; the script
# aborts if detection fails, unless ALLOWED_SSH_CIDR is set explicitly.
#
# Required environment variables:
#   DO_PAT         — DigitalOcean API token
#   DO_SSH_KEY     — Name of the SSH key in your DigitalOcean account (Settings > Security > SSH Keys)
#
# Optional environment variables:
#   SSH_KEY_PATH   — Path to the private key file (default: ~/.ssh/id_ed25519)
#   SOCKS_PORT     — Local port for the SOCKS5 tunnel (default: 1337)
#   ALLOWED_SSH_CIDR — CIDR allowed to SSH in (default: detected public IP /32)
set -e

SSH_KEY_PATH="${SSH_KEY_PATH:-$HOME/.ssh/id_ed25519}"
SOCKS_PORT="${SOCKS_PORT:-1337}"

if ! [[ "$SOCKS_PORT" =~ ^[0-9]+$ ]] || [ "$SOCKS_PORT" -lt 1 ] || [ "$SOCKS_PORT" -gt 65535 ]; then
  echo "Error: SOCKS_PORT must be a port number (1-65535), got '$SOCKS_PORT'."
  exit 1
fi

if [ -z "$DO_PAT" ]; then
  echo "Error: DO_PAT environment variable is not set."
  exit 1
fi

if [ -z "$DO_SSH_KEY" ]; then
  echo "Error: DO_SSH_KEY environment variable is not set."
  echo "Set it to the name of your SSH key in DigitalOcean (Settings > Security > SSH Keys)."
  exit 1
fi

if [ ! -f "$SSH_KEY_PATH" ]; then
  echo "Error: SSH private key not found at $SSH_KEY_PATH"
  echo "Set SSH_KEY_PATH to the correct path."
  exit 1
fi

# Pass credentials to Terraform via env vars to avoid exposing them in the process list
export TF_VAR_do_token="$DO_PAT"
export TF_VAR_ssh_key_name="$DO_SSH_KEY"

# Resolve script directory so destroy-droplet.sh can be called from anywhere
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Runs on any exit once provisioning starts — tears down the droplet automatically
cleanup() {
  trap - EXIT INT TERM
  echo ""
  echo "Destroying droplet..."
  rm -rf "$SESSION_DIR"
  "$SCRIPT_DIR/destroy-droplet.sh"
}

# Prompt user to select a DigitalOcean region
REGIONS=("sfo3 (San Francisco)" "nyc3 (New York)" "ams3 (Amsterdam)" "sgp1 (Singapore)" "lon1 (London)" "fra1 (Frankfurt)" "tor1 (Toronto)" "blr1 (Bangalore)")

echo "Select a region:"
select REGION_CHOICE in "${REGIONS[@]}"; do
  if [ -n "$REGION_CHOICE" ]; then
    REGION=$(echo "$REGION_CHOICE" | awk '{print $1}')
    echo "Using region: $REGION"
    break
  else
    echo "Invalid selection, please try again."
  fi
done

# Detect our own public IPv4 so the firewall can restrict SSH to it. Fails closed:
# if detection fails, abort rather than opening SSH to the internet.
if [ -n "$ALLOWED_SSH_CIDR" ]; then
  echo "Using ALLOWED_SSH_CIDR=$ALLOWED_SSH_CIDR"
else
  echo "Detecting your public IP..."
  MY_IP=$(curl -4 -fsS --max-time 5 https://api.ipify.org 2>/dev/null || curl -4 -fsS --max-time 5 https://ifconfig.me 2>/dev/null || true)

  if [[ "$MY_IP" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
    echo "Restricting SSH to $MY_IP/32"
    ALLOWED_SSH_CIDR="$MY_IP/32"
  else
    echo "Error: could not detect your public IPv4 address."
    echo "Set ALLOWED_SSH_CIDR explicitly (e.g. 203.0.113.7/32) and re-run."
    exit 1
  fi
fi

# Private temp dir for this session's host key pair and known_hosts file
SESSION_DIR=$(mktemp -d)
KNOWN_HOSTS_TMP="$SESSION_DIR/known_hosts"

# From here on, any exit (error, Ctrl+C, tunnel drop) destroys the droplet
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Generate the droplet's SSH host key locally and hand it over via cloud-init, so the
# host key is pinned before the first connection instead of trusted on first use
ssh-keygen -q -t ed25519 -N "" -C "" -f "$SESSION_DIR/host_key"
HOST_KEY_PUB=$(cut -d' ' -f1,2 "$SESSION_DIR/host_key.pub")
export TF_VAR_host_key_public="$HOST_KEY_PUB"
TF_VAR_host_key_private="$(cat "$SESSION_DIR/host_key")"
export TF_VAR_host_key_private

# Provision the droplet via Terraform
terraform apply -auto-approve -var "region=$REGION" -var "allowed_ssh_cidr=$ALLOWED_SSH_CIDR"

# Extract the droplet's public IP from Terraform output
IP=$(terraform output -raw ipv4_address)

if [ -n "$IP" ]; then
  echo ""
  echo "Droplet IP: $IP"
  echo "SSH: ssh -i $SSH_KEY_PATH root@$IP"
  echo ""

  # Pin the pre-generated host key — every connection below verifies it strictly
  echo "$IP $HOST_KEY_PUB" > "$KNOWN_HOSTS_TMP"

  # Wait for SSH to become available (droplet may not be ready immediately after provisioning)
  echo "Waiting for SSH to become available..."
  for i in $(seq 1 30); do
    if ssh -i "$SSH_KEY_PATH" \
        -o StrictHostKeyChecking=yes \
        -o UserKnownHostsFile="$KNOWN_HOSTS_TMP" \
        -o ConnectTimeout=5 \
        -o BatchMode=yes \
        root@"$IP" true 2>/dev/null; then
      echo "SSH is ready."
      break
    fi
    echo "  Attempt $i/30 failed, retrying in 5s..."
    sleep 5
    if [ "$i" -eq 30 ]; then
      echo "Error: SSH did not become available after 150s."
      exit 1
    fi
  done

  # Install and run fortune on the remote droplet (set SKIP_FORTUNE=1 to skip)
  if [ "${SKIP_FORTUNE:-0}" != "1" ]; then
    echo "Fortune says:"
    ssh -i "$SSH_KEY_PATH" \
      -o StrictHostKeyChecking=yes \
      -o UserKnownHostsFile="$KNOWN_HOSTS_TMP" \
      -o LogLevel=ERROR \
      root@"$IP" "cloud-init status --wait > /dev/null 2>&1; DEBIAN_FRONTEND=noninteractive apt-get update -qq > /dev/null 2>&1 && apt-get install -yqq fortune-mod fortunes > /dev/null 2>&1 && /usr/games/fortune"
    echo ""
  fi

  echo ""
  cat << 'EOF'
  ██████╗ ██████╗  ██████╗ ██╗  ██╗██╗   ██╗
  ██╔══██╗██╔══██╗██╔═══██╗╚██╗██╔╝╚██╗ ██╔╝
  ██████╔╝██████╔╝██║   ██║ ╚███╔╝  ╚████╔╝
  ██╔═══╝ ██╔══██╗██║   ██║ ██╔██╗   ╚██╔╝
  ██║     ██║  ██║╚██████╔╝██╔╝ ██╗   ██║
  ╚═╝     ╚═╝  ╚═╝ ╚═════╝ ╚═╝  ╚═╝   ╚═╝

  ┌─────────────────────────────────────────┐
  │   SOCKS5 TUNNEL ONLINE  :::  PORT 1337  │
  │         >> CTRL+C TO DESTROY <<         │
  └─────────────────────────────────────────┘
EOF
  echo ""

  echo "Starting SOCKS tunnel on port $SOCKS_PORT... (Ctrl+C to stop and destroy droplet)"

  # Once the tunnel is up, confirm traffic really exits via the droplet
  (
    sleep 3
    EXIT_IP=$(curl -fsS --max-time 10 --socks5-hostname "127.0.0.1:$SOCKS_PORT" https://api.ipify.org 2>/dev/null || true)
    if [ "$EXIT_IP" = "$IP" ]; then
      echo "Exit IP check: $EXIT_IP (droplet) ✓"
    else
      echo "Exit IP check: FAILED (got '${EXIT_IP:-no response}', expected $IP)"
    fi
  ) &

  # LOG_LEVEL: connections (default) = one timestamped line per proxied connection,
  # with the target host on failures; quiet = ssh errors only; debug = raw ssh -vv
  case "${LOG_LEVEL:-connections}" in
    quiet)       SSH_VERBOSITY=() ;;
    debug)       SSH_VERBOSITY=(-vv) ;;
    connections) SSH_VERBOSITY=(-vv) ;;
    *) echo "Error: LOG_LEVEL must be quiet, connections or debug."; exit 1 ;;
  esac

  # Open SOCKS5 tunnel: -D binds the local port (loopback only, so other machines on
  # your network can't use it), -C enables compression, -N skips remote command
  ssh "${SSH_VERBOSITY[@]}" -i "$SSH_KEY_PATH" -D "127.0.0.1:$SOCKS_PORT" -C -N \
    -o StrictHostKeyChecking=yes \
    -o UserKnownHostsFile="$KNOWN_HOSTS_TMP" \
    -o ServerAliveInterval=60 \
    -o ServerAliveCountMax=3 \
    root@"$IP" 2>&1 | if [ "${LOG_LEVEL:-connections}" = "connections" ]; then
      # ssh -vv logs the SOCKS target per channel; remember it so failures can name the host
      perl -MPOSIX=strftime -ne '
        BEGIN { $| = 1 }
        s/\r//g;  # ssh debug lines end in CRLF; a stray CR garbles the terminal output
        my $t = strftime("%H:%M:%S", localtime);
        if (/channel (\d+): dynamic request: socks\d host (\S+) port (\d+)/) {
          $host{$1} = "$2:$3"; print "$t  ->  $2:$3\n";
        } elsif (/channel (\d+): open failed: (.*)/) {
          print "$t  XX  ", ($host{$1} // "channel $1"), "  ($2)\n";
        } elsif (!/^debug\d: /) {
          print "$t  $_";
        }'
    else
      cat
    fi || true
fi
