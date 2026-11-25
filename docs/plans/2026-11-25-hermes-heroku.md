# Hermes Agent en Heroku — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Hermes Agent corriendo como worker en la app Heroku `hermesagent`, controlado por Telegram, con su memoria guardada en Heroku Postgres para sobrevivir reinicios.

**Architecture:** Imagen propia `FROM nousresearch/hermes-agent:<versión estable fijada>` construida por Heroku (`heroku.yml`). Un entrypoint propio restaura la última copia desde Postgres, genera `.env` desde Config Vars, lanza `hermes gateway run`, guarda copias cada 5 min y una final al recibir SIGTERM. Las copias se hacen con `hermes backup` (copia SQLite consistente nativa) y se quitan los secretos antes de subirlas.

**Tech Stack:** Docker (stack `container` de Heroku), bash, Python 3 + `psycopg[binary]` 3.x en venv propio `/opt/sync`, pytest, Heroku Postgres Essential-0.

**Spec:** `/Users/jhonn/hermes-heroku/docs/design.md`

## Global Constraints
- App Heroku: `hermesagent`. Proceso: `worker` (sin `web`).
- Secretos solo en Config Vars: `TELEGRAM_BOT_TOKEN`, `TELEGRAM_ALLOWED_USERS`, `COPILOT_GITHUB_TOKEN`, `GEMINI_API_KEY`, `DATABASE_URL` (lo pone el add-on).
- Nunca guardar `.env` ni `auth.json` en Postgres.
- Conservar las **últimas 5** copias. Intervalo de guardado: **300 s**. Copia final al apagar en **< 25 s**.
- Imagen base fijada a un tag `X.Y.Z` estable (no `latest`, no `canary`).
- Hermes guarda estado en `HERMES_HOME`; en la imagen oficial es `/opt/data`.
- Commits en formato Conventional Commits.

## Review Focus
1. **Primer arranque sin copias** → debe arrancar limpio, no fallar (test en Task 2).
2. **Copia más reciente corrupta / zip inválido** → restaurar la anterior válida, no arrancar vacío ni sobrescribir copias buenas (test en Task 2).
3. **Nada cambió desde la última copia** → no insertar fila nueva (si no, las 5 copias se llenan de duplicados y se pierde historia) (test en Task 2).
4. **Postgres caído al guardar** → registrar error y seguir corriendo; el gateway no debe morir por un fallo de sync (test en Task 2).
5. **Mensaje de un usuario no autorizado** → sin respuesta (verificación manual en Task 4).

---

### Task 1: Spike — ¿corre la imagen oficial en un dyno Heroku y cabe en memoria? (desechable)

Riesgos que decide este spike: (a) Heroku no ejecuta como root y el entrypoint oficial (s6 `/init`, `stage2-hook.sh` con `usermod`/`chown`) puede fallar; (b) Hermes recomienda ≥1 GB de RAM y Eco/Basic tienen 512 MB.

**Files:**
- Create: `Dockerfile`, `heroku.yml` (mínimos, se reemplazan en Task 3)

**Prerrequisito del usuario:** `brew install heroku/brew/heroku` y `heroku login` (interactivo; el usuario lo corre con `! heroku login`).

