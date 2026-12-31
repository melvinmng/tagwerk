#!/bin/sh
# Keep DB credentials on the verified encrypted mount across restarts. Never change host services, ACLs or listeners.
set -eu
cd "$(dirname "$0")"
umask 077
[ "$(id -u)" = 0 ] || { echo "A reviewed host administrator must provision /run." >&2; exit 1; }
[ "${PILOT_APPROVAL:-}" = funnel-v1 ] || { echo "Missing operator approval." >&2; exit 1; }
python3 -B pilot.py
python3 -B pilot.py --config "${PILOT_RELEASES:?Missing pilot releases}" --reports "${PILOT_REPORTS:-held}"
base=/run/tagwerk-pilot
test "$(stat -c %u:%a "$base")" = 0:700
mkdir -m 0700 "$base/secrets" "$base/socket"
chown 101:101 "$base/socket"
store=$base/storage
if [ ! -e "$store/credentials" ] && [ ! -e "$store/pgdata" ]; then
    [ "${PILOT_INITIALIZE:-}" = fresh ] || exit 1
    mkdir -m 0700 "$store/credentials" "$store/pgdata"
    for name in db_admin db_ingest db_maintenance db_report dashboard; do
        openssl rand -base64 32 > "$store/credentials/$name"
    done
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 \
        -subj /CN=localhost -addext "subjectAltName=DNS:localhost,DNS:edge,IP:127.0.0.1" \
        -keyout "$store/credentials/tls_key" -out "$store/credentials/tls_cert"
fi
test -d "$store/pgdata"
openssl x509 -in "$store/credentials/tls_cert" -checkend 3600 -noout
for name in db_admin db_ingest db_maintenance db_report dashboard tls_key tls_cert; do
    test -s "$store/credentials/$name" && test ! -L "$store/credentials/$name" || exit 1
    cp "$store/credentials/$name" "$base/secrets/$name"
done
# Only root traverses the host directory. Each container sees individual read-only mounts.
chmod 0444 "$base"/secrets/*
echo "Volatile credentials prepared. No listener started."
