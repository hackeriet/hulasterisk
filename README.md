# hulasterisk

The Asterisk PBX on burger.hackeriet.no, and the database it reads Hackeriet's
member phone extensions from. Members manage their extensions in Hula
([hackeriet/hackerhula](https://github.com/hackeriet/hackerhula), the `phone`
app); this repository is everything on the PBX side.

The config in `conf/` starts from [PrivateDial](https://github.com/mlan/docker-asterisk)
(the seed config of `mlan/asterisk`, MIT licensed), with Hula's numbering plan,
PJSIP realtime and an AMI user for Hula added.

## How it fits together

```mermaid
flowchart LR
    hula["Hula on blade"]

    subgraph burger["burger (docker compose)"]
        pg[("postgres<br/>hula_pbx")]
        asterisk[["tele<br/>mlan/asterisk:xtra"]]
    end

    phones(["Member phones"])

    hula -- "writes hula_endpoint<br/>(Django, user hula)" --> pg
    asterisk -- "PJSIP realtime: reads ps_endpoints,<br/>ps_auths, ps_aors (user asterisk)" --> pg
    hula -- "AMI Originate<br/>(test calls only)" --> asterisk
    phones -- "SIP" --> asterisk
```

- **postgres** holds one database, `hula_pbx`. Hula owns its schema: it
  creates the `hula_endpoint` table and the `ps_endpoints`, `ps_auths` and
  `ps_aors` views with `manage.py migrate --database=pbx`, and writes a row
  whenever a member's extension changes.
  - Each row carries the last day the extension works (membership expiry plus
    grace), and the views hide rows past it, so a lapsed membership stops
    working at midnight without anything having to run.
  - Asterisk logs in as `asterisk`, which can only read, from the compose
    network. Hula logs in as `hula`, only from `HULA_ADDRESS`
    (`postgres/initdb/10-hula.sh` writes `pg_hba.conf` on first start).
- **tele** (Asterisk) finds member extensions through PJSIP realtime
  (`conf/sorcery.conf`, `extconfig.conf`, `res_pgsql.conf`). Hand-written
  objects in `pjsip.conf`, `pjsip_wizard.conf` and `pjsip_endpoint.conf`
  (trunks, special devices) keep working alongside them. Changes take effect
  on the next lookup, without a reload. If the database is down, member
  extensions can't register, and nothing else is affected.
- **AMI** is how Hula places the "Call me" test call. Its manager user `hula`
  may only originate calls, and only from `HULA_ADDRESS`
  (`conf/manager_hula.conf`).
- **The dialplan** for Hula's numbering plan (member extensions, the 99XX test
  block, service numbers) is `conf/extensions_hula.conf`, included from
  `extensions_local.conf`.

## Setting up

On burger, as root:

1. Clone this repository to `/opt/hulasterisk`. Merge in anything from the old `/root/asterisk/conf/` that isn't here
   yet, such as trunks.
2. Copy `.env.example` to `.env` and fill in the passwords.
3. `./make-secrets.sh` writes `conf/secrets/` (ignored by git): the database
   password and the AMI secret, which the config `#include`s.
4. `docker compose up -d`. On first start, Postgres creates the `hula_pbx`
   database and the `hula` and `asterisk` logins.
5. In Hula's `.env`, then `manage.py migrate --database=pbx` and
   `manage.py phone_sync_pbx` there:

   ```
   PBX_DATABASE_HOST=burger.hackeriet.no
   PBX_DATABASE_PASSWORD=<HULA_DB_PASSWORD>
   PHONE_AMI_HOST=burger.hackeriet.no
   PHONE_AMI_SECRET=<AMI_SECRET>
   ```

Changes to `conf/` take effect with `git pull` and a reload, e.g.
`docker compose exec tele asterisk -rx "core reload"`.

### TLS certificate

SIP over TLS (port 5061) uses a Let's Encrypt certificate for
`tlf.hackeriet.no`. Until there is one, Asterisk uses a self-signed certificate
it generates itself.

The certificate deliberately doesn't cover `hackeriet.no`. Asterisk is exposed to
the internet and can read the key, and a key for `hackeriet.no` would let whoever
took it pose as the website and Hula's login. So phones using TLS need
`tlf.hackeriet.no` as their server: a phone that finds the PBX through SRV records
for `hackeriet.no` expects that name in the certificate.

1. `tlf.hackeriet.no` must point to burger (A and AAAA).
2. Port 80 on burger must be reachable from the internet. Nothing answers there
   except during Let's Encrypt's check.
3. Set `COMPOSE_PROFILES=certificate` in `.env` and run `docker compose up -d`.
   This accepts the
   [Let's Encrypt subscriber agreement](https://letsencrypt.org/repository/).

From then on it looks after itself:

- The `certbot` container renews the certificate. It is pinned by digest and runs
  as an unprivileged user with no capabilities and a read-only file system. It can
  write only the certificate and its own Let's Encrypt account data. No part of
  this has access to Docker or runs on the host.
- `asterisk/load-new-certificate`, in the Asterisk container, restarts Asterisk to
  load a new certificate, once no calls are active.

To check on it:

- `docker compose ps certbot` says `unhealthy` if the certificate has less than 14
  days left.
- `docker compose exec certbot /request-certificate.sh --dry-run` tests renewal.
- `journalctl CONTAINER_NAME=asterisk-certbot-1` has the serial number and
  fingerprint of every certificate installed.
- <https://crt.sh/?q=tlf.hackeriet.no> lists every certificate issued for the
  name, by anyone.

Postgres (5432) and AMI (5038) are published on `PBX_LAN_ADDRESS` only, and
only accept Hula's address. That address is public, so consider also
firewalling those ports to blade (Docker's published ports bypass the host's
INPUT rules; use the `DOCKER-USER` chain).

## Checking it

```
docker compose exec tele asterisk -rx "realtime show pgsql status"
docker compose exec tele asterisk -rx "pjsip show endpoints"
docker compose exec tele asterisk -rx "manager show user hula"
openssl s_client -connect tlf.hackeriet.no:5061 -verify_hostname tlf.hackeriet.no </dev/null
```