- [ ] **Step 1:** Elegir el tag estable más reciente `X.Y.Z` de `nousresearch/hermes-agent` en Docker Hub (no `canary`). Anotarlo en el design doc.
- [ ] **Step 2:** `Dockerfile` = `FROM nousresearch/hermes-agent:X.Y.Z` + `CMD ["gateway","run"]`. `heroku.yml`: `build: docker: worker: Dockerfile`.
- [ ] **Step 3:** `git init`, `heroku git:remote -a hermesagent`, `heroku stack:set container -a hermesagent`, `heroku config:set TELEGRAM_BOT_TOKEN=… TELEGRAM_ALLOWED_USERS=… COPILOT_GITHUB_TOKEN=… -a hermesagent`, `git push heroku main`, `heroku ps:scale worker=1:eco -a hermesagent`.
- [ ] **Step 4:** `heroku logs --tail -a hermesagent` — Esperado: el gateway conecta a Telegram y responde a un mensaje del usuario.
- [ ] **Step 5:** Si falla por permisos (root/usermod/`/opt/data` no escribible): probar `ENTRYPOINT` directo a `/opt/hermes/.venv/bin/hermes` con `HERMES_HOME=$HOME/.hermes` (o el binario que el `main-wrapper.sh` ejecuta). Registrar qué funcionó: **ese comando es el que usa Task 3.**
- [ ] **Step 6:** Medir memoria con `heroku logs --tail | grep -E "R14|R15|sample#memory"` (activar `heroku labs:enable log-runtime-metrics`) durante 3–4 mensajes. Resultado: memoria pico.
- [ ] **Step 7: Punto de decisión con el usuario.** Si hay R14/R15 o pico > 450 MB en Eco: reportar y preguntar si subir a Standard-2X (1 GB, ~50 USD/mes). No seguir sin respuesta.

### Task 2: Módulo de copias en Postgres

**Files:**
- Create: `sync/snapshot.py`, `sync/requirements.txt` (`psycopg[binary]>=3.2,<4`), `tests/test_snapshot.py`

**Interfaces (Produces):**
- `ensure_schema(conn) -> None` — crea `hermes_snapshots(id bigserial pk, created_at timestamptz default now(), sha256 text not null, size_bytes int not null, data bytea not null)` si no existe.
- `strip_secrets(zip_bytes: bytes) -> bytes` — devuelve el zip sin entradas cuyo nombre base sea `.env` o `auth.json` (en cualquier carpeta, incluidos perfiles).
- `save_snapshot(conn, zip_bytes: bytes, keep: int = 5) -> bool` — aplica `strip_secrets`; si el sha256 resultante es igual al de la última fila devuelve `False` sin insertar; si no, inserta, borra todo salvo las `keep` más recientes y devuelve `True`.
- `load_latest_valid(conn) -> bytes | None` — recorre filas de más nueva a más vieja y devuelve la primera que sea zip válido (`zipfile.ZipFile(...).testzip() is None`); `None` si no hay ninguna.
- CLI: `python -m sync.snapshot restore <out_zip>` (exit 0 y escribe el archivo, exit 3 si no hay copia) y `python -m sync.snapshot save <in_zip>` (exit 0 siempre que no haya excepción; imprime `saved`/`unchanged`; ante error de conexión imprime a stderr y exit 1). Lee `DATABASE_URL` del entorno; Heroku exige `sslmode=require`.

- [ ] **Step 1: Escribir tests** (usan una BD temporal en el Postgres local, `postgresql:///postgres` disponible en esta Mac; fixture crea y elimina una base `hermes_test_<uuid>`):
  - `test_strip_secrets_removes_env_and_auth` — zip con `.env`, `auth.json`, `profiles/x/.env`, `memories/MEMORY.md` → solo queda `memories/MEMORY.md`.
  - `test_save_then_load_roundtrip` — `save_snapshot` → `True`; `load_latest_valid` == `strip_secrets(original)`.
  - `test_save_unchanged_returns_false` — mismo zip dos veces → segunda devuelve `False`, 1 fila.
  - `test_keeps_only_last_5` — 7 zips distintos → 5 filas, las 5 más nuevas.
  - `test_load_empty_returns_none` — tabla vacía → `None`.
  - `test_load_skips_corrupt_latest` — insertar zip válido A y luego bytes `b"not a zip"` directo por SQL → devuelve A.
  - `test_cli_save_db_down_exits_1` — `DATABASE_URL=postgresql://127.0.0.1:1/x` → exit 1, mensaje en stderr.
- [ ] **Step 2:** `pytest tests -v` → FAIL (módulo no existe).
- [ ] **Step 3:** Implementar `sync/snapshot.py` con las firmas anteriores.
- [ ] **Step 4:** `pytest tests -v` → 7 PASS.
- [ ] **Step 5:** `git commit -m "feat(sync): guardar y restaurar copias de Hermes en Postgres"`

