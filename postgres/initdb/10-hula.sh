#!/bin/sh
# Runs once, when the postgres container initialises an empty data directory.
# Creates the hula_pbx database, owned by Hula (which creates the schema with
# `manage.py migrate --database=pbx`), and a read-only login for Asterisk, and
# limits who may connect: Asterisk from the compose network, Hula from
# HULA_ADDRESS only. To change HULA_ADDRESS later, edit pg_hba.conf in the
# pbx-db volume and reload Postgres.
set -eu
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname postgres \
    -v hula_pw="$HULA_DB_PASSWORD" -v asterisk_pw="$ASTERISK_DB_PASSWORD" <<'SQL'
CREATE ROLE hula LOGIN PASSWORD :'hula_pw';
CREATE ROLE asterisk LOGIN PASSWORD :'asterisk_pw';
CREATE DATABASE hula_pbx OWNER hula;
\connect hula_pbx
ALTER SCHEMA public OWNER TO hula;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO asterisk;
-- Everything Hula creates (the table and the ps_* views) is readable by Asterisk.
ALTER DEFAULT PRIVILEGES FOR ROLE hula IN SCHEMA public GRANT SELECT ON TABLES TO asterisk;
SQL

cat >"$PGDATA/pg_hba.conf" <<HBA
# Written by 10-hula.sh. TYPE DATABASE USER ADDRESS METHOD
local   all       all                        trust
host    hula_pbx  asterisk  samenet          scram-sha-256
host    hula_pbx  hula      $HULA_ADDRESS/32 scram-sha-256
HBA
