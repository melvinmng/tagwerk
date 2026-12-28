#!/bin/sh
# Generate a private development identity only. Existing files are never replaced.
set -eu
cd "$(dirname "$0")"
umask 077
mkdir secrets || { echo "Use a fresh development directory. Existing secrets were left alone." >&2; exit 1; }
for name in db_admin db_ingest db_maintenance db_report dashboard admission; do
    openssl rand -base64 32 > "secrets/$name"
done
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 14 \
    -subj /CN=localhost -addext "subjectAltName=DNS:localhost,DNS:edge,IP:127.0.0.1" \
    -keyout secrets/tls_key -out secrets/tls_cert
# The parent directory is owner-only. Compose mounts individual read-only files into unprivileged services.
chmod 0444 secrets/*
echo "Created local test credentials and a 14-day loopback certificate."
