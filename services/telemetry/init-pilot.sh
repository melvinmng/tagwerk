#!/bin/sh
# Provision volatile, host-local files only. Never change host services, ACLs or listeners.
set -eu
cd "$(dirname "$0")"
umask 077
[ "$(id -u)" = 0 ] || { echo "A reviewed host administrator must provision /run." >&2; exit 1; }
[ "${PILOT_APPROVAL:-}" = private-pilot-v1 ] || { echo "Missing operator approval." >&2; exit 1; }
python3 -B pilot.py
python3 -B pilot.py --config "${PILOT_RELEASES:?Missing pilot releases}"
base=/run/tagwerk-pilot
mkdir -m 0700 "$base"
mkdir -m 0700 "$base/secrets" "$base/socket"
chown 101:101 "$base/socket"
for name in db_admin db_ingest db_maintenance db_report dashboard; do
    openssl rand -base64 32 > "$base/secrets/$name"
done
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 \
    -subj /CN=localhost -addext "subjectAltName=DNS:localhost,DNS:edge,IP:127.0.0.1" \
    -keyout "$base/secrets/tls_key" -out "$base/secrets/tls_cert"
# Only root traverses the host directory. Each container sees individual read-only mounts.
chmod 0444 "$base"/secrets/*
echo "Volatile credentials prepared. No listener started."
