# Imagen propia ligera: la imagen oficial (Debian 13 + s6 + Chromium) no arranca
# en el runtime de contenedores de Heroku (UID arbitrario, sin PID 1).
# Hermes no se distribuye como wheel; se instala desde el código fuente con
# las dependencias fijadas en uv.lock, igual que su instalador oficial.
FROM python:3.14-slim-bookworm

ARG HERMES_VERSION=v0.23.4
ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    UV_NO_CONFIG=1 \
    UV_PROJECT_ENVIRONMENT=/opt/hermes/.venv \
    HOME=/tmp/home \
    HERMES_HOME=/tmp/hermes \
    HERMES_WRITE_SAFE_ROOT=/tmp/hermes \
    XDG_RUNTIME_DIR=/tmp/hermes-runtime \
    PATH=/opt/hermes/.venv/bin:$PATH

RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl git \
    && rm -rf /var/lib/apt/lists/* \
    && pip install --no-cache-dir uv \
    && git clone --depth 1 --branch "${HERMES_VERSION}" https://github.com/NousResearch/hermes-agent.git /opt/hermes \
    && cd /opt/hermes \
    && uv sync --frozen --no-dev --extra telegram --python /usr/local/bin/python3.14 \
    && /opt/hermes/.venv/bin/hermes --version

COPY bin/entry.sh /app/bin/entry.sh
ENTRYPOINT ["/app/bin/entry.sh"]
CMD ["gateway", "run"]
