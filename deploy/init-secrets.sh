#!/bin/sh
# Generate two independent values; never overwrite credentials for a volume.
set -eu
umask 077
dir="${SAKUGA_SECRET_DIR:-./deploy/secrets}"
mkdir -m 700 -- "$dir"
openssl rand -base64 32 > "$dir/storage.key"
openssl rand -hex 24 > "$dir/site.password"
# File-backed Compose secrets retain host modes. The parent directory is
# private to its owner; only these individual files are mounted read-only.
chmod 0444 "$dir/storage.key" "$dir/site.password"
printf 'Created secrets in %s. Keep storage.key with the data-volume backup.\n' "$dir"
