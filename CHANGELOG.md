# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed (the release of 2026-12-28: optional fields, past dates, date corrections, consumption files)

Every image below is a floating `:main` tag: nothing to bump in this repository.

- **crm-backend** (API, `crm-outbox-relay`, `crm-export-worker`): a member and a meter
  need only their core, a missing field is a warning; a record still to come can be
  edited; meters and records can be dated in the past, and a meter can join an
  operation as already authorised by the grid operator; a date already announced is
  announced again with a `correction_id`; an operation's territory follows its type;
  ORES's monthly files import; `POST /sharing_operations/consumptions/normalize`; the
  conformity of allocation keys (entry below). `GET /meters?located=false` no longer
  lists the meters of other communities.
- **administrative-document** (API and worker, always together): a meter's moves are
  filed as the CRM makes them, a corrected date gets a corrective draft and a deferred
  change stays deferred, one row per stay in the CRM's `regulatory_link_status`, and
  its audit lines wait in a local outbox until they reach the CRM; `key_description/v2`
  (entry below). Its own CHANGELOG lists what an operator may meet afterwards.
- **simulation-key, allocation-key-generation** (API and worker): a column mapping for
  uploaded files and coded file errors; standard keys (entry below).
- **crm-frontend**: the screens of all the above, and `/email/logo.png`, the logo the
  emails show.
- **notification-dispatch**: the Brevo suppression list stays current after the first
  pass; OptimCE's logo and green in every email.

Databases:

- optimce-migrator `optimce-crm` **23 to 28**: the territory (23), the suppression list
  repaired (24, data only), optional member fields (25) and meter fields (26), one row
  per stay in `regulatory_link_status` with a four-column unique key and the alignment
  of `meter_data` kept to the stay (27), `audit_log.idempotency_key` (28). Each takes a
  5 s `lock_timeout`. Also `administrative-document` **7 and 8**, `simulation-key`
  **3 and 4**, `allocation-key` **4**.
