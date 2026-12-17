#!/usr/bin/env bash
# Prepares an existing Debian or Ubuntu server that already runs Docker and hosts other projects
# (DEC-012). Unlike provision.sh it changes nothing about SSH, the firewall policy or other stacks:
# it only adds the deploy account, the application folder, one firewall rule and the environment file.
#
# Usage, as root (sudo) on the server:
#   DEPLOY_PUBLIC_KEY="ssh-ed25519 AAAA... axione-deploy" SITE_ADDRESS=203.0.113.10 \
#   IMAGE_REPOSITORY=ghcr.io/owner HTTPS_PORT=8081 bash prepare-host.sh
#
# Idempotent. The database password is generated here and never leaves the server.
set -euo pipefail

environment="${ENVIRONMENT:-staging}"
deploy_user="deploy"
deploy_key="${DEPLOY_PUBLIC_KEY:?DEPLOY_PUBLIC_KEY required}"
site_address="${SITE_ADDRESS:?SITE_ADDRESS required (public IP or domain name)}"
image_repository="${IMAGE_REPOSITORY:?IMAGE_REPOSITORY required (for example ghcr.io/owner, lowercase)}"
https_port="${HTTPS_PORT:-8081}"
http_port="${HTTP_PORT:-127.0.0.1:8082}"

command -v docker > /dev/null || { echo "Docker is required." >&2; exit 1; }

echo "==> Deploy account (key only, no password, member of the docker group)"
if ! id "$deploy_user" > /dev/null 2>&1; then
  adduser --disabled-password --gecos "" "$deploy_user"
fi
usermod -aG docker "$deploy_user"
install -d -m 700 -o "$deploy_user" -g "$deploy_user" "/home/${deploy_user}/.ssh"
authorized_keys="/home/${deploy_user}/.ssh/authorized_keys"
touch "$authorized_keys"
grep -qxF "$deploy_key" "$authorized_keys" || echo "$deploy_key" >> "$authorized_keys"
chown "$deploy_user:$deploy_user" "$authorized_keys"
chmod 600 "$authorized_keys"

echo "==> Application folder"
app_dir="/opt/axione/${environment}"
install -d -m 750 -o "$deploy_user" -g "$deploy_user" /opt/axione "$app_dir"

echo "==> Environment file"
env_file="${app_dir}/${environment}.env"
if [[ -f "$env_file" ]]; then
  echo "${env_file} already exists, left untouched."
else
  umask 077
  cat > "$env_file" << EOF
POSTGRES_PASSWORD=$(openssl rand -hex 24)
SITE_ADDRESS=${site_address}
IMAGE_REPOSITORY=${image_repository}
HTTP_PORT=${http_port}
HTTPS_PORT=${https_port}
CADDY_GLOBAL_OPTION=local_certs
HEALTH_CURL_OPTS=--insecure
EOF
  chown "$deploy_user:$deploy_user" "$env_file"
  chmod 600 "$env_file"
fi

echo "==> Firewall: one rule for the HTTPS port (Docker publishes it regardless, this documents it)"
if command -v ufw > /dev/null && ufw status | grep -q "Status: active"; then
  ufw allow "${https_port}/tcp" comment "axione ${environment} https" > /dev/null
fi

echo "==> Done. Host key fingerprint to compare with the one pinned in GitHub:"
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
