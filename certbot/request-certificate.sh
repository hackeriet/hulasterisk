#!/bin/sh
# Get the certificate for SIP over TLS, or renew it if it is close to expiry,
# and put it where Asterisk reads it. The certbot container runs this every 12
# hours, as an unprivileged user. asterisk/load-new-certificate does the rest.
#
#   docker compose exec certbot /request-certificate.sh --dry-run
#
# tests against Let's Encrypt's staging server, changing nothing.
set -eu
umask 077

# Only tlf.hackeriet.no, never hackeriet.no: Asterisk can read this key, and
# whoever has a key for hackeriet.no can pose as the website and Hula's login.
# RSA because older desk phones don't do ECDSA.
certbot certonly --standalone --non-interactive --agree-tos \
    --register-unsafely-without-email --keep-until-expiring \
    --cert-name sip --key-type rsa --rsa-key-size 2048 \
    -d tlf.hackeriet.no "$@"

case " $* " in *" --dry-run "*) exit 0 ;; esac

live=/etc/letsencrypt/live/sip
dest=/certificate
# The key goes in first, so if the certificate is there its key is too.
cmp -s "$live/fullchain.pem" "$dest/cert.pem" && exit 0
cp "$live/privkey.pem" "$dest/priv_key.pem.new"
cp "$live/fullchain.pem" "$dest/cert.pem.new"
mv -f "$dest/priv_key.pem.new" "$dest/priv_key.pem"
mv -f "$dest/cert.pem.new" "$dest/cert.pem"
echo "Installed a new certificate for Asterisk:"
openssl x509 -in "$dest/cert.pem" -noout -serial -enddate -fingerprint -sha256