- `schemas/crm_db.sql` (crm-backend's `init.sql`), `administrative_document_local.sql`,
  `simulation_key_local.sql` and `allocation_key_local.sql` re-vendored. They serve a
  fresh install only.
- `postgres/verify/`: the annexe writes an audit entry twice with one idempotency key
  and gets one row; it upserts its episode on the four-column key; `episode_no` is
  among the columns it may not rewrite. No grant changes in this part.

**Before the deploy**, read only, from the root of the repository:

```bash
DC="docker compose -f docker-compose/docker-compose.yml --env-file docker-compose/.env --profile backend"
$DC exec -T postgres psql -U postgres -d crm_db < docker-compose/postgres/verify/key-conformity-survey.sql
# Operations of type 1 or 2 already on several communes: they stay as they are, and
# the rule applies only when their territory is edited.
$DC exec -T postgres psql -U postgres -d crm_db -c "SELECT so.id, so.name, so.type, count(*) FROM sharing_operation so JOIN sharing_operation_municipality som ON som.id_sharing_operation = so.id WHERE so.type IN (1, 2) GROUP BY so.id HAVING count(*) > 1"
# Starting states nobody has answered yet (the new annexe takes their photo again):
$DC exec -T postgres psql -U postgres -d administrative_document_local -c "SELECT id_community, baseline_json->>'on' FROM module_activation WHERE disabled_at IS NULL AND baseline_json IS NOT NULL AND baseline_confirmed_at IS NULL"
```

**Order.** `$DC` as above. No `./docker-stack.sh start`, `restart` nor `migrate` before
step 11: `start` and `restart` pull and start every image at once, and all three run
`postgres-init`, which must come last (it withdraws a privilege the allocation-key-generation
of before still uses). This order replaces the separate orders of the two entries below,
which ship in this release.

1. Bring this repository's changes to the host (`git pull`, or by hand). Keep the images
   that run today under a tag of their own, for a rollback (the tags pulled are floating):
   `for i in crm-backend:main crm-frontend:main administrative-document:main-prod administrative-document:main-worker allocation-key-generation:main-prod allocation-key-generation:main-worker allocation-key-simulation:main-prod allocation-key-simulation:main-worker notification-dispatch:main-worker migrator:main; do docker tag ghcr.io/optimce/$i ghcr.io/optimce/$i-before-2026-12-28; done`
   (`crm-backend:main` becomes `crm-backend:main-before-2026-12-28`, and so on), then
   `./docker-stack.sh pull` (it stops nothing).
2. Upload `key_description/v2`: `$DC run --rm --no-deps minio-init`; its output must
   name both files of `v2`.
3. Stop the administrative annexe: `$DC stop administrative-document administrative-document-worker`.
   The core's events wait in the durable stream. **From here, no annexe of before may
   run**: once migration 27 has given `regulatory_link_status` its four-column key, every
   badge write of the old annexe fails.
4. Migrator, all databases, without `postgres-init`:
   `$DC --profile migration run --rm --no-deps optimce-migrator --dry-run` must list
   exactly crm 23 to 28, administrative-document 7 and 8, simulation-key 3 and 4,
   allocation-key 4; then the same command without `--dry-run`. A `lock timeout` stops
   one database after the versions before it: run it again.
5. administrative-document, API and worker together:
   `$DC up -d --no-deps administrative-document administrative-document-worker`.
6. crm-backend: `$DC up -d --no-deps crm-backend crm-outbox-relay crm-export-worker`, then
   `$DC exec -T reverse-proxy nginx -s reload` (nginx resolves crm-backend once).
7. The key services: `$DC up -d --no-deps simulation-key simulation-key-worker allocation-key-generation allocation-key-generation-worker`.
8. The gateway: `$DC --profile init run --rm -T krakend-config`. The new
   `docker-compose/krakend_config/krakend.json` must name
   `/sharing_operations/consumptions/normalize`, `/keys/conformity` and
   `/generation/generation/{p1}`, and no longer `/generation/save` (if not, GitHub Pages
   still serves an older swagger: wait, run it again). Then
   `$DC exec -T krakend krakend check -t -c /etc/krakend/krakend.json && $DC restart krakend`.
9. crm-frontend: `$DC --profile frontend up -d --no-deps crm-frontend`, then the nginx
   reload of step 6. Between steps 7 and 9 the frontend of before cannot save a
   generated key (the new allocation-key-generation no longer does it): keep that
   window short.
10. notification-dispatch, after the frontend that serves its logo:
    `$DC up -d --no-deps notification-dispatch`.
11. `$DC run --rm postgres-init`, then `./docker-stack.sh verify` (0 failed).

Afterwards:

```bash
$DC exec -T postgres psql -U postgres -d crm_db -c "SELECT max(version) FROM schema_version"          # 28
$DC exec -T postgres psql -U postgres -d crm_db -c "SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conname = 'uq_regulatory_link_episode'"   # four columns
$DC exec -T postgres psql -U postgres -d administrative_document_local -c "SELECT max(version) FROM schema_version"   # 8
$DC exec -T postgres psql -U postgres -d administrative_document_local -c "SELECT count(*), min(occurred_at) FROM audit_outbox"   # 0, or a line of the last seconds
```

Events the old annexe refused while a community had turned the module off and on
before answering its starting state are on the DLQ: the new annexe takes them, replay
them in order.

**Rollback.** Every migration is additive and the images of before run on the new
schema, but for three things:

- The administrative annexe of before cannot write on the four-column key. While no row
  has `episode_no > 1` (`SELECT count(*) FROM regulatory_link_status WHERE episode_no > 1`),
  put the three-column key back, as `crm_svc`:
  `ALTER TABLE regulatory_link_status DROP CONSTRAINT uq_regulatory_link_episode, ADD CONSTRAINT uq_regulatory_link_episode UNIQUE (id_dossier_origin, subject_type, subject_ref)`;
  and in `administrative_document_local`, remove the steps of the starting states nobody
  answered, which it does not know: `DELETE FROM change WHERE status = 1 AND payload_json ? 'baseline'`.
  With migration 7 in force, it also fails a key description with a pro rata consumer.
- The allocation-key-generation of before saves the keys it generates itself: give
  `allocation_key_svc` back INSERT on `allocation_key`, `iteration` and `consumer`, as
  `crm_svc`, and leave `postgres-init` alone until the new image is back.
- The crm-backend of before answers 500 on a member or a meter recorded since without
  an address.

Then, for each service to roll back, put its old image back under the tag the compose
file names and recreate it, without pulling: for instance
`docker tag ghcr.io/optimce/crm-backend:main-before-2026-12-28 ghcr.io/optimce/crm-backend:main`,
then `$DC up -d --no-deps crm-backend crm-outbox-relay crm-export-worker`.

### Fixed (« -100 % » in the key description)

- **`key_description/v2`** vendored into `document-templates/administrative-document/`,
  byte-identical to the submodule's; `v1` stays, for the pieces already sent. A
  consumer served pro rata reads « Dynamique au prorata » where v1 printed « -100 % »,
  and an iteration shows the share of the injection still available that it hands out.
- **Order of the rollout.** The new administrative-document API sends that word, and v1
  formats every part as a number: on v1, generating a key description with a pro rata
  consumer **fails**. No `start` nor `restart` before step 2: both pull the new image
  and start it, and neither migrates.

  ```bash
  DC="docker compose -f docker-compose/docker-compose.yml --env-file docker-compose/.env --profile backend"
  ```

  1. Bring the two files of `key_description/v2` to the host (`git pull`, or by hand) and
     check them: `sha256sum` gives `c6e8fa90…` for `manifest.json`, `594e4842…` for
     `template.html`. Upload the bundle: `$DC run --rm --no-deps minio-init`. It exits 0
     even when a copy fails: its output must name both files.
  2. Migrator, administrative-document **v7**. It closes v1, opens v2 and moves the pieces
     not sent yet to v2; a sent piece keeps v1. It creates no object, so no grant to
     re-converge, and it can run alone:
     `$DC --profile migration pull optimce-migrator`, then
     `$DC --profile migration run --rm --no-deps optimce-migrator --database administrative-document`.
  3. **Right after**, the new API: `$DC pull administrative-document`, then
     `$DC up -d --no-deps administrative-document`. Between 2 and 3, v2 refuses the
     « -100 » the old API still sends for a pro rata consumer.
- A draft generated before still prints « -100 % », and so would its final version, which
  reuses the draft's data: regenerate it.

### Added (whether an allocation key is standard)

- **`docker-compose/reference/key-rules.json`**, the regulators' rules about
  allocation keys, copied from the monorepo. crm-backend and the two key workers
  read it, and **none of the three starts without it**. The workers get the
  `./reference` mount and `KEY_RULES_CONFIG_PATH`; crm-backend finds the file
  beside `regulators.json`.
- `allocation_key_svc` loses INSERT on `allocation_key`, `iteration` and
  `consumer`: a generated key is now saved by crm-backend, which evaluates it.
- **Order of the rollout.** Before anything: read-only, evaluate the existing keys
  (`docker-compose/postgres/verify/key-conformity-survey.sql`).
  `postgres-init` must run LAST: it withdraws the write privilege the old
  allocation-key-generation still uses. `./docker-stack.sh migrate`, `start` and
  `restart` all run it, so none of them before step 6: until crm-backend and
  crm-frontend are up to date, saving a generated key would fail (nothing else would).
  `migrate --dry-run` runs it too with the `docker-stack.sh` of before this release
  (see « `migrate --dry-run` » below).
  `$DC` is the shortcut defined in the `key_description/v2` entry above.
  1. `git pull` brings `key-rules.json`.
  2. Migrator, simulation-key **v3 and v4** and allocation-key **v4**. They create no
     table, so there is no grant to re-converge, and the migrator runs alone:
     `$DC --profile migration pull optimce-migrator`, then
     `$DC --profile migration run --rm --no-deps optimce-migrator --database simulation-key`
     and the same with `--database allocation-key`. To see what is pending first, add
     `--dry-run` to that command. The images running today ignore the new columns; the
     new ones fail without them.
  3. crm-backend, then the gateway configuration (`POST /keys/conformity`,
     `GET /keys/conformity/rules`, no more `POST /generation/save`).
  4. crm-frontend: it saves a generated key through crm-backend.
  5. simulation-key and allocation-key-generation, API and worker. Steps 3 to 5 restart
     services one at a time: `$DC pull <service>`, then `$DC up -d --no-deps <service>`.
  6. Last, `$DC run --rm postgres-init`, which withdraws the write privilege, then
     `./docker-stack.sh verify`.
- The figures of a new simulation change for a key that uses the pro rata after the
  first iteration, or whose first iteration hands out less than 100 %. Results
  already stored are unchanged, and the app says how they were computed.

### Fixed (`migrate --dry-run` changes nothing)

- **`./docker-stack.sh migrate --dry-run`** (and `docker-stack.bat`) ran `postgres-init`
  again before its report: `compose run` starts the finished one-shots the migrator
  depends on. A report could therefore change the grants. It now runs with `--no-deps`.
  Postgres must already be up, as every runbook here has it; if it is not, the report
  fails, says so and starts nothing. `migrate` itself is unchanged.

### Fixed ("forgot password")

- **Users can reset their password.** The switch was off on the live realm: the
  realm template turned it on in July, after the realm was created, and an
  import skips an existing realm. `keycloak-realm-sync` now writes Keycloak's
  SMTP server and the switch from the new `KEYCLOAK_SMTP_*` keys. **Add them to
  `.env`** (README, "Forgot password": Brevo's SMTP relay, an SMTP key, not the
  API key), then run `./docker-stack.sh sync-realm`. Without them nothing changes.
  With them, linking a social account to an existing one goes through an emailed
  link instead of that account's password.
- **Keycloak's emails look like the app's.** Theme v0.1.0 → **v0.2.0**, which
  adds an email theme. `keycloak-optimce-theme` must declare it when it rewrites
  `META-INF/keycloak-themes.json` (`"types":["login","email"]`), or Keycloak
  ignores it. Rollout: run that one-shot, restart Keycloak, `sync-realm`.
  The app's emails get the same logo and green with the next notification-dispatch
  image. Their logo is `<DOMAIN>/email/logo.png`: deploy crm-frontend first.

### Removed (the pre-consolidation volumes)

- The declarations of `crm_db_data`, `allocation_key_db_data`,
  `simulation_key_db_data`, `news_board_db_data` and `billing_db_data`, kept
  as the rollback of the database consolidation. No service has used them
  since, and every CRM migration since then ran on the unified instance only,
  so they could no longer roll anything back. Removing a declaration does not
  delete the volume: on a host that still has them, archive them first, then
  `docker volume rm docker-compose_<name>`.

### Added (a rate limit on password reset emails)

- **nginx, Keycloak's "forgot password" form:** ten resets at once per client
  address, then one a minute, answered **429** beyond. Each one sends a real email
  through the Brevo account of the notifications, and the form is public. Only the
  `POST` of `/keycloak/realms/<realm>/login-actions/reset-credentials` is counted,
  the one request that sends (checked on Keycloak 26.8.2). The login page, its
  assets, the tokens and opening the form are not limited.
- It slows one address down to about 1 400 emails a day; it does not stop a flood
  from many addresses.
- **Before relying on it, check the address nginx sees**, as for the API limit
  below: if every client shows up with one 172.x address, ten resets and then one a
  minute is the whole platform's allowance. Rollout: re-run `nginx-config`, then
  `nginx -t` and `nginx -s reload` in the reverse proxy.

### Changed (Keycloak 26.8.2; optional social login)

Deploy order, checks and rollback: README, "Upgrading Keycloak". Keycloak
migrates its database at boot and cannot go back: take the dump first.

- **Keycloak 26.5.5 → 26.8.2** (`quay.io/keycloak/keycloak:26.8.2@sha256:7e66a96e…`):
  the first image whose JDK (21.0.13.1) fixes CVE-2026-114938 ("Java4Shell").
  `KEYCLOAK_IMPORT` dropped (nothing reads it).
- **Mapper 1.0.0 → 1.0.1** (built against the 26.8.2 SPI, release `v1.0.1`).
  `keycloak-group-id-mapper` now downloads to a temp name, then removes every
  other `kc-groupid-mapper-*.jar` from `keycloak/providers/`: two versions there
  would register the same provider id twice.
- **Theme v0.0.4 → v0.1.0**: Keycloakify 11.16.4, the theme is natively named
  `optimce` (the rename in `keycloak-optimce-theme` is now a no-op), and the
  login page renders the realm's enabled social login providers.

### Added

- **`keycloak-realm-sync`** (profile `realm-sync`, last step of `start`, and
  `./docker-stack.sh sync-realm`): runs the vendored
  `keycloak/realm-sync/sync-realm.sh` in the Keycloak image against the live
  realm. It attaches the `kc-admin-api` default scope to `optimce-backend` -
  **required**: since 26.8.2 the admin API answers 401 without it, and
  crm-backend could no longer create or change a community - and creates,
  updates or disables the Google / Microsoft / Facebook providers from the new,
  optional `AUTH_IDP_*` keys. It also gives the realm the display name
  "OptimCE" when it has none (the login pages were titled "optimce-realm"); a
  name set in the console is kept. It logs in as a master administrator
  (`KEYCLOAK_SYNC_ADMIN_USERNAME` / `KEYCLOAK_SYNC_ADMIN_PASSWORD`, defaulting
  to `admin` / `KEYCLOAK_BOOTSTRAP_ADMIN_PASSWORD`). No `.env` key is required.

### Fixed (MinIO's public name)

- **nginx serves MinIO under the host of `MINIO_PUBLIC_ENDPOINT`**, no longer always under
  `s3.` + `DOMAIN_HOST`. With `MINIO_PUBLIC_ENDPOINT=https://s3.example.be` next to
  `DOMAIN_HOST=app.example.be`, every signed link (documents, data export downloads) went to
  the app's server block and answered 404. `nginx-config` derives `MINIO_PUBLIC_HOST` from it;
  an empty endpoint keeps the old name. Rollout: re-run the init profile (or `start`), then
  reload nginx. The name must have its DNS record and be covered by the web certificate.

### Added (the data export, RGPD art. 15 and 20; the public directory contact)

Deploy order, the `.env` keys and the checks: README, "Data export".
Fill the `.env` FIRST: compose now refuses every command while one of the new
required keys is missing. The migrator (crm v22) runs BEFORE the new crm-backend
image starts: its `community` entity maps the two new columns, so on crm v20 every
read of a community fails.

- **`crm-export-worker`** (backend profile): crm-backend's image, its own process
  (`node dist/src/export-worker.js`). Starts each export, asks every service listed
  in `EXPORT_SERVICES` for its part over NATS (stream EXPORTS), assembles the ZIP
  into the MinIO bucket `exports`, notifies the requester, expires the archives.
- **`minio-init`** runs `minio/export/provision.sh` (vendored from the monorepo):
  the `exports` bucket and its lifecycle (`parts/` 2 days, `archives/` 8), one
  account per producing service, `export-worker` and `export-download`. Its ten
  `EXPORT_*_SECRET` are `:?`-required. A provisioning failure is reported in its log
  and does not hold the platform back.
- **crm-backend**: `NATS_URL` and the `nats` network, `EXPORT_STORAGE_*`
  (export-crm), the download signer `EXPORT_DOWNLOAD_*` (for
  `MINIO_PUBLIC_ENDPOINT`, which must be https), the required `EXPORT_SERVICES`
  and the pinned ceilings `EXPORT_RETENTION_DAYS`, `EXPORT_MAX_REQUESTS_PER_DAY`,
  `EXPORT_STEP_UP_MAX_AGE_SECONDS`, `EXPORT_DOWNLOAD_URL_TTL_SECONDS`.
- **`EXPORT_STORAGE_*`** with their own account on allocation-key-generation,
  simulation-key, news-board, billing, administrative-document, signature and
  live-data; `NATS_URL` and the `nats` + `minio` networks on news-board and
  live-data (their only use of NATS, connected in the background).
- **`schemas/crm_db.sql`** re-vendored from crm-backend's `init.sql`: it had stayed
  at the 10-25 level (no outbox, no regulatory link status, no representative
  columns) and now also carries `export_job`/`export_part` and
  `community.contact_email`/`contact_phone`.
- **`nats`** reads `nats/nats.conf`: `max_payload` goes from 1 to 8 MiB. One
  `export.part.done` carries the whole file list of a part, which passes 1 MiB near
  4,000 files.
- **`schemas/administrative_document_local.sql`** re-vendored from the annexe's
  `schema.sql` (it had stayed at the August level; fresh installs only).
- `max_connections` stays 350: 330 used with the worker's pool.

### Changed (images are pulled before anything stops)

- **`docker-stack.sh restart`** (and `.bat`) pulls, then stops, then starts: an image
  that cannot be pulled no longer leaves the platform down. **`docker-stack.sh pull`**
  pulls every image, the migrator's included, and stops nothing: for the releases that
  need `stop`, `migrate`, `start --no-pull`.
- **`best-address` 2026-35 → 2026-47.** The publisher keeps ten weekly tags and had
  withdrawn the pinned one: a host without a local copy could no longer pull it, and
  with it nothing else. `.github/renovate.json` gives that image its own branch. The
  new image is about 6 GB unpacked: check the disk before pulling.
- README and CHANGELOG no longer point at documents that are not in this repository.

### Changed (the signature profile starts with the stack)

- `docker-stack.sh` (and `.bat`) starts the `signature` profile, after the frontend
  and non-fatally like live-data, when `SIGNATURE_ENABLED=true` in `.env`; `start`
  pulls its images in that case. Before, `stop` brought it down and `start` never
  brought it back.

### Added (espace administratif and the signature annexe)

The migrator (crm v20, administrative-document v6) runs BEFORE the new annexe images
start, document-generation's image goes out no later than the annexe's, and
`postgres-init` runs again after the migrator (`./docker-stack.sh migrate` does both).

- **`crm-outbox-relay`** (backend profile): crm-backend's image, its own process,
  publishing `crm_db.outbox_event` to JetStream `core.evt.*` (stream CORE_EVENTS).
  The administrative annexe opens its procedures from those events; without the
  relay nothing opens and nothing says so. `administrative-document-worker` now
  waits on it.
- **The reception mailbox** on `administrative-document` (address template and IMAP
  host) and its worker (the full `INBOUND_IMAP_*` set). Ships off: empty values = no
  address, no polling.
- **Grants**: `administrative_document_svc` gets INSERT and a column-level UPDATE
  (`regulatory_status`, `valid_from`, `valid_to`, `regulatory_ref`) on
  `regulatory_link_status`, guarded on the table existing (crm v17+) like the
  notification grants. The verify scripts gained the matching negatives and the
  positive upsert, withdrawal and `meter_data` alignment checks.
- **The signature annexe**, in its own `signature` profile, **off** and never started
  by `docker-stack.sh`: `signature` and `signature-worker` (images not published
  yet), the `signature_svc` role and `signature_local` database (provisioned either
  way, baseline `schemas/signature_local.sql`, added to `db-backup`), notification
  grants for `signature_svc`, the evidence templates v1–v3 uploaded by `minio-init`,
  and `./signature-seal/` (gitignored) for the seal. `stop` now brings the profile
  down too.
  - `signature-doc-gen` is in the `init` profile, not `signature`: the builder lists
    the service unconditionally and swagger2krakend exits 1 on a missing swagger, so
    it writes an empty spec unless `SIGNATURE_ENABLED=true`.
  - KrakenD forwards `auth_time`, `sid` and `acr` (x-auth-time/-sid/-acr), which
    needs a swagger2krakend image from 66c0ddf: the builder reads the image's own
    `/app/extra-config.json`; this repo's copy mirrors it. nginx blanks those three
    headers from the client on `/api/` and sets `X-Source-Ip` itself, in both
    templates.
  - The realm template's `basic` scope gained the `auth_time` mapper and `acr` its
    `acr loa level` mapper. `--import-realm` skips an existing realm: patch the live
    one by hand (README, "Data export").
- `key_description/v1` vendored into `document-templates/administrative-document/`.
- **`max_connections` 300 → 350** (320 counted, the signature profile included):
  recreates `postgres` on the next `up`.

### Added (a rate limit on the whole API)

- **nginx, `location /api/`:** 10 requests a second per client address, a burst of
  200 refused beyond, answered **429** (not nginx's default 503, which the SPA retries
  twice). It is a flood cap, not a quota. Sized on two days of e2e traffic, which all
  came from one address: the busiest second held 55 requests, the busiest minute 364.
  Replayed through the limit, none is refused. The realtime stream and
  `/api/live-public/enroll` keep their own locations and are not counted.
- **Before relying on it, check the address nginx sees:** in the access log's first
  column, no single 172.x address may dominate. IPv6 clients forwarded by
  docker-proxy arrive with the Docker bridge's address, and then they all share one
  bucket. Rollout: re-run `nginx-config`, then `nginx -t` and `nginx -s reload` in the
  reverse proxy.

### Added (realtime SSE and maps)

- **`redis`** — the realtime ticket store and pub/sub bus, on a new `redis` network
  joined by `crm-backend` and the nine publishers and nothing else. No volume, no
  AOF, no RDB: every key is a <=30 s ticket or an in-flight PUBLISH, so losing
  everything on restart is correct. Digest-pinned, like `postgres` and `keycloak`,
  because it holds a live credential store.
  - `REDIS_PASSWORD` is not hygiene. A ticket carries the exact channel list its
    holder may subscribe to, so an unauthenticated Redis on that network is an
    impersonation oracle. Use URL-safe characters — the value is interpolated into
    `REALTIME_REDIS_URL` in userinfo position, so `@ : / # ?` corrupt the DSN and
    `$` is eaten by compose.
  - It is passed as an explicit `environment:` entry rather than through
    `env_file: .env`, which is what the development stack does. `env_file` here
    would hand the ticket store all seven database role passwords, the superuser
    password, the MinIO keys and the SMTP/Brevo credentials.
  - `crm-backend` gates on `service_started`, **not** `service_healthy` as the
    development stack does. Realtime must degrade to polling; gating on health
    would turn an unreachable ticket store into "the entire CRM API never starts".
- **`REALTIME_ENABLED` ships `false`.** With it false the ticket endpoint 503s,
  crm-backend opens no Redis connection, every producer's `emit()` is a no-op, and
  the SPA polls exactly as before. That is both the rollout and the rollback, and
  it is why this can land outside a maintenance window. Switching it on is a
  separate, reversible step.
- `location = ${WEB_REALTIME_PATH}` in both nginx templates, plus the
  `upstream crm-backend` it proxies to. Exact match, `proxy_pass` with no URI
  path, and the five gateway-trust headers cleared to empty so nginx drops them:
  crm-backend authenticates nothing and trusts `x-user-id`, so a prefix match or a
  trailing slash would expose the whole API unauthenticated.
  - **The reverse proxy now refuses to start unless `crm-backend` resolves.**
    nginx resolves `upstream` server names at config load. Start `backend` before
    `frontend`, as `docker-stack.sh` already does.
  - The HTTPS template's two port-80 blocks gained a ticket-preserving 301 that
    keeps `?t=` and stays out of the access log. It is present on the `s3.` vhost
    too, where it is inert — the template carries three `${WEB_REALTIME_PATH}`
    locations in total.
- `realtimeUrl` and `map.styleUrl` in `crm-frontend-config/config.template.json`,
  both rendered from the same `.env` values as the nginx location, so the client
  and the proxy cannot drift into a permanent silent fallback. `realtimeUrl`
  deliberately falls outside `keycloak.urlPattern`: EventSource cannot carry a
  bearer token, so an interceptor attaching one would be misleading.
- The `GEOCODING_*` block on `crm-backend`, shipping `GEOCODING_MODE=LOCAL`.
  REMOTE is outbound traffic to two third-party geocoders carrying member address
  strings, and is reached only from `POST /geocoding/backfill`, which is limited to
  the Keycloak user ids in the new `GEOCODING_BACKFILL_OPERATORS` (empty = nobody):
  the backfill geocodes every community's addresses, and any user can create a
  community and become its ADMIN.
- `WEB_REALTIME_PATH`, `WEB_MAP_STYLE_URL`, `CRM_BACKEND_UPSTREAM`,
  `CRM_BACKEND_PROTOCOL`, the `REALTIME_*` ceilings and the `GEOCODING_*` block in
  `docker-compose/.env.example`. The upstream pair lives in `.env` rather than
  inline on the service, because this deployment's `nginx-config` reads its
  upstreams through `env_file`.

### Added (the BeSt Address picker)

- **`best-address`** — the federal BeSt Address register (FPS BOSA), self-hosted in
  the `backend` profile on a new `best-address` network that `crm-backend` is the
  only member of. It backs the address picker (`GET /geocoding/suggest`) and the
  rooftop-precision pin a new meter gets at write time. Unlike the two regional
  geocoders this one is ours and on our own network, which is what makes it the one
  address lookup allowed on the inline write path.
  - **It costs ~1.7 GB resident**, on top of everything this host already runs.
    Confirm the headroom before the window. If it will not fit, blank
    `BEST_ADDRESS_URL` and set `GEOCODING_MODE=REMOTE` — you lose the picker, not
    the map.
  - **Digest-pinned, because the image *is* the dataset.** The address file is baked
    in and tagged `YYYY-WW` for the ISO week of the extract, so a `docker pull` is
    the data refresh and an unpinned tag means two hosts can silently sit weeks
    apart. Pinned to `2026-35@sha256:3711…`, byte-identical to the monorepo's pin.
  - Its healthcheck runs a **real `/addresses` query, with `curl`**. Not `/health`:
    the first read after a cold start measured **56 seconds** while Postgres pages
    the address table in, against 0.09 s once warm, and KrakenD's cap is 3000 ms —
    so a box answering `/health` is not ready in any useful sense. And not `wget`:
    the image does not ship one, so a `wget` probe can never pass and would leave
    the container permanently `unhealthy` while working perfectly.
  - **No `depends_on` from `crm-backend`.** Gating the whole CRM API on a ~45 s
    warm-up, to protect a feature that degrades to "no suggestions" on its own, is
    the wrong trade. The cost is that a `best-address` that never comes up is
    invisible unless you look.
  - `PGOPTIONS` must stay unset. The image splices it **unquoted** into
    `pg_ctl start -D $PGDATA $PGOPTIONS`, so a value becomes raw `pg_ctl` arguments
    and the container crash-loops in silence.
  - Attribution is required — the data is CC-BY 4.0: *Service public de Wallonie*,
    *Paradigm.Brussels*, *Digitaal Vlaanderen*.
- `BEST_ADDRESS_URL` and `BEST_ADDRESS_TIMEOUT_MS` on `crm-backend`, and in
  `docker-compose/.env.example`. The URL uses compose's `-` form, not `:-`, so it
  fills in only when the variable is **unset**: **blanking the value is the off
  switch, deleting the line is not.** Blank, the suggester is unbound and
  `GET /geocoding/suggest` answers `[]` rather than erroring — which is also how a
  misconfiguration hides, so check `docker compose ps best-address` before believing
  the picker is broken.
- **`.github/renovate.json`** — this repo had no `.github/` at all. It mirrors the
  monorepo's config (`config:recommended`, `group:allNonMajor`, `docker:pinDigests`)
  plus one rule that exists solely for the register: Renovate's default docker
  versioning reads `2026-35` as major 2026 with compatibility suffix 35 and would
  then only ever look for another `-35` tag, so **the weekly address refresh would
  silently never be offered** and the register would freeze at whatever week was
  pinned the day this landed.

### Added (the GRD prefill: internal `dso-lookup`)

- **`dso-lookup`** (`ghcr.io/optimce/dso-lookup:main-prod`, `backend` profile): which
  network operator (GRD) serves a Belgian address, from the `belgian-dso-map` data
  release baked into the image (2026.10.0, CC BY 4.0). crm-backend calls it to prefill
  the GRD of a new meter. **Internal, not an annex**: no KrakenD route, no doc-gen, no
  `krakend-builder.yaml` entry, and it must **never** be named in `ANNEX_CATALOG_*` (a
  name the catalogue does not contain refuses crm-backend's boot). The gateway exposes
  only crm-backend's own `GET /dso/operators` and `GET /dso/resolve`, which arrive
  through crm-backend's swagger.
  - A dedicated `dso-lookup` network that crm-backend joins. It also joins
    `opentelemetry` for its telemetry, where the annex services can resolve it too:
    tolerated, since it serves only public read-only reference data and logs no query
    parameter (`--no-access-log`).
  - `ENV=production` refuses to boot without `LOGGING_TOKEN`, `LOGGING_LOGS_URL` and
    `LOGGING_METRICS_URL`. Healthcheck on `/health/readiness`, red until the data has
    loaded and checked out. No published port.
  - **The GHCR package must be public**, and pullable before this compose file reaches
    the host: `start` pulls the whole `backend` profile in one command and stops at the
    first image it cannot pull.
  - Pulling `:main-prod` **is** the data refresh. A new data release arrives as the
    weekly bump pull request in `OptimCE/dso-lookup`, reviewed there.
- **`DSO_LOOKUP_URL`** (default `http://dso-lookup:8000`) and **`DSO_LOOKUP_TIMEOUT_MS`**
  (1000) on crm-backend and in `.env.example`. The `-` form, not `:-`: a **blank** value
  is the off switch, deleting the line is not. Off or down, `GET /dso/resolve` answers
  200 with `status: unavailable`, `GET /dso/operators` answers `[]`, and the meter form
  keeps its plain GRD select; creating a meter never calls the service, so there is no
  `depends_on`. 1000 ms because one resolve makes at most two sequential calls inside
  KrakenD's 3000 ms budget. crm-backend logs `dso-lookup client registered` at boot,
  then `dso-lookup reachable` or `dso-lookup not reachable at boot - the GRD prefill
  will retry per request`.
- README: "Internal services are not annexes", the service table and profile list,
  and the first-deployment order (pull, stop, migrate 14, start, gateway check).

### Added (in-app tours and onboarding offers)

- **crm-frontend ships the Steppy in-app tours** (Help dialog, "First steps") and
  **offers them at key moments**: a welcome dialog on a first login with no community,
  then a role banner the first time a user is member, manager or admin of a community.
  The tours are static files under the SPA's `/tours/`, served by `crm-frontend` like
  any other asset: no new service, no nginx change.
- **crm-backend `GET /me/onboarding` and `PUT /me/onboarding/{tour_key}`** record each
  answer (dismissed, started, completed, abandoned). They reach KrakenD through
  crm-backend's swagger, so the gateway must be regenerated (`krakend-config`, then a
  `krakend` restart) once crm-backend's docs are published.
- **Off switch:** `"onboarding": { "enabled": false }` in
  `crm-frontend-config/config.json` stops the offers; the tours stay in the Help
  dialog. Absent means enabled, so `config.template.json` is unchanged.
- No new environment variable, image, profile or grant: `user_onboarding` is created
  by `crm_svc` (through the migrator) and only crm-backend writes it; the annexes get
  `SELECT` from the default privileges like every other CRM table.

### Added (migrations)

- **CRM migration 11 — house numbers become text, plus the BeSt link.**
  `address.number` widens from `INT` to `VARCHAR(32)` (a Belgian house number is
  `12A`, not 12 — the register returns `12-14`, `1/3`, `2/0001`), and `country`
  (ISO-3166-1 alpha-2, default `BE`) and `best_address_id` are added, with
  `chk_address_number_not_blank`, `chk_address_country`, the partial
  `idx_address_best_id`, and `idx_address_dedup` on `(postcode, street, number)` —
  which `addAddress` had been scanning sequentially on every write.
  - **crm-backend must be DOWN across this migration** — neither build is safe
    against the other's schema. The new image against the old schema fails *every*
    address read and write with `column address.country does not exist`, because
    the `Address` entity declares `country` and `best_address_id` and TypeORM
    selects entity columns by name. The old image against the new schema emits
    `"12"` instead of `12`, because it has no `houseNumberToString` transformer.
    Stop it, migrate, start it on the new image — which also clears the
    `ACCESS EXCLUSIVE` contention on `address`.
  - The type change is a **full table rewrite under `ACCESS EXCLUSIVE`** —
    sub-second at this volume, but a maintenance-window operation, not an online
    one.
  - **A green `./docker-stack.sh verify` is not evidence this landed.** It creates
    no relation, and a table-level `GRANT SELECT` already covers new columns, so
    every assertion would be green either way. Use `\d address`.
- **CRM migration 12 — `meter.ean` must be exactly 18 digits.** Adds
  `chk_meter_ean_18_digits`, but only after a guard has counted the rows that do not
  conform: if there are any it raises, the runner rolls the file and its
  `schema_version` row back together, and the CRM stays at 11 with nothing
  half-applied. **Expect that here** — the deployed crm-frontend enforced a 13-digit
  rule from 2026-06-08 until this release. A refusal blocks nothing: 11 is what the
  new crm-backend needs, and it already rejects a non-18-digit EAN on `POST /meters`.
  Online-safe (one scan of `meter` under a 5-second `lock_timeout`). Never get past it
  with `NOT VALID`: the offending meters would become read-only, and nothing can
  rewrite a meter's EAN. `./docker-stack.sh survey-ean` lists them.
- **Billing migration 3 — an invoice corrected by a credit note becomes CREDITED.**
  The billing image of this release moves the invoice a credit note corrects to the
  new terminal status `CREDITED` (7) when the credit note is issued: not payable,
  never swept OVERDUE, out of every unpaid count. Migration 3 is the data-only
  backfill for credit notes issued before it. Without it, those invoices stay
  ISSUED/SENT/OVERDUE: still counted as unpaid, and the overdue sweep can still mail
  the member that the corrected bill "remains unpaid". A DRAFT or CANCELLED credit
  note credits nothing. No notification is sent for the backfilled rows.
  - **Run it with `billing` stopped or already on the new image**, as `stop`,
    `migrate`, `start` does. The previous image does not know status 7: it still
    accepts a second credit note against such an invoice, and a forced re-render of
    one answers 500.
  - Preview the count before the window (read-only, `billing_local`): the
    `UPDATE … FROM` in `optimce-migrator/migrations/billing/003_invoice_credited_status.sql`
    as a `SELECT count(*)`.
- **CRM migration 13 — `municipality_postal_code.created_at`.** The crm-backend
  entity declares it and migration 2 creates it, but the CRM base schema did not,
  and migration 2 is `CREATE TABLE IF NOT EXISTS`: a CRM stood up from
  `schemas/crm_db.sql` never got the column, and every municipality read that loads
  postal codes failed there. `ADD COLUMN IF NOT EXISTS`, so a no-op wherever
  migration 2 created the table; online-safe (a catalogue update, no rewrite).
- **CRM migration 14 — `meter_data.grd` stores stable ids, with its provenance.**
  Adds `grd_source` (`auto` = kept what dso-lookup prefilled, `manual`, NULL = older
  than this migration) and `grd_data_version` (the data release of an `auto` value),
  and rewrites every legacy display name to its stable id ("ORES" → `ores`,
  "Fluvius Imewo" → `fluvius-imewo`; trimmed, case- and hyphen-insensitive). Anything
  else, a bare "Fluvius" included, is left as is. No CHECK: `grd` stays free text.
  - **Apply it before the new crm-backend image.** The `MeterData` entity declares both
    columns and TypeORM selects them by name: on the old schema every meter read
    answers 500. The previous image never names them and keeps working on the
    migrated table.
  - **The rewrite is irreversible**, and the previous crm-frontend matches the GRD
    select by display name: between this migration and the new SPA, an edited meter
    shows an empty GRD. `stop`, `migrate`, `start` leaves no such window.
  - Its first run bumps `meter_data.updated_at` on every rewritten row (the
    `update_meter_data_modtime` trigger); a replay touches nothing.
  - Online-safe (two catalogue-only `ADD COLUMN`s, an UPDATE of the changed rows only,
    5-second `lock_timeout`). Its header holds a read-only report of the values that
    are not ids yet: run it before and after.
- **CRM migration 15 — `user_onboarding`.** One row per (user, tour) answered; no row
  means never offered. **Existing users are backfilled** as `backfilled` for `welcome`
  and for every role tour they already qualify for, so nobody already using the
  platform gets the welcome dialog on their next login. The backfill runs only when
  the migration creates the table, so a replay never marks later sign-ups.
  - **Apply it before the new crm-backend image.** The new image reads and writes the
    table (`/me/onboarding` answers 500 without it); the previous image never names it
    and keeps working on the migrated database.
  - Online-safe: one `CREATE TABLE` and four `INSERT … SELECT`s over `app_user`,
    `community_user` and `user_member_link`.
- `docker-compose/schemas/crm_db.sql` re-vendored from the monorepo, carrying the
  same address block and, since migration 12, `chk_meter_ean_18_digits` on `meter`.
  Since migration 13 it also creates `municipality_postal_code.created_at`.
  Since migration 14 it also creates `meter_data.grd_source` and `grd_data_version`.
  Since migration 15 it also creates `user_onboarding`.
  **Inert for the running deployment** — `postgres-init` applies
  a baseline only to a database with no relations — but it is what stops a
  rebuild-from-empty landing one migration short, permanently and with no way to
  notice.
- `docker-compose/krakend_config/administrative-document.json` added to
  `.gitignore`. It is generated by `administrative-document-doc-gen` like its five
  siblings, which were already ignored; it alone showed up as untracked noise.
- `docker-compose/krakend_config/swagger.yaml` removed from the repository and
  added to `.gitignore`. It is generated, not source: nothing here writes it —
  `swagger-doc-gen` writes `root.yaml` — and `krakend-builder.yaml` never reads
  it. A 380 KB stale snapshot committed by accident.

- **`./docker-stack.sh migrate`** (and `docker-stack.bat migrate`), with
  `--dry-run` and `--no-pull`. It pulls `optimce-migrator`, runs it, and **always**
  re-runs `postgres-init` afterwards — including after a failure, because each
  migration commits in its own transaction and tables that landed arrive
  ungranted, which is silent at runtime rather than loud.
- **`./docker-stack.sh survey-ean`** (and `docker-stack.bat survey-ean`), running
  `docker-compose/postgres/verify/ean-survey.sh`, ported unchanged from the monorepo:
  a read-only report of every stored EAN that is not 18 digits, as the superuser
  because it reads across databases. Exit 0 clean, 1 `meter.ean` offenders (listed,
  with samples), 2 a probe could not run. Run it before migration 12. Deliberately
  not part of `verify`, which one legacy row must not turn red.
- **`optimce-migrator` now receives six database URLs, not three.** The image has
  grown `migrations/allocation-key`, `migrations/simulation-key` and
  `migrations/news-board`. `allocation_key_local` and `simulation_key_local` each
  owe a migration the deployed images already expect — a CRM-sourced generation or
  simulation writes `source`, `id_sharing_operation`, `period_start`, `period_end`
  and `data_warnings`, and until now there was no mechanism to add them to a live
  database. `news-board` carries an empty manifest and is registered ahead of need,
  so its first migration is a one-repo change.
  - **Pull this repo before pulling the image.** The migrator resolves its whole
    config up front and raises on the first missing variable; reversed, the run
    exits 1 naming an environment variable and not the file it belongs in. It
    fails before opening a connection, so the blast radius is a failed one-shot.
  - `ALLOCATION_KEY_DB_PASSWORD`, `SIMULATION_KEY_DB_PASSWORD` and
    `NEWS_BOARD_DB_PASSWORD` are now consumed twice: by their own service, and by
    the migrator connecting as the same owning role. No new secret.

### Added (annex catalogue switches)

- **`ANNEX_CATALOG_ENABLE` / `ANNEX_CATALOG_DISABLE`** on `crm-backend`, both empty.
  The annex catalogue is baked into the crm-backend image and shared by every
  deployment; an entry that ships `"defaultEnabled": false` stays hidden until named
  in ENABLE, and DISABLE hides an entry and wins over ENABLE. `live-data` ships that
  way and its service does not run here, so the empty defaults are right. A name the
  image's catalogue does not contain **refuses the boot**
  (`annexes_services:catalog_overrides`); the set actually served is logged once at
  boot as `annexes_services:catalog_loaded`. README's "Adding a new annex service"
  gains the matching step.

### Added (Live Data - MQTT telemetry)

- **The `live-data` profile**: `live-data` (API, `ghcr.io/optimce/live-data:main-prod`),
  `live-data-worker` (MQTT ingest) and `live-data-scheduler` (rollups, ownership,
  partitions, retention; same `:main-worker` image), plus the Mosquitto 2.1.2 broker and
  three one-shots (`mosquitto-certs`, `mosquitto-init`, `mosquitto-roles`).
  - **Its own profile, started last and non-fatally** by `docker-stack.sh`: a missing
    certificate, an unset variable or an unpullable image is reported and leaves the
    rest of the platform running. Every command that names it also enables `backend`;
    nothing outside it depends on it, so krakend does not wait for live-data.
  - **The broker publishes 8883 (TLS) only.** TLS terminates in Mosquitto; plaintext
    1883 stays on the new `mqtt` network (broker, roles job, API, ingest worker). The
    TLS listener is an `include_dir` file written by `mosquitto-certs` only when the
    certificate exists, so a missing certificate never stops the broker.
  - **A separate certificate lineage** for `LIVE_DATA_BROKER_PUBLIC_HOST`
    (`mqtt.optimce.be`, decision D-3): `certbot-mqtt` (profile `certs`), RSA,
    `--preferred-chain "ISRG Root X1"` (D-4a) — X1 is trusted until **2030-06-04**, the
    fleet's end-of-life date. The hostname is written into every device and is
    permanent.
  - Only the API holds the broker admin's credentials. The worker and scheduler pass
    the shared production boot check with explicit placeholders: the worker parses
    untrusted device payloads and must not hold the credential that mints and revokes
    devices.
- **`live_data_local` + `live_data_svc`**: provisioned by `postgres-init` (roles,
  database, CONNECT, the CRM grant matrix — SELECT plus `audit_log` INSERT, like
  simulation-key) whether or not the profile runs; `isolation.sh` and
  `positive-writes.sh` prove it (108 and 15 checks on a fresh instance). An empty
  `LIVE_DATA_DB_PASSWORD` does not fail provisioning: Postgres clears the password and
  the role cannot log in. Baseline `schemas/live_data_local.sql` embodies
  `schema_version` 4; the migrator does not manage this database yet.
- **The public enrolment leg**: `location = /api/live-public/enroll` in both nginx
  templates — exact match, the five gateway-trust headers blanked, `limit_req` per IP
  (6r/m, burst 5; a literal, so no variable can render `rate=;`), body capped at 4 KB —
  and a port-80 `server_name mqtt.*` block that serves only the ACME challenge.
- **KrakenD**: `live` and `live-public` (`auth: false`) builder entries over the two
  specs `live-data-doc-gen` downloads. The gateway grows from 191 to 210 endpoints; no
  existing endpoint changes.
- **`docker-stack.sh mqtt-cert`** (first issuance) and **`renew-certs`** (every lineage,
  nginx reload, broker refresh with a restart only if the certificate changed, expiry
  dates printed — run it from cron). Mirrored in `docker-stack.bat`.
- **Backups**: `live_data_local` in `db-backup`, and `mosquitto-backup` copies the
  broker's `dynamic-security.json` — every device's credential, in no database.
- `max_connections` arithmetic on `postgres` updated: 270 of 300.

### Fixed

- **The two solver workers have a memory ceiling.** `allocation-key-generation-worker`
  gets `mem_limit: 2g` and `simulation-key-worker` gets `2560m`, each with swap capped
  at the same value. Without them a solve that outgrew the host was OOM-killed by
  the host kernel, which could take any other container on this host with it.
  - The images of this release are sized for these limits. allocation-key-generation
    refuses a generation over 400,000 participants x timesteps, and simulation-key
    refuses a run over 5,000,000 participants x timesteps x iterations.
  - A solver process killed for memory is retried a bounded number of times, then
    the run fails as `solver_crashed`. It is not redelivered forever.
  - Read each service's README, "Resource sizing", before raising either limit.
- **NATS workers get 60 s to stop, not Docker's default 10.** On SIGTERM a worker
  waits up to 25 s for in-flight runs to finish and ack. Then it drains NATS and
  flushes telemetry. At 10 s, every `stop` / `restart` SIGKILLed it mid-drain, and
  an interrupted run was solved or rendered again after its `ack_wait`.
  - This applies to `stop_grace_period` on `allocation-key-generation-worker`,
    `simulation-key-worker`, `document-generation`, `billing-worker` and
    `administrative-document-worker`.
  - `docker-stack.sh stop` honours it, because `compose down` reads each service's
    grace period. Only a worker that is actually busy uses the extra time.
- **`krakend`, `reverse-proxy` and `crm-frontend` restart on their own.** All three
  had no `restart:` policy, unlike every other long-running service here. After a
  host reboot, a Docker daemon restart or a crash, the gateway, the public entry
  point and the SPA stayed down until someone ran `start`.
  - They now use `unless-stopped`.
  - nginx resolves its upstreams at start. A reverse proxy that comes up before
    them exits and is restarted until they resolve.
- **`minio-init` moved from `minio/mc` to `pgsty/mc`**, pinned by digest. `minio/mc`
  on Docker Hub (and `quay.io/minio/mc`) no longer serves anonymous pulls
  ("repository does not exist"), so every `docker compose pull` of the backend
  profile failed — after `docker-stack.sh restart` had already stopped the stack.
  A host that still held an old copy hid it. Same `mc` commands, same Pigsty
  source as the `pgsty/minio` server image; the development stack switched on
  2026-04-22.
- **KrakenD pinned to 2.13.11, by digest.** `krakend:latest` became 3.0.0 on
  2026-09-30, and 3.x refuses the configuration swagger2krakend generates
  (`unsupported version: 3 (want: 4)`): the next `docker compose pull` would have left
  the gateway unable to start and every `/api` route down. 2.13.11 accepts and serves
  this repo's generated config (checked 2026-10-07). `.github/renovate.json` holds
  KrakenD below 3.0 until a swagger2krakend release emits version 4, and Mosquitto
  below 3.0.
- **A consumption import answered 500 although it had succeeded.** KrakenD gave
  every endpoint 3000 ms, and `POST /sharing_operations/consumptions` routinely
  needs more: a one-month, five-meter RESA file took ~3 s, a corrected one ~10 s.
  The gateway answered `500 context deadline exceeded` while crm-backend went on
  to commit, so the manager uploaded again, and an upload overlapping the
  still-running one could store every reading twice. Billing refuses a period
  with duplicated readings. `krakend-builder.yaml` now sets
  `global.stream_timeout: 50s`. The generator applies it only to the 14
  multipart-upload and file-download endpoints:
  - uploads: consumption import, documents, community logo, allocation and
    simulation key files, administrative-document versions;
  - downloads: documents, key files, consumption and audit-log exports, invoice
    PDFs.

  Every other endpoint keeps 3000 ms, and 50 s stays under nginx's default 60 s
  `proxy_read_timeout` on `/api/`.
  - **It needs a `swagger2krakend` image built from d4a8f0a (2026-07-26) or
    later.** The published `ghcr.io/optimce/swagger2krakend:main` is that
    revision, but a host still holding an older pull ignores the key without a
    word. Pull before the `init` profile runs (the default for `docker-stack.sh
    start`, not with `--no-pull`). Then check `krakend_config/krakend.json`, not
    the yaml: it must contain `"timeout": "50s"` 14 times.
  - KrakenD reads the file only at startup, so recreate or restart `krakend`
    after `krakend-config` has regenerated it. `docker-stack.sh restart` does
    both.
  - The other half of the fix ships with the crm-backend image, not with this
    repo: the import itself (~1.3 s instead of ~3 s) and the per-community lock
    that stops an overlapping re-upload from duplicating rows.
- **`docker-stack.bat` reported success for every command, even a failed one.** Each
  branch ended with `exit /b %errorlevel%` inside its `if ( … )` block, and cmd expands
  `%errorlevel%` when it PARSES the block — before the `call` runs — so `verify`
  printed "Verification FAILED" and exited 0, and so did a failed `migrate`, `start`,
  `stop` and `restart`. A wrapper or CI step chaining them saw only successes. They
  now return `!errorlevel!`; the shell script was never affected.
- **Every upload larger than 1 MB was 413'd by nginx itself.** Neither template
  set `client_max_body_size`, so nginx's implicit 1 MB default applied — and the
  refusal is generated by nginx, as a bare HTML page that never reaches the app,
  so it carries no `error_code` the frontend can turn into a message. Now 2 MB at
  server level and 50 MB inside `location /api/`, mirroring the annexes'
  `MAX_BODY_BYTES` / `UPLOAD_MAX_BODY_BYTES`.
- **The SPA fallback refused legitimate deep links.** It tested `$request_uri`,
  which carries the query string, so `?email=a@b.com` or
  `?ref=https%3A%2F%2Fpartner.be` looked like a file extension and returned 404.
  It now tests `$uri`.
- **The vendored baselines were behind the monorepo again.**
  `schemas/crm_db.sql` was missing the whole `address` geolocation block
  (`latitude`, `longitude`, `geo_precision`, `geo_source`, `geocoded_at`,
  `geocode_status`, both CHECK constraints and the partial queue index), so a
  rebuild from an empty volume produced a CRM on which every map query and the
  geocoding backfill fail at the SQL level. `allocation_key_local.sql` and
  `simulation_key_local.sql` were missing `generation.source` / `simulation.source`
  and their period columns, so every CRM-sourced run would have been rejected by a
  `NOT NULL` on `file_storage_key`. All six baselines now match their monorepo
  source exactly. Inert for a running deployment — these are applied only to a
  database with no relations.
  - The CRM baseline tracks `crm-backend/database_script/init.sql`, **not**
    `crm-backend/tests/sql/init.sql`. The latter is what the development stack
    mounts and it carries 72 fixture `INSERT`s plus eight sequence resets.
- `notification-dispatch` now receives `BREVO_SUPPRESSION_SYNC_INTERVAL_SECONDS`.
  Unset, it silently took the image default; Brevo reports bounces by webhook only
  and this service has no inbound HTTP surface by design, so this poll is the only
  path by which a hard bounce ever reaches `email_suppression`.
- `docker-stack.sh` / `.bat` now refuse to start the frontend profile when
  `crm-frontend-config/config.json` is missing or is a **directory**. Docker
  creates a missing single-file bind source as a directory, and the app then
  serves a blank page with nothing useful in any log. The obvious fix — a
  `depends_on` on `crm-frontend-config` — is not available: it lives in the `init`
  profile and compose rejects a `depends_on` target outside the enabled profiles,
  which would break `--profile frontend up -d` outright.

### Notes

- **2026-10-19 wave: the NATS workers reconcile their durable consumers.** A durable
  keeps the config it was created with, so the billing, administrative-document,
  document-generation, allocation-key and simulation-key workers now compare their
  declared consumer config with the stored one at start and update it in place,
  logging `Updated JetStream consumer <stream>/<durable> in place: …` once per change.
  A change JetStream refuses stops the worker with `… could not be updated …`, naming
  the remedy: delete that consumer (`nats consumer rm <stream> <durable>`, from a
  `natsio/nats-box` container on the `nats` network) and let the worker recreate it.
  - `worker-billing-docgen` (stream `DOCGEN_RESULTS`) goes from unlimited deliveries
    to `max_deliver` 6, then the billing DLQ. A result already delivered six times or
    more is dropped by the broker at the update instead of reaching the DLQ: read
    `num_redelivered` and `num_ack_pending` in
    `exec -T nats wget -qO- 'http://127.0.0.1:8222/jsz?consumers=true&config=true'`
    before recreating billing-worker.
- **2026-10-19 wave: deploy the allocation-key and simulation-key workers while
  idle.** Their memory fixes refuse an oversized problem up front (errors 2024
  `PROBLEM_TOO_LARGE`, 2119 `SIMULATION_TOO_LARGE`) instead of being OOM-killed under
  the `mem_limit` caps. Under those caps the previous images fail: the old simulation
  worker re-queues an OOM-killed run every 30 s forever (its durable has no
  `max_deliver`), and the old allocation-key worker marks large OLAGSA runs FAILED
  (`algorithm_failed`). Never roll them back while the caps are in place.
- `GET /simulation/{id}/timeseries` now streams the stored object (capped at 64 MiB,
  error 2120 `TIMESERIES_TOO_LARGE`), and the SPA asks for a sampled view
  (`max_points=1500`). KrakenD still decodes JSON responses at about ten times their
  size, and `krakend` has no `mem_limit` here.
- crm-backend's BeSt lookups now embed `partOfMunicipalities` (the section decides the
  GRD in Namur or Baarle-Hertog). Checked against `bosa/opendata-best-webapi:2026-35`,
  the image this deployment pins: 200, with the section resolved.
