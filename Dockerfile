FROM nousresearch/hermes-agent:v0.23.4
# Heroku corre el contenedor como un UID arbitrario no-root y sin PID 1,
# así que se omite el bootstrap s6 oficial y se ejecuta Hermes directo
# con su estado en un directorio escribible.
ENV HOME=/tmp/home \
    HERMES_HOME=/tmp/hermes \
    HERMES_WRITE_SAFE_ROOT=/tmp/hermes
ENTRYPOINT ["/bin/sh", "-c", "mkdir -p \"$HOME\" \"$HERMES_HOME\" \"$XDG_RUNTIME_DIR\" && exec /opt/hermes/.venv/bin/hermes \"$@\"", "hermes"]
CMD ["gateway", "run"]
