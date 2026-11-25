# Hermes Agent en Heroku — Diseño

Fecha: 2026-11-25

## Intención
Tener Hermes Agent (Nous Research) corriendo 24/7 en Heroku, al que el usuario le da
instrucciones desde Telegram en el celular, usando sus suscripciones de IA (Copilot Pro,
Gemini), y que **no pierda su memoria** aunque Heroku reinicie el contenedor.

## Objetivos
- Servicio siempre activo; si se reinicia, vuelve solo y con su memoria.
- Control desde Telegram, **solo** por el usuario (lista blanca por ID).
- Modelos: GitHub Copilot (principal) y Gemini vía API key de AI Studio (alternativo).
- Memoria, habilidades y sesiones persistidas fuera del disco efímero de Heroku.

## No-objetivos
- Acceso a archivos del Mac del usuario.
- Automatización de navegador (Chromium no cabe en 512 MB).
- Login OAuth de Gemini (`google-gemini-cli`): riesgo de violar políticas de Google y reportado como roto.

## Anti-objetivos (sería un fracaso aunque "funcione")
- Que cualquier otra persona pueda darle órdenes al bot.
- Que tokens/secretos queden guardados en la base de datos o en git.
- Que una copia corrupta borre la memoria sin forma de volver atrás.

## Restricciones
- Heroku: disco efímero, reinicio al menos cada 24 h y en cada deploy, 30 s de gracia tras SIGTERM.
- Dyno Eco: 512 MB RAM, 1000 h/mes compartidas en la cuenta (alcanza para 1 dyno 24/7).
- Copilot solo acepta tokens `gho_`, `ghu_` o PAT fine-grained `github_pat_` con permiso "Copilot Requests" (no `ghp_`).
- Costo estimado: ~10 USD/mes (Eco 5 + Postgres Essential-0 5).

## Enfoques considerados
| Opción | Ventaja | Desventaja |
|---|---|---|
| A. Supabase Storage | Gratis, archivos en almacenamiento de archivos | Otro servicio aparte |
| **B. Heroku Postgres (elegida)** | Todo dentro de Heroku, un solo panel | +5 USD/mes; archivos dentro de una BD |
| C. Repo privado GitHub | Gratis | Datos personales/tokens en historial git |

El usuario eligió **B**.

## Diseño
**Despliegue:** contenedor Docker (`heroku.yml`, stack `container`), proceso `worker`
(Telegram usa long polling, no necesita puerto web). Versión de Hermes fijada.

**Secretos:** solo en Config Vars de Heroku (`TELEGRAM_BOT_TOKEN`, `TELEGRAM_ALLOWED_USERS`,
`COPILOT_GITHUB_TOKEN`, `GEMINI_API_KEY`, `DATABASE_URL`). En cada arranque se genera
`~/.hermes/.env` desde ellas; ese archivo **se excluye** de la copia.

**Persistencia en Postgres:**
- Tabla `hermes_snapshots(id serial, created_at timestamptz, sha256 text, data bytea)`.
- Se usa el comando nativo `hermes backup` (zip; ya copia SQLite de forma consistente y excluye cachés)
  y se restaura con `hermes import --force`. Antes de subir se quitan `.env` y `auth.json`.
- Riesgo detectado: la doc de Hermes pide ≥1 GB RAM; Eco tiene 512 MB. Se mide en el spike (Task 1)
  y, si no cabe, el usuario decide si subir a Standard-2X (~50 USD/mes).
- Se conservan las **últimas 5 copias** para poder volver atrás.

**Ciclo de vida (entrypoint):**
1. Arranque: descargar la copia más reciente y descomprimir en `~/.hermes`; si no hay, arrancar limpio.
2. Escribir `.env` y `config.yaml` base (proveedor Copilot, fallback Gemini) si no existen.
3. Lanzar `hermes gateway` en primer plano.
4. Bucle en segundo plano: cada 5 min, empaquetar; si el sha256 cambió, subir nueva copia.
5. Al recibir SIGTERM: detener el gateway, subir copia final (< 25 s), salir.

**Seguridad:** el gateway solo atiende `TELEGRAM_ALLOWED_USERS`; mensajes de otros se ignoran.

## Lo que el usuario debe aportar
- Cuenta Heroku con método de pago y Heroku CLI.
- Bot de Telegram (token de @BotFather) y su ID numérico de Telegram (@userinfobot).
- PAT fine-grained de GitHub con permiso "Copilot Requests".
- API key de Google AI Studio.

## Criterios de aceptación
1. Desde el celular, Hermes responde por Telegram.
2. Se le pide recordar algo → `heroku ps:restart` → lo sigue recordando.
3. Un mensaje desde otra cuenta de Telegram no recibe respuesta.
4. `heroku logs` muestra la subida de copia al apagar y la restauración al arrancar.

## Queda a criterio del implementador
- Lenguaje del script de sync (bash + `psql` o Python), rutas exactas a excluir según la
  estructura real de `~/.hermes` en la versión fijada, nombres de variables que Hermes lea.