- **Rollback limits of this wave.** crm-backend can go back to the previous image after
  migration 14 (the new SPA treats the missing `/dso` routes as "lookup unavailable");
  crm-frontend can, but shows an empty GRD on edited meters; **billing never below the
  image that knows `CREDITED` once billing migration 3 has run** (the old image accepts
  a second credit note). The images are floating tags, so a rollback needs the previous
  image retagged on the host before the pull.

- **A realtime failure is indistinguishable from a quiet system.** The pollers keep
  the UI correct when push is dead, so "nobody complained" is not evidence — three
  defects shipped upstream exactly this way. The check that can see it is the
  startup log line: every producer logs `Realtime disabled — <component> publishes
  nothing` or `Realtime publisher ready — …`. **An image that predates the feature
  logs neither, while its environment variables look perfectly correct.** That is
  this deployment's replacement for the development stack's `--build` discipline:
  here, compare image digests and read the log line.
- `REALTIME_MAX_CONNECTIONS` is capped at 500 rather than the image's 2000. Each
  live stream consumes two of nginx's `worker_connections` (client leg + upstream
  leg) and the stock nginx image allows 1024 per worker. Raise the two together or
  neither.
- The `sse` network is **declarative here, not load-bearing**: `reverse-proxy` and
  `crm-backend` already share `api-gateway` and `crm`, so removing it would not
  stop nginx resolving crm-backend. The property that is enforced is that
  `crm-frontend` shares no network with `crm-backend`.