### Task 3: Entrypoint, imagen y despliegue

**Files:**
- Create: `bin/start.sh`, `config/config.seed.yaml`, `.dockerignore`
- Modify: `Dockerfile`, `heroku.yml`

**Interfaces (Consumes):** CLI de Task 2; comando de arranque de Hermes validado en Task 1 Step 5 (en adelante `$HERMES_CMD`).

`bin/start.sh` (bash, `set -uo pipefail`), en este orden:
1. `python -m sync.snapshot restore /tmp/restore.zip`; si exit 0 → `hermes import /tmp/restore.zip --force`; si exit 3 → arranque limpio; cualquier otro → log y arranque limpio **sin** guardar hasta que haya una restauración o arranque limpio exitoso (no pisar copias buenas por un fallo transitorio: si restore falló por conexión, reintentar 3 veces con 5 s antes de rendirse).
2. Escribir `$HERMES_HOME/.env` (modo 600) con las 4 Config Vars.
3. Si no existe `$HERMES_HOME/config.yaml`, copiar `config.seed.yaml` (`model.provider: copilot`, `model.default:` un modelo del catálogo Copilot que el implementador confirme con `hermes model`, fallback a provider `gemini` si la versión fijada soporta cadena de fallback; `database.journal_mode: delete`).
4. Lanzar `$HERMES_CMD gateway run &`, guardar PID.
5. Bucle en segundo plano: cada 300 s → `hermes backup -o /tmp/snap.zip` → `python -m sync.snapshot save /tmp/snap.zip` (errores solo se registran).
6. `trap` de SIGTERM: parar el bucle, enviar SIGTERM al gateway y esperar hasta 10 s, backup + save final, `exit 0`.
7. `wait` al gateway; si muere solo, hacer backup + save y salir con su código (Heroku lo reinicia).

`Dockerfile`: `FROM nousresearch/hermes-agent:X.Y.Z`; como root crear venv `/opt/sync` con `sync/requirements.txt`; copiar `sync/`, `bin/`, `config/`; `ENTRYPOINT ["/app/bin/start.sh"]`; ajustes de usuario/permisos según lo aprendido en Task 1.

- [ ] **Step 1:** Prueba local del script sin Docker: `HERMES_CMD` apuntando a un falso (`sleep 600`) y `hermes` falso que crea un zip → correr `bin/start.sh`, enviar `kill -TERM` → Esperado en log: `saved` o `unchanged` y salida en < 25 s.
- [ ] **Step 2:** `heroku addons:create heroku-postgresql:essential-0 -a hermesagent`; `heroku config:set GEMINI_API_KEY=… -a hermesagent`.
- [ ] **Step 3:** `git push heroku main`; `heroku logs --tail` → Esperado: "arranque limpio", gateway conectado, a los 5 min `saved`.
- [ ] **Step 4:** `heroku pg:psql -c "select id, created_at, size_bytes from hermes_snapshots"` → ≥1 fila; y `select count(*) from hermes_snapshots where ...` confirma (descargando la última y listando con `unzip -l`) que no hay `.env` ni `auth.json`.
- [ ] **Step 5:** `git commit -m "feat: entrypoint con restauración y guardado periódico de memoria"`

### Task 4: Aceptación end-to-end (con el usuario)

- [ ] **Step 1:** Desde el celular: "Recuerda que mi color favorito es X". Esperar respuesta.
- [ ] **Step 2:** `heroku ps:restart -a hermesagent`; logs muestran copia final al apagar y restauración al arrancar.
- [ ] **Step 3:** Preguntar "¿Cuál es mi color favorito?" → responde X.
- [ ] **Step 4:** Escribirle desde otra cuenta de Telegram → sin respuesta.
- [ ] **Step 5:** Escribir `README.md` corto en español: cómo ver logs, reiniciar, restaurar una copia anterior, cambiar de modelo. `git commit -m "docs: guía de operación"`.
