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

1. Clone this repository to `/root/asterisk` (merging in anything from the old
   `conf/` that isn't here yet, such as trunks).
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

Postgres (5432) and AMI (5038) are published on `PBX_LAN_ADDRESS` only, and
only accept Hula's address. That address is public, so consider also
firewalling those ports to blade (Docker's published ports bypass the host's
INPUT rules; use the `DOCKER-USER` chain).

## Checking it

```
docker compose exec tele asterisk -rx "realtime show pgsql status"
docker compose exec tele asterisk -rx "pjsip show endpoints"
docker compose exec tele asterisk -rx "manager show user hula"
```