### Added

- **administrative-document** (API + worker) and **notification-dispatch**
  (worker). `administrative_document_local` is a sixth logical database inside
  the existing instance — no new database container. notification-dispatch owns
  no database: its `outbound_message` queue lives in the CRM schema so a
  producer's enqueue rides on that producer's own transaction, so it gets a role
  (`notification_dispatch_svc`) and nothing else.
  - **Prerequisite**: both need CRM tables (`notification`, `outbound_message`,
    `email_suppression`, `notification_preference`) that this deployment's CRM
    does not yet have. They ship as CRM migration **version 9** and arrive via the
    `migration` profile — starting either service before then is a silent
    failure, not a loud one.
  - New `.env` variables: two role passwords plus an email-delivery block
    (`EMAIL_TRANSPORT`, the `SMTP_*` set, the `BREVO_*` set,
    `DISPATCH_POLL_INTERVAL_SECONDS`).
  - The 11 administrative-document template families are vendored under
    `docker-compose/document-templates/` and seeded into MinIO by `minio-init`.
    Its Walloon reference data is **not** loaded — it is applied once as a
    migration rather than on every start. Until then the service runs with an
    empty deadline-rule and template catalogue.
- `docker-compose/schemas/administrative_document_local.sql`.

### Fixed

- **The vendored CRM baseline was 149 lines behind the monorepo.**
  `docker-compose/schemas/crm_db.sql` was missing 9 tables (`audit_log`,
  `notification`, `outbound_message`, `email_suppression`,
  `notification_preference`, `municipality`, `municipality_postal_code`,
  `sharing_operation_municipality`, `community_subscription`), 6 columns
  (`community.regulator` + the bank/legal set, `app_user.locale`), 14 indexes and
  2 triggers. This is inert for a running deployment — the baseline is applied
  only to a database with no tables, and `optimce-migrator` remains the only
  thing that moves the live CRM forward — but a rebuild from an empty volume used
  to produce a CRM nine tables short of what the images expect.

