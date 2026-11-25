#!/bin/sh
# Arranque provisional (spike): prepara directorios escribibles y ejecuta Hermes.
# Si el primer argumento es "sh", ejecuta el comando tal cual (diagnóstico).
mkdir -p "$HOME" "$HERMES_HOME" "$XDG_RUNTIME_DIR"
if [ "$1" = "sh" ]; then exec "$@"; fi
exec /opt/hermes/.venv/bin/hermes "$@"
