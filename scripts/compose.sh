#!/usr/bin/env bash
# Runs Docker Compose, and the scripts that need it, with the values from
# secrets/prod.enc.yaml in their environment. Nothing decrypted is written to a
# file or printed.
# Usage: scripts/compose.sh [up|down|ps|logs|pull|stop|check|test|reload|certbot-once] [args]
set -euo pipefail

command=${1:-up}
if (($#)); then shift; fi

# An allow-list: other commands, such as "config" or "exec", can print secrets.
no_args=
case $command in
    up) line='docker compose up -d --wait --remove-orphans' ;;
    check) line='docker compose config --quiet' ;;
    down | ps | logs | pull | stop) line="docker compose $command" ;;
    test) line='bash scripts/test.sh' no_args=1 ;;
    reload) line='bash scripts/reload.sh' no_args=1 ;;
    certbot-once) line='docker compose --profile prod run --rm certbot once' no_args=1 ;;
    *)
        echo "'$command' is not allowed. Use up, down, ps, logs, pull, stop, check, test, reload or certbot-once." >&2
        exit 1
        ;;
esac
if [[ $no_args && $# -gt 0 ]]; then
    echo "'$command' takes no arguments" >&2
    exit 1
fi
# The arguments end up in a shell command line, so accept only plain ones.
for arg in "$@"; do
    [[ $arg =~ ^[A-Za-z0-9_.=-]+$ ]] || {
        echo "unsupported argument: $arg" >&2
        exit 1
    }
    line+=" $arg"
done

cd "$(dirname "${BASH_SOURCE[0]}")/.."
[[ -f secrets/prod.enc.yaml ]] || {
    echo 'secrets/prod.enc.yaml not found. Create it with: sops secrets/prod.enc.yaml' >&2
    exit 1
}

exec sops exec-env secrets/prod.enc.yaml "$line"
