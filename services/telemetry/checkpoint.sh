#!/usr/bin/env bash
# A single short-lived, encrypted data-only checkpoint. Run on a protected Linux host.
# Keep the private identity off the database host. Only verification reads the identity over stdin.
set -euo pipefail
umask 077
root=$(cd "$(dirname "$0")" && pwd -P)
: "${CHECKPOINT_DIR:?Set an isolated checkpoint directory}"
[[ -d "$CHECKPOINT_DIR" && ! -L "$CHECKPOINT_DIR" && -O "$CHECKPOINT_DIR" ]]
cd "$CHECKPOINT_DIR"
[[ $(stat -c '%a' .) == 700 ]]
exec 9>.lock
flock -n 9
file=tagwerk.pgdump.age
partial=.partial
fresh() {
    # Callers use this as an if condition, so Bash disables errexit throughout this function.
    local age modified
    [[ -f $file && ! -L $file ]] || return 1
    modified=$(stat -c %Y "$file") || return 1
    age=$(( $(date +%s) - modified ))
    (( age >= 0 && age < 43200 ))
}
if [[ ${1:-} == scheduled ]]; then
    systemctl is-active --quiet tagwerk-telemetry.service || exit 0
    if fresh && (( $(date +%s) - $(stat -c %Y "$file") < 14400 )); then exit 0; fi
    set -- save-compose
fi
case "${1:-}" in
    expire)
        rm -f -- "$partial"
        if ! fresh; then rm -f -- "$file" .generation; fi
        ;;
    discard)
        rm -f -- "$partial" "$file" .generation
        ;;
    save|save-compose)
        # Run pg_dump here so a failed producer cannot replace the last usable generation.
        if [[ $1 == save-compose ]]; then
            [[ -z ${DOCKER_HOST:-} && -z ${COMPOSE_PROJECT_NAME:-} ]]
            docker=(docker --host unix:///var/run/docker.sock compose --env-file /dev/null
                    -f "$root/compose.yaml" -f "$root/compose.pilot.yaml" -f "$root/images.json" -p tagwerk-pilot)
            "${docker[@]}" exec -T db psql -X -U postgres -d tagwerk -Atq -v ON_ERROR_STOP=1 \
                -c "SELECT metrics.maintain()" >/dev/null
            dump=("${docker[@]}" exec -T db pg_dump)
        else
            : "${PGHOST:?Specify the local PostgreSQL socket directory}"
            [[ $PGHOST == /* && -S $PGHOST/.s.PGSQL.5432 ]]
            dump=(pg_dump -h "$PGHOST")
        fi
        [[ -s recipient && ! -L recipient ]]
        rm -f -- "$partial"
        trap 'rm -f -- "$partial"' EXIT
        "${dump[@]}" -U postgres -d tagwerk --no-password --format=custom --data-only \
          --schema=metrics --exclude-table=metrics.health 2>/dev/null |
          age -R recipient -o "$partial"
        sync -f "$partial"
        sha256sum "$partial" | cut -d' ' -f1 > .generation.partial
        mv -f -- "$partial" "$file"
        mv -f -- .generation.partial .generation
        sync -f .
        ;;
    verify)
        fresh
        # The operator supplies the identity on stdin. The clear stream never becomes a file.
        age -d -i - "$file" | pg_restore --file=/dev/null --exit-on-error
        ;;
    *) echo "Use save, save-compose, verify, expire or discard." >&2; exit 2 ;;
esac
