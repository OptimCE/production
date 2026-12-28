<p align="center">
  <img src="docs/logo.svg" alt="OptimCE logo" width="160">
</p>

# OptimCE — Production Deployment

[![Website](https://img.shields.io/badge/Website-optimce.be-2e7d32.svg)](https://www.optimce.be/en/)
[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](LICENSE)
[![en](https://img.shields.io/badge/lang-en-43a047.svg)](README.md)
[![fr](https://img.shields.io/badge/lang-fr-lightgrey.svg)](docs/README.fr.md)
[![de](https://img.shields.io/badge/lang-de-lightgrey.svg)](docs/README.de.md)
[![nl](https://img.shields.io/badge/lang-nl-lightgrey.svg)](docs/README.nl.md)

OptimCE is an open-source platform for managing renewable energy communities,
built for the Belgian energy-sharing context. It brings together a member CRM,
energy-sharing allocation keys and simulations, invoicing, document generation,
and a community news board, behind a single authenticated web application.
To learn more about the project, visit
[www.optimce.be](https://www.optimce.be/en/).

This repository is the **reference production deployment**: a Docker Compose
stack that runs the published OptimCE images (`ghcr.io/optimce/*`) together with
the API gateway, the identity provider, the reverse proxy, the databases, and
the backup jobs. Nothing is built here. For the development environment, where
the services are included as git submodules and built from source, see
[OptimCE/monorepo](https://github.com/OptimCE/monorepo).

## Quick Start

```bash
./docker-stack.sh start
```

On Windows, use `docker-stack.bat` with the same commands.

Before the first start, review `docker-compose/.env` and replace every
placeholder value — see [Configuration](#configuration).

## Available Syntaxes

| Format | File | Purpose |
|--------|------|---------|
| **YAML** | `docker-compose/docker-compose.yml` | Container orchestration |
| **JSON** | `docker-compose/keycloak/realm/prod-config.template.json` | Keycloak realm configuration |
| **JSON** | `docker-compose/crm-frontend-config/config.template.json` | Frontend runtime config |
| **YAML** | `docker-compose/krakend_config/krakend-builder.yaml` | KrakenD template-driven endpoint configuration |
| **Bash** | `docker-stack.sh` | Deployment automation |
| **NGINX Conf** | `docker-compose/nginx/conf-template.d/default-http.template.conf` | Reverse proxy routing (HTTP) |
| **NGINX Conf** | `docker-compose/nginx/conf-template.d/default-https.template.conf` | Reverse proxy routing (HTTPS) |

The `.template.` files are the committed sources. The `init` profile renders
them into their final form (`prod-config.json`, `config.json`,
`conf.d/default.conf`), which is why those outputs are listed in `.gitignore`.

## Services

| Service | Purpose | Access |
|---------|---------|--------|
| crm-frontend | Angular UI | http://localhost |
| crm-backend | Node.js API | http://localhost/api |
| crm-outbox-relay | crm-backend's image, its own process: publishes `crm_db.outbox_event` to NATS `core.evt.*` | internal |
| crm-export-worker | crm-backend's image, its own process: assembles the data exports (RGPD) into the `exports` bucket | internal |
| postgres | PostgreSQL — all five application databases | internal |
| postgres-init | One-shot provisioning of roles, databases and grants | internal |
| allocation-key-generation | Allocation-key generation API + worker | http://localhost/api/generation |
| simulation-key | Allocation-key simulation API + worker | http://localhost/api/simulation |
| news-board | News board API — posts & polls | http://localhost/api/news |
| billing | Invoicing API + worker | http://localhost/api/billing |
| administrative-document | Regulatory dossiers & forms API + worker | http://localhost/api/administrative-document |
| document-generation | NATS worker rendering invoice/statement PDFs | internal |
| notification-dispatch | Worker delivering queued email — the only sender | internal |
| keycloak | IAM/OIDC | http://localhost/keycloak |
| keycloak-db | PostgreSQL — Keycloak only, separate instance | internal |
| krakend | API Gateway | http://localhost/api |
| minio | S3-compatible storage | internal |
| nats | JetStream message broker | internal |
| redis | Realtime (SSE) ticket store and pub/sub bus | internal |
| best-address | Self-hosted BeSt Address register (FPS BOSA) — the address picker. ~1.7 GB RAM | internal |
| dso-lookup | Which network operator (GRD) serves an address — prefills the meter form; called by crm-backend only | internal |
| signature | In-app electronic signature API + seal worker (`signature` profile, started when `SIGNATURE_ENABLED=true`) | http://localhost/api/signature |
| live-data | Live Data annexe API + ingest worker + scheduler (`live-data` profile) | http://localhost/api/live, device enrolment at /api/live-public/enroll |
| mosquitto | MQTT broker for the live-data devices — TLS terminates here (`live-data` profile) | mqtts://${LIVE_DATA_BROKER_PUBLIC_HOST}:8883 |
| reverse-proxy | NGINX reverse proxy | http://localhost |

## Commands

```bash
./docker-stack.sh start           # Full stack
./docker-stack.sh start --no-pull # Skip image pulls
./docker-stack.sh stop            # Stop all (triggers automatic backup)
./docker-stack.sh restart         # Pull, stop, start (triggers automatic backup)
./docker-stack.sh pull            # Pull every image, the migrator's included; stops nothing
./docker-stack.sh migrate         # Apply pending migrations, then re-converge grants
./docker-stack.sh migrate --dry-run  # Report what is pending, change nothing (Postgres must be up)
./docker-stack.sh verify          # Prove database isolation and the CRM grants
./docker-stack.sh sync-realm      # Apply the kc-admin-api scope + social login providers + SMTP to the live realm
./docker-stack.sh survey-ean      # Report stored EANs that are not 18 digits (read-only)
./docker-stack.sh mqtt-cert       # Issue the MQTT broker's certificate, once (needs its DNS record)
./docker-stack.sh renew-certs     # Renew every certificate due; reload nginx and the broker (cron)
./docker-stack.sh help            # Show usage
```

`start` and `restart` also accept two timing options, used to give each layer
time to settle before the next one starts:

```bash
./docker-stack.sh start --wait-init 30     # Seconds to wait after the init profile (default: 10)
./docker-stack.sh start --wait-backend 30  # Seconds to wait after the backend profile (default: 10)
```

## Profiles

Docker Compose profiles control which services start:

| Profile | Services | Purpose |
|---------|----------|---------|
| `init` | swagger-doc-gen, generation-doc-gen, simulation-doc-gen, news-board-doc-gen, billing-doc-gen, administrative-document-doc-gen, live-data-doc-gen, signature-doc-gen, krakend-config, keycloak-config, nginx-config, crm-frontend-config, keycloak-group-id-mapper, keycloak-optimce-theme | One-shot config generators and provider downloads |
| `backend` | postgres, postgres-init, keycloak-db, keycloak, keycloak-healthcheck, crm-backend, crm-outbox-relay, crm-export-worker, allocation-key-generation (+ worker), simulation-key (+ worker), news-board, billing (+ worker), administrative-document (+ worker), document-generation, notification-dispatch, nats, redis, best-address, dso-lookup, minio, minio-init, krakend | Core infrastructure |
| `frontend` | reverse-proxy, certbot, crm-frontend | Web serving layer |
| `signature` | signature, signature-worker | The signature annexe (needs a seal and a TSA) — always combined with `backend` |
| `live-data` | mosquitto-certs, mosquitto-init, mosquitto, mosquitto-roles, live-data, live-data-worker, live-data-scheduler | The Live Data annexe and its MQTT broker — always combined with `backend` |
| `migration` | optimce-migrator | One-shot schema migrations, all six databases |
| `backup` | db-backup, keycloak-db-backup, mosquitto-backup | Database dumps and the broker's device credentials |
| `certs` | certbot-mqtt | The broker certificate's first issuance (`./docker-stack.sh mqtt-cert`) |

Default startup runs `init`, then `backend`, then `frontend`, then `signature` (only with
`SIGNATURE_ENABLED=true` in `.env`) and `live-data` — those last two **non-fatally**: a
failure is reported and leaves the rest of the platform running.
The `live-data` profile must always be combined with `backend` (its services gate on
`postgres-init`), and nothing outside it may depend on it.

**Use `./docker-stack.sh migrate`**, not the raw compose commands. It does the same
thing and then re-runs `postgres-init`, which is not optional: objects the migrator
creates arrive with no grant for the annexe roles until the matrix reconverges, and a
missing CRM grant is silent at runtime — the API returns 200 and the row never appears.
It re-converges even when the migrator fails, because each migration commits in its own
transaction, so a part-way failure leaves earlier ones applied and ungranted.

The `migration` profile must be combined with `backend`, since the migrator depends on
`postgres` and `postgres-init`. Underneath, the command runs:

```bash
docker compose --profile backend --profile migration pull optimce-migrator
docker compose --profile backend --profile migration run --rm --no-deps optimce-migrator --dry-run   # with --dry-run: stops here
docker compose --profile backend --profile migration run --rm optimce-migrator
docker compose --profile backend run --rm postgres-init
```

The migrator manages **six** databases and needs one URL for each — they are supplied by
the `optimce-migrator` block in `docker-compose.yml`, built from the role passwords
already in `.env`. It resolves the whole set up front and exits 1 on the first one it
cannot find, before opening a connection. **Pull this repo before pulling the image**: a
migrator release that adds a database ships its URL in the same commit.

Before migrating, stop `allocation-key-generation`, `allocation-key-generation-worker`,
`simulation-key` and `simulation-key-worker`. The annexe migrations take
`ACCESS EXCLUSIVE` on `generation` and `simulation`; with `lock_timeout` at its default
of 0, a worker holding an open transaction makes the migrator wait forever, and every
later query then queues behind the migrator.

## Databases

One PostgreSQL instance (`postgres`) holds all seven application databases, each
owned by its own login role, with `PUBLIC` unable to connect to any of them.
`keycloak-db` is deliberately a separate instance.

| database | owner role | owning service |
|----------|-----------|----------------|
| `crm_db` | `crm_svc` | crm-backend, optimce-migrator |
| `allocation_key_local` | `allocation_key_svc` | allocation-key-generation (+ worker) |
| `simulation_key_local` | `simulation_key_svc` | simulation-key (+ worker) |
| `news_board_local` | `news_board_svc` | news-board |
| `billing_local` | `billing_svc` | billing (+ worker) |
| `administrative_document_local` | `administrative_document_svc` | administrative-document (+ worker) |
| `live_data_local` | `live_data_svc` | live-data (+ worker, scheduler) — provisioned even when the profile does not run |
| `keycloak` | `postgres` | keycloak — **separate instance** |

An eighth role, `notification_dispatch_svc`, owns no database: notification-dispatch's
queue lives in the CRM schema so a producer's enqueue rides on its own transaction.

Each annexe service also reaches `crm_db` as a read-mostly consumer; what it may
write there is enforced by the database, not by convention. `postgres-init` runs
`docker-compose/postgres/provision/provision.sh` on every start to converge
roles, passwords, databases, ownership and grants — see
[`docker-compose/postgres/README.md`](docker-compose/postgres/README.md).

```bash
./docker-stack.sh verify   # prove the isolation and the CRM grant matrix
```

## Realtime (SSE) and maps

The notification bell and the module dashboards can be pushed to rather than polled.
The design has two legs, and only the second one is unusual:

1. **Mint** — `POST /api/notifications/realtime/ticket`, behind KrakenD like every other
   call, returns a single-use ticket with a short TTL.
2. **Stream** — `GET ${WEB_REALTIME_PATH}` (default `/realtime/stream`), which
   **bypasses the API gateway**. It has to: `EventSource` cannot send an `Authorization`
   header, so KrakenD's validator can never be satisfied, and KrakenD buffers and
   JSON-decodes with a 3000 ms global timeout. nginx proxies this one exact path
   straight to `crm-backend`, clearing the five gateway-trust headers so they cannot be
   forged on the way in. The ticket in `?t=` is the only credential.

`redis` holds the tickets and carries the pub/sub fan-out. It is deliberately not the
NATS broker: job dispatch must not lose messages, realtime is allowed to.

**`REALTIME_ENABLED` ships `false`.** With it false the ticket endpoint 503s,
`crm-backend` opens no Redis connection, every annexe `emit()` is a no-op, and the SPA
polls exactly as it did before. That is the rollout and the rollback both — flipping the
variable and running `docker compose --profile backend up -d` is the whole operation in
either direction.

> A realtime failure is **indistinguishable from a quiet system**: the pollers keep the
> UI correct, so "nobody complained" proves nothing. The signal is the startup log line —
> each of the nine producers logs `Realtime disabled — … publishes nothing` or
> `Realtime publisher ready — …`. An image built before the feature logs **neither**,
> while its environment variables look perfectly correct.

Two consequences worth knowing before the first deploy:

- **The reverse proxy now refuses to start unless `crm-backend` resolves.** nginx
  resolves `upstream` names at config load. Start `backend` before `frontend` —
  `docker-stack.sh` already does.
- `WEB_REALTIME_PATH` renders **both** the nginx location and the frontend's
  `config.json`, so they cannot drift. Leaving it empty renders `location =  {`, an
  nginx syntax error that takes the proxy down.

The map views (meters as pins, communities as commune zones) need coordinates on
`address`, which arrive as a CRM migration — not from this repo. `GEOCODING_MODE` ships
`LOCAL`, which never leaves the process; `REMOTE` additionally allows two free Belgian
public geocoders and is reachable only from `POST /geocoding/backfill`, which only the
operators listed in `GEOCODING_BACKFILL_OPERATORS` may run.

The **address picker** is a third source and a different shape: `best-address` is the
federal BeSt Address register run here as our own container, so it is the one address
lookup allowed on the inline write path — which is what upgrades a new meter's pin from
the commune centre to its actual roof. Three things to know before the first deploy:

- **It costs ~1.7 GB resident.** The address file is baked into the image, so the image
  reference *is* the dataset version (`YYYY-WW`, the ISO week of the extract) and a
  `docker pull` is the data refresh. `.github/renovate.json` carries the versioning rule
  that keeps that refresh arriving; without it Renovate misreads the tag and the register
  freezes at whatever week was pinned.
- **The pin expires.** The publisher keeps only the last ten weekly tags on Docker Hub,
  digests included. A host that holds the image keeps working; a new host, or one that
  pruned it, fails the whole pull. Move the pin at least every ten weeks, and check the
  disk first (about 6 GB unpacked).
- **Blanking `BEST_ADDRESS_URL` is the off switch — deleting the line is not.** Blank,
  the suggester is unbound and `GET /geocoding/suggest` answers `[]` rather than
  erroring. That silence is also how a broken deployment hides, so check
  `docker compose ps best-address` before believing the picker itself is at fault.
  Nothing gates on it: the API starts, and works, whether or not the register is up.

## Live data (MQTT)

The Live Data annexe ingests smart-meter telemetry over MQTT. It is the only part of the
platform with public infrastructure of its own, so it lives in its own `live-data` profile,
started **last and non-fatally**: whatever goes wrong there, the rest of the platform stays up.

- **The broker** (`mosquitto`, Mosquitto 2.1.2 pinned by digest — the 2.1 line is
  load-bearing) publishes **8883 only**, with TLS terminated inside it. The plaintext 1883
  listener is reachable only on the `mqtt` network (the API, the ingest worker, the roles job).
- **Its hostname is permanent.** `LIVE_DATA_BROKER_PUBLIC_HOST` (`mqtt.optimce.be`) is written
  into every device at enrolment and can never be changed remotely. It needs its own DNS
  record, its own certificate lineage (`./docker-stack.sh mqtt-cert`: RSA, chain pinned to
  ISRG Root X1, trusted until **2030-06-04** — the fleet's end-of-life date) and 8883/tcp open
  in the firewall.
- **Without a certificate the broker still starts**, with no device listener;
  `mosquitto-certs` says so in its log. That keeps a missing certificate from taking live-data
  down with it.
- **Renewal is not optional.** `./docker-stack.sh renew-certs` renews every lineage, reloads
  nginx, refreshes the broker's copy and restarts the broker only if it changed. Run it from
  cron (weekly); without it every device fails its handshake ~90 days in while the web app
  looks perfectly fine.
- **Device enrolment** (`POST /api/live-public/enroll`) is the platform's only unauthenticated
  API route: an exact nginx location strips the five gateway-trust headers, rate-limits per IP
  and caps the body at 4 KB.
- **Show it to managers last**: `ANNEX_CATALOG_ENABLE=live-data`, then
  `docker compose --profile backend up -d crm-backend`, once the profile is healthy.

Rotating its credentials, and restoring the broker (`DC` is
`docker compose -f docker-compose/docker-compose.yml --env-file docker-compose/.env --profile backend --profile live-data`):

- `LIVE_DATA_DB_PASSWORD`: edit `.env`, then `./docker-stack.sh restart`.
- `MQTT_INGEST_PASSWORD`: edit `.env`, then `$DC up -d` (re-asserted on every start).
- `MOSQUITTO_DYNSEC_PASSWORD` is stored in the broker **once**, at its first start: change
  it there first, then in `.env`, then `$DC up -d`.

  ```bash
  $DC exec mosquitto mosquitto_ctrl -h localhost -p 1883 -u optimce-admin -P 'OLD' \
    dynsec setClientPassword optimce-admin 'NEW'
  ```

- The devices' credentials, from a `mosquitto_dynsec_*.json` backup:

  ```bash
  $DC stop mosquitto
  $DC run --rm --no-deps --user 0 -v "$PWD/docker-compose/backups:/b:ro" --entrypoint sh mosquitto-init \
    -c 'cp /b/mosquitto_dynsec_YYYYMMDD_HHMMSS.json /mosquitto/data/dynamic-security.json && chown 1883:1883 /mosquitto/data/dynamic-security.json'
  $DC up -d
  ```

## Data export

« Exporter mes données » (any user) and the community export (its admins): a ZIP that
`crm-export-worker` assembles from one part per service, kept `EXPORT_RETENTION_DAYS` in
the MinIO bucket `exports` and downloaded through a short-lived signed link.

**The keys.** The ten `EXPORT_*_SECRET` and `EXPORT_SERVICES` are required: while one is
missing, compose refuses **every** command, `stop` and the backups included, and names it.
`.env.example` documents each one. This adds the secrets that are missing and keeps the
others; it also guards a last line without a newline, which a bare `echo >>` would glue to
the new one:

```bash
cd docker-compose
cp .env ".env.before-export-$(date +%Y%m%d%H%M)"
[ -n "$(tail -c1 .env)" ] && echo >> .env
for k in EXPORT_CRM_SECRET EXPORT_SIGNATURE_SECRET EXPORT_ADMINISTRATIVE_DOCUMENT_SECRET \
         EXPORT_BILLING_SECRET EXPORT_NEWS_BOARD_SECRET EXPORT_SIMULATION_KEY_SECRET \
         EXPORT_ALLOCATION_KEY_GENERATION_SECRET EXPORT_LIVE_DATA_SECRET \
         EXPORT_WORKER_SECRET EXPORT_DOWNLOAD_SECRET; do
  grep -q "^$k=" .env || printf '%s=%s\n' "$k" "$(openssl rand -hex 32)" >> .env
done
```

Then, with an editor, `EXPORT_SERVICES`: exactly the services that run here. One that is
listed but never answers fails every export after 3 × 30 minutes; one that runs but is not
listed is silently missing from every archive.

**The download host.** `MINIO_PUBLIC_ENDPOINT` must be `https://` and a name of its own, such as
`https://s3.<domain>`: nginx serves MinIO under exactly that host (since 2026-11-29; before,
always `s3.` + `DOMAIN_HOST`), and the links are
signed for it, and a browser blocks an http download started from the https app. The web
certificate must cover that name (`certbot certificates`); to add it:

```bash
docker compose -f docker-compose/docker-compose.yml --env-file docker-compose/.env --profile frontend \
  run --rm certbot certonly --webroot -w /webroot --cert-name <domain> --expand \
  -d <domain> -d s3.<domain> --agree-tos -m <email> --non-interactive
```

**The step-up.** An export needs a recent browser login, read from the token's `auth_time`.
A realm that existed before the signature annexe does not have that mapper (the import
skips an existing realm): *Client scopes → basic → Mappers → User Session Note*, note
`AUTH_TIME`, claim `auth_time`, type `long`, added to the access token. Without it every
request answers 401 35000.

**Deploying it.** crm-backend's image maps the new columns, so on an older schema every read
of a community fails: migrate before it starts, and run neither `start` nor `restart`
between its publication and the migration.

```bash
git pull                                  # then the keys above
docker compose -f docker-compose/docker-compose.yml --env-file docker-compose/.env \
  --profile init --profile backend --profile frontend --profile live-data --profile signature config -q
./docker-stack.sh pull                    # nothing is stopped if an image is missing
./docker-stack.sh stop
docker compose -f docker-compose/docker-compose.yml --env-file docker-compose/.env \
  --profile backend up -d postgres postgres-init
./docker-stack.sh migrate --no-pull --dry-run   # crm 21 and 22, nothing else
./docker-stack.sh migrate --no-pull
./docker-stack.sh start --no-pull
```

**Checking it.** `minio-init` does not hold the platform back when the export's storage
cannot be provisioned, so look:

- `docker compose … --profile backend logs minio-init | grep provision-exports`: ten
  `account export-… ready` lines, no `ERROR`;
- `crm-export-worker` is healthy;
- `grep -c '"endpoint": "/exports' docker-compose/krakend_config/krakend.json` and
  `grep -c x-auth-time` on the same file are not 0 (a 0: crm-backend's OpenAPI page was not
  republished yet; re-run the init profile and restart krakend once it is);
- one export of your own, to the end: `manifest.json` in the ZIP lists every service of
  `EXPORT_SERVICES` as done.

**Going back.** Migrations 21 and 22 only add two tables and two nullable columns: the
previous crm-backend image runs on them unchanged.

## Keycloak

### The realm sync

`--import-realm` creates the realm on an empty `keycloak-db` and **skips it
otherwise**, so nothing added to `prod-config.template.json` ever reaches the
live realm. `keycloak-realm-sync` (profile `realm-sync`, the last step of
`start`, or `./docker-stack.sh sync-realm` alone) applies what the live realm
needs, idempotently:

- the `kc-admin-api` default scope on `optimce-backend`. Since Keycloak 26.8.2
  the admin REST API refuses a token whose audience lacks it (401), and neither
  the upgrade nor an import attaches it to a custom client. Without it,
  crm-backend cannot create, rename or delete a community, nor change a role.
- the optional social login providers, from the `AUTH_IDP_*` keys in `.env`.
- the realm's display name, "OptimCE", only when it has none: Keycloak
  otherwise titles every login page and email with the technical name
  `optimce-realm`. A name set in the console is kept.
- Keycloak's SMTP server and the "forgot password" switch, from the
  `KEYCLOAK_SMTP_*` keys in `.env` (next section).

It logs in as a **master** realm administrator: `admin` with
`KEYCLOAK_BOOTSTRAP_ADMIN_PASSWORD` by default, or
`KEYCLOAK_SYNC_ADMIN_USERNAME` / `KEYCLOAK_SYNC_ADMIN_PASSWORD`. A failure is
reported and `start` exits non-zero, after everything else is up.

### Forgot password (Keycloak's own email)

Keycloak sends its emails itself and speaks SMTP only: the transport of
notification-dispatch, Brevo's API key included, does not reach it. It goes
through **Brevo's SMTP relay**, with the same sender (`EMAIL_FROM_ADDRESS`,
`EMAIL_FROM_NAME`, `EMAIL_REPLY_TO`):

```env
KEYCLOAK_SMTP_HOST=smtp-relay.brevo.com
KEYCLOAK_SMTP_PORT=587
KEYCLOAK_SMTP_USERNAME=<SMTP login>
KEYCLOAK_SMTP_PASSWORD=<SMTP key>
KEYCLOAK_SMTP_STARTTLS=true
```

The login and the key are in Brevo, "SMTP & API", tab SMTP. The API key
(`BREVO_API_KEY`) is another credential, which the relay refuses. If IP blocking
is on for SMTP keys (Security, Authorized IPs), authorize this server first.

Then `./docker-stack.sh sync-realm`: no restart. The sync writes the server and
turns the switch on, at every start, so a change made in the console under Email
is overwritten. With `KEYCLOAK_SMTP_HOST` empty it leaves both as they are. It
does not send anything: request a reset for your own account to check.

The emails use the `optimce` email theme, in the theme jar since v0.2.0; the
sync selects it on a realm that has none. With an older jar, Keycloak logs
`Failed to find EMAIL theme optimce` and sends its default email.

### Social login (optional)

Google, Microsoft and Facebook appear on the login page only when both their
`AUTH_IDP_<NAME>_CLIENT_ID` and `AUTH_IDP_<NAME>_CLIENT_SECRET` are set in
`.env` (block "Social login" of `.env.example`). Register this redirect URI with
each provider:

```text
https://<your domain>/keycloak/realms/optimce-realm/broker/<google|microsoft|facebook>/endpoint
```

Then `./docker-stack.sh sync-realm`. Emptying both values disables the provider
(it is never deleted, so the accounts linked to it survive). A social sign-in
whose email matches an existing account is only linked after the user follows a
link sent to that address (or, while Keycloak has no SMTP server, enters that
account's password). Google addresses are trusted as verified; Microsoft and
Facebook addresses are not.

Step-up logins (document signing, data export) go back through the provider for
a social account. Microsoft asks for its password again on signing (Keycloak
passes `prompt=login` on); the export step-up takes one click while the user is
still signed in there. Google shows its account chooser (one click while the
user is still signed in there): it refuses `prompt=login` and ignores `max_age`,
so the sync sets `select_account` on the Google provider and every Google
sign-in shows the chooser. Facebook supports
neither: one click while the user is signed in there.

### Upgrading Keycloak (26.5.5 → 26.8.2)

Why now: the 26.5.5 image ships a JDK with CVE-2026-114938 ("Java4Shell"), a
pre-authentication remote code execution on CPUs with `avx512vbmi`. Check the
host with `grep -m1 '^flags' /proc/cpuinfo | grep -qw avx512vbmi && echo EXPOSED`.
Until the upgrade is done, an exposed host can add
`JAVA_OPTS_APPEND=-XX:-UseBASE64Intrinsics` to the `keycloak` environment.

Keycloak migrates its database when it boots, and **there is no downgrade**: the
only way back is the dump taken before.

1. Check that the two releases this compose file downloads exist (both must
   answer 200):

   ```bash
   curl -fsIL -o /dev/null -w '%{http_code}\n' https://github.com/OptimCE/optimce-keycloak-theme/releases/download/v0.2.0/keycloak-theme-for-kc-all-other-versions.jar
   curl -fsIL -o /dev/null -w '%{http_code}\n' https://github.com/OptimCE/kc-groupid-mapper/releases/download/v1.0.1/kc-groupid-mapper-1.0.1.jar
   ```

2. `git pull`, then `./docker-stack.sh pull` (the platform keeps running).
3. Take a Keycloak dump you can name (`stop` takes one too):

   ```bash
   docker compose -f docker-compose/docker-compose.yml --env-file docker-compose/.env --profile backup run --rm keycloak-db-backup
   ls -l docker-compose/backups/keycloak_*.sql | tail -1
   ```

4. `./docker-stack.sh restart --no-pull`. The init profile replaces the mapper
   jar (the 1.0.0 one is removed) and the theme jar; Keycloak 26.8.2 migrates
   the database; the realm sync runs last.
5. Check:
   - `docker compose -f docker-compose/docker-compose.yml --env-file docker-compose/.env logs keycloak | grep -E 'migrated realm|ERROR|started in'`
     shows `migrated realm optimce-realm to 26.8.2`, no ERROR, `Keycloak 26.8.2 … started`.
   - the sync summary reads `kc-admin-api scope : attached to optimce-backend`
     (or `present on` when re-run).
   - `ls docker-compose/keycloak/providers/` holds ONE `kc-groupid-mapper-1.0.1.jar`
     and the theme jar.
   - the login page renders with the OptimCE theme, a user signs in, and an
     administrator can create a test community (that call is the one the scope
     unblocks).
   - The realm already had the `auth_time` and `acr` mappers added by hand; the
     upgrade keeps them.

Rollback (only before anyone has used the new version, or accept losing what
they did since the dump):

```bash
./docker-stack.sh stop
git checkout <previous commit>            # 26.5.5 digest, mapper 1.0.0, theme v0.0.4
compose="docker compose -f docker-compose/docker-compose.yml --env-file docker-compose/.env --profile backend"
$compose up -d keycloak-db
$compose exec -T keycloak-db psql -U postgres -d postgres -c 'DROP DATABASE keycloak WITH (FORCE)' -c 'CREATE DATABASE keycloak'
$compose exec -T keycloak-db psql -U postgres -d keycloak -v ON_ERROR_STOP=1 < docker-compose/backups/keycloak_<timestamp>.sql
./docker-stack.sh start --no-pull
```

Rehearsed on the dev data on 2026-11-29: migration 26.5.5 → 26.8.2, the realm
sync, a restore of a plain-SQL dump into an empty database, and 26.5.5 booting
on it again. Users, credentials, groups, memberships, roles, clients and the
signing keys came through byte-identical; the migration only adds
configuration (the `kc-admin-api` and `AuthnContextClassRef` scopes, the
organization admin roles, two client-registration policies).

## Automatic Backups

Backups run automatically before `stop` or `restart`. `db-backup` dumps every
application database plus the cluster-wide role definitions in one job;
`keycloak-db-backup` covers the separate Keycloak instance:

- Roles and passwords → `backups/globals_YYYYMMDD_HHMMSS.sql`
- CRM → `backups/crm_db_YYYYMMDD_HHMMSS.sql`
- Allocation-key → `backups/allocation_key_YYYYMMDD_HHMMSS.sql`
- Simulation-key → `backups/simulation_key_YYYYMMDD_HHMMSS.sql`
- News-board → `backups/news_board_YYYYMMDD_HHMMSS.sql`
- Billing → `backups/billing_YYYYMMDD_HHMMSS.sql`
- Administrative-document → `backups/administrative_document_YYYYMMDD_HHMMSS.sql`
- Live-data → `backups/live_data_YYYYMMDD_HHMMSS.sql`
- Signature → `backups/signature_YYYYMMDD_HHMMSS.sql`
- Keycloak → `backups/keycloak_YYYYMMDD_HHMMSS.sql`
- The MQTT broker's device credentials → `backups/mosquitto_dynsec_YYYYMMDD_HHMMSS.json`
  (`mosquitto-backup`). Not in any database, and losing it means re-enrolling every
  device by hand — treat it like the dumps: it holds every device's password hash.

The globals dump is not optional: role definitions and their password hashes live
in the instance, not in any single database, so a set of per-database dumps
without it cannot rebuild a working cluster.

A failing dump is reported but does not abort the others or block the shutdown.
Retention cleanup is not currently implemented; old backup files must be removed manually.

Manual backup:
```bash
docker compose -f docker-compose/docker-compose.yml --profile backup run --rm db-backup
docker compose -f docker-compose/docker-compose.yml --profile backup run --rm keycloak-db-backup
docker compose -f docker-compose/docker-compose.yml --profile backup run --rm mosquitto-backup
```

Backups are stored in `docker-compose/backups/`.

## Configuration

Edit `docker-compose/.env` to configure URLs, auth settings, and database credentials.

⚠️ **Important**: the values shipped in `docker-compose/.env` are placeholders
(`changeme…`, `admin`, `minioadmin`, `http://localhost`). Replace every one of
them — database passwords, `AUTH_CLIENT_SECRET`,
`KEYCLOAK_BOOTSTRAP_ADMIN_PASSWORD`, the MinIO root credentials, `DOMAIN` — before
exposing the stack to a network.

> Note: `docker-compose/krakend_config/krakend-builder.yaml` is the source template for KrakenD endpoint definitions. Update this file when changing upstream service hosts, realm-related variables, or adding new API endpoints.

### Vendored configuration

These paths hold config copied from the application repos. They are **not** baked into the
published images, so they must be kept in sync when the corresponding service changes:

| Path | Source | Consumed by |
|------|--------|-------------|
| `docker-compose/reference/regulators.json` | monorepo `reference/regulators.json` | `crm-backend`, `billing`, `billing-worker` (mounted read-only at `/app/reference`) |
| `docker-compose/reference/key-rules.json` | monorepo `reference/key-rules.json` | `crm-backend` (read beside `regulators.json`), `allocation-key-generation-worker`, `simulation-key-worker`: none of the three starts without it |
| `docker-compose/schemas/crm_db.sql` | monorepo `crm-backend/database_script/init.sql` | `postgres-init`, applied only to an **empty** database |
| `docker-compose/schemas/<annexe>.sql` | each annexe's `scripts/sql/schema.sql` | `postgres-init`, applied only to an **empty** database |
| `docker-compose/document-templates/billing/` | `billing/document-templates/billing/` | seeded into the `optimce-templates` bucket by `minio-init` |
| `docker-compose/document-templates/administrative-document/` | `administrative-document/document-templates/administrative-document/` | seeded into the same bucket by `minio-init` |
| `docker-compose/schemas/live_data_local.sql` | `live-data/scripts/sql/schema.sql` | `postgres-init`, applied only to an **empty** `live_data_local` — it embodies `schema_version` 4, which the live-data image's readiness check compares against |
| `docker-compose/minio/export/` | monorepo `minio/export/` (byte-identical, LF) | `minio-init`: the data export's `exports` bucket, lifecycle and MinIO accounts (`provision.sh`, bash) |
| `docker-compose/mosquitto/mosquitto.conf` | monorepo `mosquitto/config/mosquitto.conf`, **except the listeners** (production adds the TLS one through `include_dir`) | `mosquitto` |
| `docker-compose/keycloak/realm-sync/sync-realm.sh` | monorepo `keycloak/realm-sync/sync-realm.sh` (byte-identical, LF) | `keycloak-realm-sync`: the kc-admin-api scope, the social login providers and Keycloak's SMTP on the live realm |

The files under `docker-compose/schemas/` are disaster-recovery baselines, not
migrations: `postgres-init` applies one only when its database has no table at
all. `crm_db.sql` in particular is the v0 baseline — the live CRM schema is
carried forward by the `migration` profile, and re-applying the baseline would
destroy data (it opens with `DROP SCHEMA public CASCADE`), which is exactly what
the guard prevents.

> **`crm_db.sql` tracks `crm-backend/database_script/init.sql`, never
> `crm-backend/tests/sql/init.sql`.** The development stack mounts the latter, and it is
> the same schema plus 72 fixture `INSERT`s — fake addresses, users, communities and
> meters — and eight `ALTER TABLE … RESTART WITH 10` sequence resets. Copying the wrong
> one seeds fake tenants into a freshly built production CRM.

An annexe's `schema.sql` self-inserts a `schema_version` row for **every version it
already embodies**, so a fresh install lands at that annexe's current version and the
migrator correctly reports nothing pending. That is the property that makes a
rebuild-from-empty and a migrated database converge — and it only holds while these
files are actually in sync with the monorepo.

`crm-backend` and `billing` both **fail to start** if `regulators.json` is missing or unreadable —
there is no fallback path. Marking an additional regulator `active` also requires a matching billing
regime inside the billing image, or `billing` will crash-loop on its startup parity check.

### Adding a new annex service

1. Add a `<service>-doc-gen` one-shot to the `init` profile pointing at the service's published
   `https://optimce.github.io/<repo>/swagger.yml`, and list it in `krakend-config.depends_on`.
2. Add the service block to `krakend_config/krakend-builder.yaml` with its **container** port —
   note this is not always 8000 (`allocation-key-generation` listens on 8002 in its production
   image).
3. Add the runtime service. Its database is **not** a new container: add a role to
   `postgres/provision/00-roles.sql`, a row plus a `GRANT CONNECT` to
   `10-databases.sql`, a line to the `DATABASES` registry in `provision.sh`, and a
   `./schemas/<database>.sql` mount on `postgres-init`. Gate the service on
   `postgres-init: condition: service_completed_successfully`, give it the
   `database` network, and pin its four pool variables.
4. Extend `postgres/verify/isolation.sh` and `postgres/verify/positive-writes.sh`,
   or the new privilege boundary is undefended. `db-backup` picks the database up
   from its own loop — add it there too.
5. Switch its catalogue entry on. The entry lives in crm-backend's
   `config/annexes-services.json`, baked into the image every deployment shares, so it
   ships `"defaultEnabled": false` until the service runs everywhere — an entry that is
   on by default is offered to managers wherever the image runs, service or not. Opt in
   here with `ANNEX_CATALOG_ENABLE=<feature>` in `.env`, then
   `docker compose --profile backend up -d crm-backend`. Only name a feature the
   image's catalogue contains: an unknown name refuses the boot
   (`annexes_services:catalog_overrides` in the log). The set actually served is logged
   once at boot as `annexes_services:catalog_loaded`.

### Internal services are not annexes

`best-address` and `dso-lookup` are **internal**: crm-backend is their only caller, over
a network of their own, and no gateway route leads to them. None of the five steps above
applies. An internal service has no doc-gen, no `krakend-builder.yaml` entry, no
`ANNEX_CATALOG_*` entry (naming one there refuses crm-backend's boot) and no database.
It is a runtime block in the `backend` profile, a dedicated network shared with
crm-backend only, and a URL variable on crm-backend whose blank value is the off switch.
(`dso-lookup` also joins `opentelemetry` for its telemetry, where the annexe services
can resolve it too; it serves only public, read-only reference data.)

`dso-lookup`'s data (a `belgian-dso-map` release) is baked into its image, so pulling
`ghcr.io/optimce/dso-lookup:main-prod` is the data refresh. A new release arrives as the
weekly bump PR in `OptimCE/dso-lookup` and is reviewed there like any code change. The
GHCR package must be public, since this deployment pulls anonymously, and it must be
pullable **before** this compose file reaches the host: `./docker-stack.sh start` pulls
the whole `backend` profile and stops at the first image it cannot pull. Check with an
anonymous `docker pull ghcr.io/optimce/dso-lookup:main-prod` first.

**First deployment of the GRD prefill.** The release that introduces `dso-lookup` also
brings CRM migration 014 (`meter_data.grd_source`, `grd_data_version`, and the rewrite of
the legacy `grd` display names to the stable ids, "ORES" → `ores`). The new crm-backend
needs it **before** it starts: TypeORM selects every entity column, so on the old schema
every meter read answers 500. `./docker-stack.sh start` and `restart` never migrate, and
`migrate` takes no backup, so deploy with a full stop, in this order, from the repository
root:

1. Pull everything while the old stack still runs. An image that cannot be pulled then
   stops the deploy before anything has changed:

   ```bash
   DC="docker compose -f docker-compose/docker-compose.yml --env-file docker-compose/.env"
   P="--profile init --profile backend --profile frontend"
   $DC $P pull
   ./docker-stack.sh migrate --dry-run   # pulls the migrator; lists every "would apply"
   ```

2. `./docker-stack.sh stop` backs up every database, then takes the stack down. A failed
   backup job is only reported, so check that the newest `crm_db_*` and `billing_*`
   dumps exist and are not empty before going on.
3. `./docker-stack.sh migrate --no-pull`, then `./docker-stack.sh verify`. With the stack
   down nothing holds a lock on `meter_data`, and no old service image runs against a
   migrated table (billing's migration 3, if still pending, must not run while an older
   billing image serves). 014's rewrite is not undone by any rollback; its header holds
   a read-only report query to run before and after. Its first run also bumps
   `meter_data.updated_at` on every rewritten row.
4. `./docker-stack.sh start --no-pull --wait-init 60`. `--no-pull` keeps the images
   pulled in step 1; the longer wait lets the `init` profile finish regenerating the
   gateway configuration before KrakenD starts.
5. Check the gateway. The `/dso/*` routes reach KrakenD through crm-backend's swagger on
   GitHub Pages (published by its `update-documentation.yml` after the merge), so
   `krakend.json` must now contain them; KrakenD reads it only at start:

   ```bash
   grep -c '"endpoint": "/dso/' docker-compose/krakend_config/krakend.json   # 2
   # 0: Pages still served the old swagger. Regenerate (re-runs the doc-gens), grep again:
   $DC $P run --rm -T krakend-config
   $DC $P exec -T krakend krakend check -t -c /etc/krakend/krakend.json
   $DC $P restart krakend
   $DC $P exec -T reverse-proxy nginx -s reload
   ```

   Until then the gateway answers 404 on `/dso/*` and the meter form treats it as
   "lookup unavailable": nothing breaks, the GRD is simply not prefilled.

To switch the prefill off without a redeploy, blank `DSO_LOOKUP_URL=` in `.env`, run
`$DC $P up -d --no-deps crm-backend`, then reload nginx (it resolves crm-backend once, at
start).

## Contributing

Contributions are welcome! Please read the
[contributing guidelines](CONTRIBUTING.md) and our
[Code of Conduct](CODE_OF_CONDUCT.md) before opening an issue or pull request.

## Security

To report a security vulnerability, please follow the
[security policy](SECURITY.md) — do not open a public issue.

## License

This project is licensed under the [Apache License 2.0](LICENSE).