### Added (Keycloak)

- Realm internationalization in `keycloak/realm/prod-config.template.json`:
  `internationalizationEnabled`, `supportedLocales` (`fr`, `nl`, `de`, `en`) and
  `defaultLocale`. The `optimce` keycloakify theme ships translations for exactly
  those four, but without these realm settings the language selector never renders
  and none of it is reachable.
  - **The realm import does not apply to an existing realm.** `--import-realm`
    imports only when the realm is absent, so on a running deployment these — and
    `loginTheme` before them — must be set by hand once in the admin console.

### Fixed (deployment ↔ migrator)

- **`optimce-migrator` now receives a URL for every database it manages.** The image's
  `database.config` had grown a second entry (`billing`), but this deployment supplied
  only `OPTIMCE_CRM_DATABASE_URL`. The migrator resolves its whole config up front and
  raises on the first missing variable, so the next migration run would have exited 1
  with a "configuration error" that names an environment variable and not this repo.
  The block now passes all three URLs — CRM, billing and administrative-document — each
  as that database's owning role, with a comment explaining why a missing one is fatal.

### Removed

- The seed step in `postgres/provision/provision.sh`, and with it `SKIP_SEEDS`.
  The monorepo re-applies `/seeds/<db>/*.sql` on every `up`, which is right for
  development and wrong here: in production what a database contains must be a
  function of its migration history, not of how many times it has been restarted.
  Reference data is applied once, as a migration. This is the only intentional
  behavioural difference between the two copies of the script.

