# Imagen propia ligera: la imagen oficial (Debian 13 + s6 + Chromium) no arranca
# en el runtime de contenedores de Heroku (UID arbitrario, sin PID 1).
FROM python:3.13-slim-bookworm

ARG HERMES_VERSION=v0.23.4
ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    HOME=/tmp/home \
    HERMES_HOME=/tmp/hermes \
    HERMES_WRITE_SAFE_ROOT=/tmp/hermes \
    XDG_RUNTIME_DIR=/tmp/hermes-runtime \
    PATH=/opt/venv/bin:$PATH

RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl git \
    && rm -rf /var/lib/apt/lists/* \
    && pip install --no-cache-dir uv \
    && uv venv /opt/venv \
    && uv pip install --python /opt/venv/bin/python --no-cache \
       "hermes-agent[telegram] @ https://github.com/NousResearch/hermes-agent/archive/refs/tags/${HERMES_VERSION}.tar.gz"

COPY bin/entry.sh /app/bin/entry.sh
ENTRYPOINT ["/app/bin/entry.sh"]
CMD ["gateway", "run"]
