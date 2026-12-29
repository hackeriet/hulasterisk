#!/usr/bin/env bash
# Write conf/secrets/ from .env: the files Asterisk #includes for the
# database password and the AMI user's secret and permitted address.
# Run again after changing .env, then reload Asterisk
# (docker compose exec tele asterisk -rx "core reload").
set -euo pipefail
cd -- "$(dirname -- "$(realpath -- "${BASH_SOURCE[0]}")")"
[[ -f .env ]] || { echo "No .env; copy .env.example and fill it in." >&2; exit 1; }

env_value() {
    local line
    line=$(grep -E "^$1=" .env | tail -n 1) || true
    printf '%s' "${line#*=}"
}
SAFE='^[A-Za-z0-9._~+/=-]{12,}$'  # nothing Asterisk's config parser treats specially
asterisk_pw=$(env_value ASTERISK_DB_PASSWORD)
ami_secret=$(env_value AMI_SECRET)
hula_address=$(env_value HULA_ADDRESS)
[[ $asterisk_pw =~ $SAFE ]] || { echo "ASTERISK_DB_PASSWORD must be 12+ characters of A-Z a-z 0-9 . _ ~ + / = -" >&2; exit 1; }
[[ $ami_secret =~ $SAFE ]] || { echo "AMI_SECRET must be 12+ characters of A-Z a-z 0-9 . _ ~ + / = -" >&2; exit 1; }
[[ $hula_address =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || { echo "HULA_ADDRESS must be an IPv4 address." >&2; exit 1; }

umask 027
mkdir -p conf/secrets
printf 'dbpass = %s\n' "$asterisk_pw" >conf/secrets/res_pgsql.conf
printf 'secret = %s\npermit = %s/255.255.255.255\n' "$ami_secret" "$hula_address" >conf/secrets/manager_hula.conf
# Asterisk runs as uid 100 in the container; keep the owner of the rest of conf/.
chown --reference=conf/asterisk.conf conf/secrets conf/secrets/*.conf 2>/dev/null || true
echo "Wrote conf/secrets/res_pgsql.conf and conf/secrets/manager_hula.conf"

# For the certbot container, which runs as this user (asterisk in the tele container).
mkdir -p certificate/account certificate/installed
chmod 700 certificate certificate/account
chown -R 100:101 certificate || echo "Run this as root, or certbot can't write to certificate/." >&2