### Changed

- **Database consolidation.** The five application databases (`crm_db`,
  `allocation_key_local`, `simulation_key_local`, `news_board_local`,
  `billing_local`) now live in a single `postgres` instance instead of five, each
  owned by its own login role. `keycloak-db` deliberately remains separate.
  Applying this to a running deployment is a scheduled maintenance window, not an
  in-place upgrade.
- **Least privilege.** No service connects as the `postgres` superuser any more.
  Each connects as `<service>_svc`; `PUBLIC` cannot `CONNECT` to any application
  database. What an annexe may write to `crm_db` is now enforced by the database
  rather than by convention.
- The five `*_DB_PASSWORD` variables change meaning: each is now one login role's
  password rather than an instance superuser's. `KEYCLOAK_DB_PASSWORD` is
  unchanged.
- The `postgres:18-alpine` image is now digest-pinned.
- Backups: the six per-database jobs are replaced by `db-backup` (all five
  databases plus `pg_dumpall --globals-only`) and the unchanged
  `keycloak-db-backup`. Filenames keep their existing pattern.
- The vendored schemas moved from `<service>-db/docker-entrypoint-initdb.d/init.sql`
  to `docker-compose/schemas/<database>.sql`. They are disaster-recovery baselines,
  applied only to a database with no tables.

### Added

- `docker-compose/postgres/` — the single provisioning path (`provision.sh` plus
  its SQL), which converges roles, passwords, databases, ownership, `CONNECT`
  ACLs and the CRM grant matrix on every start, and the two verification scripts
  that prove the result.
- `./docker-stack.sh verify` — runs the isolation and positive-write proofs.
  `positive-writes.sh` is not optional: a missing `audit_log` grant is silent at
  runtime, so the API returns 200 and the audit row simply never appears.
- `POSTGRES_SUPERUSER_PASSWORD` in `docker-compose/.env`.
- `.gitattributes` pinning the provisioning scripts and SQL to LF endings.

### Notes

- `optimce-migrator` now runs as `crm_svc`. **Re-run `postgres-init` after any
  migrator run** — tables it creates arrive ungranted until the grants converge.
- The six pre-consolidation volumes are retained but unreferenced, as the
  rollback path. Do not run `docker compose down -v` or `docker volume prune`
  while the rollback window is open.
