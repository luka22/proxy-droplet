#! /bin/bash
# Destroys the DigitalOcean droplet managed by Terraform.
# Called automatically by create-droplet.sh on tunnel close, or run manually.
#
# Required environment variables:
#   DO_PAT         — DigitalOcean API token
#   DO_SSH_KEY     — Name of the SSH key in your DigitalOcean account
set -e

if [ -z "$DO_PAT" ]; then
  echo "Error: DO_PAT environment variable is not set."
  exit 1
fi

if [ -z "$DO_SSH_KEY" ]; then
  echo "Error: DO_SSH_KEY environment variable is not set."
  exit 1
fi

# Pass credentials to Terraform via env vars to avoid exposing them in the process list
export TF_VAR_do_token="$DO_PAT"
export TF_VAR_ssh_key_name="$DO_SSH_KEY"
# Required by the config but irrelevant to destroy; placeholder avoids an interactive prompt
export TF_VAR_allowed_ssh_cidr="${TF_VAR_allowed_ssh_cidr:-127.0.0.1/32}"
export TF_VAR_host_key_public="${TF_VAR_host_key_public:-ssh-ed25519 placeholder}"
export TF_VAR_host_key_private="${TF_VAR_host_key_private:-placeholder}"

terraform destroy -auto-approve
