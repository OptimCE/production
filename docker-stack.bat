@echo off
setlocal EnableDelayedExpansion

set "COMPOSE_FILE=docker-compose\docker-compose.yml"
set "ENV_FILE=docker-compose\.env"
set "WAIT_INIT_SECONDS=30"
set "WAIT_BACKEND_SECONDS=30"
set "PULL_IMAGES=true"
set "MIGRATE_DRY_RUN=false"
set "DOCKER_COMPOSE_CMD="

if "%~1"=="" goto :usage

set "COMMAND=%~1"
shift
set "REST="
:collect_args
if "%~1"=="" goto :done_collect
set "REST=!REST! %~1"
shift
goto :collect_args
:done_collect

call :resolve_compose_cmd
if errorlevel 1 exit /b 1

rem Every branch returns !errorlevel!, never %errorlevel%. Inside a parenthesised
rem block %errorlevel% is expanded when the block is PARSED, before its `call`
rem runs, so it held the value from before the command and every command
rem exited 0 even when it had failed. survey-ean answers 0/1/2, and that code is
rem its whole answer.
if /i "%COMMAND%"=="start" (
    call :parse_start_options !REST!
    if errorlevel 1 exit /b 1
    call :start_stack
    exit /b !errorlevel!
)
if /i "%COMMAND%"=="stop" (
    call :stop_stack
    exit /b !errorlevel!
)
if /i "%COMMAND%"=="restart" (
    call :parse_start_options !REST!
    if errorlevel 1 exit /b 1
    call :restart_stack
    exit /b !errorlevel!
)
if /i "%COMMAND%"=="pull" (
    call :pull_all
    exit /b !errorlevel!
)
if /i "%COMMAND%"=="migrate" (
    call :parse_migrate_options !REST!
    if errorlevel 1 exit /b 1
    call :migrate_stack
    exit /b !errorlevel!
)
if /i "%COMMAND%"=="verify" (
    call :verify_stack
    exit /b !errorlevel!
)
if /i "%COMMAND%"=="survey-ean" (
    call :survey_ean
    exit /b !errorlevel!
)
if /i "%COMMAND%"=="sync-realm" (
    call :check_docker_service
    if errorlevel 1 exit /b 1
    call :sync_realm
    exit /b !errorlevel!
)
if /i "%COMMAND%"=="mqtt-cert" (
    call :mqtt_cert
    exit /b !errorlevel!
)
if /i "%COMMAND%"=="renew-certs" (
    call :renew_certs
    exit /b !errorlevel!
)
if /i "%COMMAND%"=="help" goto :usage
if /i "%COMMAND%"=="-h" goto :usage
if /i "%COMMAND%"=="--help" goto :usage

echo Unknown command: %COMMAND%
goto :usage

:usage
echo Usage: docker-stack.bat ^<command^> [options]
echo.
echo Commands:
echo   start       Pull images (optional) and start init, backend, frontend, then
echo               signature (SIGNATURE_ENABLED=true) and live-data
echo   stop        Stop every profile (backups first)
echo   restart     Pull images (optional), then stop, then start
echo   pull        Pull every image, the migrator's included; stops nothing
echo   migrate     Apply pending database migrations, then re-converge the grants
echo   verify      Prove the database isolation and the CRM grant matrix
echo   sync-realm  Apply the kc-admin-api scope, the social login providers and Keycloak's SMTP
echo               (AUTH_IDP_* in .env) to the running Keycloak realm
echo   survey-ean  Report every stored EAN that is not 18 digits (read-only)
echo   mqtt-cert   Issue the MQTT broker's certificate (once; needs the DNS record)
echo   renew-certs Renew every certificate due, reload nginx and the broker
echo   help        Show this help message
echo.
echo Options (for start/restart):
echo   --no-pull                  Skip image pull before starting
echo   --wait-init ^<seconds^>      Wait after init profile (default: 30)
echo   --wait-backend ^<seconds^>   Wait after backend profile (default: 30)
echo.
echo Options (for migrate):
echo   --no-pull                  Skip the optimce-migrator image pull
echo   --dry-run                  Report pending migrations without applying them
exit /b 1

:resolve_compose_cmd
where docker-compose >nul 2>&1
if not errorlevel 1 (
    set "DOCKER_COMPOSE_CMD=docker-compose"
    echo Docker Compose detected: docker-compose
    exit /b 0
)
where docker >nul 2>&1
if not errorlevel 1 (
    docker compose version >nul 2>&1
    if not errorlevel 1 (
        set "DOCKER_COMPOSE_CMD=docker compose"
        echo Docker Compose detected: docker compose
        exit /b 0
    )
)
echo Docker Compose is not installed.
exit /b 1

:check_docker_service
docker info >nul 2>&1
if errorlevel 1 (
    echo Docker service is not active.
    exit /b 1
)
echo Docker service is active.
exit /b 0

:pull_images
rem Fatal for the platform's own images; live-data and signature separately and
rem non-fatally - see pull_images in docker-stack.sh.
%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --profile init --profile backend --profile frontend pull
if errorlevel 1 exit /b 1
findstr /r /c:"^LIVE_DATA_ENABLED=false" "%ENV_FILE%" >nul 2>&1
if errorlevel 1 (
    %DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --env-file "%ENV_FILE%" --profile backend --profile live-data pull mosquitto live-data live-data-worker
    if errorlevel 1 echo WARNING: could not pull the live-data images. Continuing.
)
findstr /r /c:"^SIGNATURE_ENABLED=true" "%ENV_FILE%" >nul 2>&1
if not errorlevel 1 (
    %DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --env-file "%ENV_FILE%" --profile backend --profile signature pull signature signature-worker
    if errorlevel 1 echo WARNING: could not pull the signature images. Continuing.
)
exit /b 0

:pull_all
call :check_docker_service
if errorlevel 1 exit /b 1
call :pull_images
if errorlevel 1 exit /b 1
%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --profile backend --profile migration pull optimce-migrator
if errorlevel 1 exit /b 1
echo Every image is on this host. Nothing was stopped or started.
exit /b 0

:restart_stack
rem Pull BEFORE stop - see restart_stack in docker-stack.sh.
if "%PULL_IMAGES%"=="true" (
    call :check_docker_service
    if errorlevel 1 exit /b 1
    call :pull_images
    if errorlevel 1 exit /b 1
    set "PULL_IMAGES=false"
)
call :stop_stack
call :start_stack
exit /b %errorlevel%

:start_stack
call :check_docker_service
if errorlevel 1 exit /b 1

if "%PULL_IMAGES%"=="true" (
    call :pull_images
    if errorlevel 1 exit /b 1
)

%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --profile init --env-file "%ENV_FILE%" up -d
if errorlevel 1 exit /b 1

echo Waiting for initialization to complete...
timeout /t %WAIT_INIT_SECONDS% /nobreak >nul

%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --profile backend --env-file "%ENV_FILE%" up -d
if errorlevel 1 exit /b 1

echo Waiting for backend initialization to complete...
timeout /t %WAIT_BACKEND_SECONDS% /nobreak >nul

call :check_frontend_config
if errorlevel 1 exit /b 1

%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --profile frontend --env-file "%ENV_FILE%" up -d
if errorlevel 1 exit /b 1

call :start_signature
call :start_live_data
call :sync_realm
exit /b !errorlevel!

rem LAST, and loud - see sync_realm in docker-stack.sh. Everything is up when it
rem runs; without the kc-admin-api scope crm-backend cannot create or change a
rem community in Keycloak (401 from the admin API).
:sync_realm
echo Syncing the Keycloak realm (admin API scope, social login providers)...
%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --profile realm-sync --env-file "%ENV_FILE%" run --rm -T keycloak-realm-sync
if errorlevel 1 (
    echo.
    echo ERROR: the Keycloak realm sync failed ^(see above^). The platform is up, but
    echo   until it succeeds crm-backend cannot create or change communities in Keycloak.
    echo   Usual cause: KEYCLOAK_SYNC_ADMIN_USERNAME/PASSWORD ^(default: admin and
    echo   KEYCLOAK_BOOTSTRAP_ADMIN_PASSWORD^) is not a working master-realm administrator.
    echo   Fix %ENV_FILE%, then: docker-stack.bat sync-realm
    exit /b 1
)
exit /b 0

:start_signature
rem Only with SIGNATURE_ENABLED=true, and NON-FATAL - see start_signature in
rem docker-stack.sh. Without it a restart left in-app signing (and every data
rem export that lists signature) down.
findstr /r /c:"^SIGNATURE_ENABLED=true" "%ENV_FILE%" >nul 2>&1
if errorlevel 1 (
    echo signature: off ^(SIGNATURE_ENABLED is not true in %ENV_FILE%^) - not started.
    exit /b 0
)
echo Starting signature (a failure here leaves the rest of the platform running)...
%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --env-file "%ENV_FILE%" --profile backend --profile signature up -d
if errorlevel 1 (
    echo.
    echo WARNING: the signature profile did not start cleanly. Everything else is up.
    echo   Seal, TSA and step-up: the signature block of docker-compose\.env.example
)
exit /b 0

:start_live_data
rem LAST and NON-FATAL, deliberately - see start_live_data in docker-stack.sh.
rem A half-configured live-data must never keep the reverse proxy down.
findstr /r /c:"^LIVE_DATA_ENABLED=false" "%ENV_FILE%" >nul 2>&1
if not errorlevel 1 (
    echo live-data: off ^(LIVE_DATA_ENABLED=false in %ENV_FILE%^) - not started.
    exit /b 0
)
echo Starting live-data (a failure here leaves the rest of the platform running)...
%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --env-file "%ENV_FILE%" --profile backend --profile live-data up -d
if errorlevel 1 (
    echo.
    echo WARNING: the live-data profile did not start cleanly. Everything else is up.
    echo   Usual causes: the live-data section of README.md
)
exit /b 0

:check_frontend_config
rem crm-frontend bind-mounts a SINGLE FILE, config.json, over the one inside the
rem image. Docker creates a missing bind source as a DIRECTORY, and nginx then
rem serves a directory where the SPA expects its configuration: the app loads to a
rem blank page with nothing useful in any log.
rem
rem The obvious fix - depends_on: crm-frontend-config on crm-frontend - is not
rem available: crm-frontend-config is in the `init` profile and crm-frontend in
rem `frontend`, and compose rejects a depends_on target that is not in an enabled
rem profile ("depends on undefined service"). It would break --profile frontend
rem up -d outright. This check is the substitute; `start` runs the init profile
rem first, so by here the file must exist.
set "FRONTEND_CFG=docker-compose\crm-frontend-config\config.json"

if exist "%FRONTEND_CFG%\" (
    echo ERROR: %FRONTEND_CFG% is a DIRECTORY.
    echo Docker created it because the init profile had not rendered the file yet.
    echo Remove it and re-run the init profile:
    echo     rmdir "%FRONTEND_CFG%"
    echo     %DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --profile init --env-file "%ENV_FILE%" up -d
    exit /b 1
)

if not exist "%FRONTEND_CFG%" (
    echo ERROR: %FRONTEND_CFG% does not exist.
    echo It is rendered from config.template.json by the init profile.
    echo Run the init profile before the frontend profile.
    exit /b 1
)
exit /b 0

:stop_stack
echo Running backups before stopping...
call :do_backup
rem live-data and signature included: left out, their containers keep running and
rem `down` fails to remove the networks they are attached to. (signature is
rem started by this script only with SIGNATURE_ENABLED=true; it may also have
rem been started by hand.)
%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --profile init --profile backend --profile frontend --profile live-data --profile signature down
exit /b %errorlevel%

:do_backup
rem Three jobs. db-backup loops the application databases plus the cluster
rem globals; keycloak-db-backup covers the separate Keycloak instance;
rem mosquitto-backup copies the broker's dynamic-security.json, every enrolled
rem device's credential. A failure is reported but does not abort the others.
for %%J in (db-backup keycloak-db-backup mosquitto-backup) do (
    echo Running %%J...
    %DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --env-file "%ENV_FILE%" --profile backup run --rm %%J
    if errorlevel 1 echo %%J failed
)
echo Backups completed.
exit /b 0

:verify_stack
rem Runs both scripts inside the postgres-init image, so no psql is needed on the
rem host and all five role passwords come from the environment compose already
rem assembles. cmd.exe does not rewrite container paths, so no MSYS_NO_PATHCONV
rem here — unlike docker-stack.sh under Git Bash.
set "VERIFY_STATUS=0"

echo Proving database isolation...
%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --profile backend --env-file "%ENV_FILE%" run --rm --no-deps --entrypoint sh postgres-init /postgres/verify/isolation.sh
if errorlevel 1 set "VERIFY_STATUS=1"

echo.
echo Proving every granted CRM write lands...
%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --profile backend --env-file "%ENV_FILE%" run --rm --no-deps --entrypoint sh postgres-init /postgres/verify/positive-writes.sh
if errorlevel 1 set "VERIFY_STATUS=1"

if "%VERIFY_STATUS%"=="1" (
    echo.
    echo Verification FAILED. See docker-compose\postgres\README.md.
    exit /b 1
)
echo.
echo Verification passed.
exit /b 0

:survey_ean
rem Read-only: every statement in the script is a SELECT. Run it BEFORE migrate
rem whenever the migrator carries CRM migration 12, which refuses to add the
rem meter.ean CHECK while any row is not 18 digits. The exit code is the
rem script's own: 0 clean, 1 non-conforming meter.ean rows, 2 a probe could
rem not run. Deliberately not part of verify, which one legacy row must not
rem turn red.
%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --profile backend --env-file "%ENV_FILE%" run --rm --no-deps --entrypoint sh postgres-init /postgres/verify/ean-survey.sh
exit /b %errorlevel%

:mqtt_cert
rem FIRST issuance of the MQTT broker's certificate - see mqtt_cert in
rem docker-stack.sh. Needs the DNS record pointing at this host and the reverse
rem proxy answering on port 80.
call :check_docker_service
if errorlevel 1 exit /b 1
findstr /r /c:"^LIVE_DATA_BROKER_PUBLIC_HOST=." "%ENV_FILE%" >nul 2>&1
if errorlevel 1 (
    echo LIVE_DATA_BROKER_PUBLIC_HOST is not set in %ENV_FILE%.
    exit /b 1
)
%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --env-file "%ENV_FILE%" --profile certs run --rm certbot-mqtt
if errorlevel 1 exit /b 1
call :refresh_broker_certificate
exit /b 0

:refresh_broker_certificate
rem Copies the certificate into the broker's volume; restarts the broker only when
rem it changed, so a no-op renewal never drops the devices' connections.
set "CERT_LOG=%TEMP%\optimce-mosquitto-certs.log"
%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --env-file "%ENV_FILE%" --profile backend --profile live-data run --rm mosquitto-certs > "%CERT_LOG%" 2>&1
type "%CERT_LOG%"
findstr /c:"certificate changed: yes" "%CERT_LOG%" >nul 2>&1
if not errorlevel 1 (
    echo Restarting the broker to load the new certificate...
    %DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --env-file "%ENV_FILE%" --profile backend --profile live-data restart mosquitto
)
del "%CERT_LOG%" >nul 2>&1
exit /b 0

:renew_certs
rem Every lineage - web and broker - then each consumer reloads. See renew_certs
rem in docker-stack.sh for the schedule and why the broker half matters.
call :check_docker_service
if errorlevel 1 exit /b 1
set "RENEW_STATUS=0"
%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --env-file "%ENV_FILE%" --profile frontend run --rm certbot renew --webroot -w /webroot --non-interactive
if errorlevel 1 set "RENEW_STATUS=1"
%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --env-file "%ENV_FILE%" --profile frontend exec -T reverse-proxy nginx -s reload
findstr /r /c:"^LIVE_DATA_BROKER_PUBLIC_HOST=." "%ENV_FILE%" >nul 2>&1
if not errorlevel 1 call :refresh_broker_certificate
%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --env-file "%ENV_FILE%" --profile frontend run --rm certbot certificates
if "%RENEW_STATUS%"=="1" (
    echo Renewal reported a FAILURE - read the certbot output above.
    exit /b 1
)
exit /b 0

:migrate_stack
rem The migrator is in the `migration` profile but depends_on postgres and
rem postgres-init, which are in `backend` - so BOTH profiles must be active or
rem compose refuses the project with "depends on undefined service". Naming the
rem service keeps the run scoped to it; its dependencies are already up.
call :check_docker_service
if errorlevel 1 exit /b 1

if "%PULL_IMAGES%"=="true" (
    %DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --profile backend --profile migration pull optimce-migrator
    if errorlevel 1 exit /b 1
)

if "%MIGRATE_DRY_RUN%"=="true" goto :migrate_dry_run

echo Applying pending migrations...
echo.
echo NOTE: the annexe migrations take ACCESS EXCLUSIVE on generation/simulation.
echo       With lock_timeout at its default of 0, a running allocation-key or
echo       simulation-key worker holding a transaction makes this wait forever -
echo       and every later query then queues behind it. Stop those four services
echo       first, or run this before the backend profile is up.
echo.

rem Each migration commits in its own transaction, so a failure part-way leaves
rem earlier ones APPLIED and ungranted. postgres-init must run over whatever landed
rem BEFORE we report the failure - a missing CRM grant is silent at runtime. Hence
rem the explicit status flag rather than `exit /b %errorlevel%`, which would carry
rem the exit code of postgres-init instead.
set "MIGRATE_STATUS=0"
%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --profile backend --profile migration --env-file "%ENV_FILE%" run --rm optimce-migrator
if errorlevel 1 set "MIGRATE_STATUS=1"

echo.
echo Re-converging grants over whatever the migrator created...
%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --profile backend --env-file "%ENV_FILE%" run --rm postgres-init

if "%MIGRATE_STATUS%"=="1" (
    echo.
    echo Migration FAILED. Grants were converged over what landed.
    echo Each migration commits separately - check schema_version in each
    echo database before retrying.
    exit /b 1
)
echo.
echo Migrations applied and grants converged. Run docker-stack.bat verify next.
exit /b 0

:migrate_dry_run
rem --no-deps: without it compose starts the finished postgres-init again, and a
rem report would change the grants (one release WITHDRAWS a privilege the old
rem images still use). So postgres must already be up.
echo Reporting pending migrations (nothing will be applied)...
%DOCKER_COMPOSE_CMD% -f "%COMPOSE_FILE%" --profile backend --profile migration --env-file "%ENV_FILE%" run --rm --no-deps optimce-migrator --dry-run
if not errorlevel 1 exit /b 0
echo.
echo The report FAILED. It starts nothing: if postgres is down, start it first
echo (compose --profile backend up -d postgres).
exit /b 1

:parse_migrate_options
if "%~1"=="" exit /b 0
if /i "%~1"=="--no-pull" (
    set "PULL_IMAGES=false"
    shift
    goto :parse_migrate_options
)
if /i "%~1"=="--dry-run" (
    set "MIGRATE_DRY_RUN=true"
    shift
    goto :parse_migrate_options
)
echo Unknown option: %~1
exit /b 1

:parse_start_options
if "%~1"=="" exit /b 0
if /i "%~1"=="--no-pull" (
    set "PULL_IMAGES=false"
    shift
    goto :parse_start_options
)
if /i "%~1"=="--wait-init" (
    if "%~2"=="" (
        echo Missing value for --wait-init
        exit /b 1
    )
    set "WAIT_INIT_SECONDS=%~2"
    shift
    shift
    goto :parse_start_options
)
if /i "%~1"=="--wait-backend" (
    if "%~2"=="" (
        echo Missing value for --wait-backend
        exit /b 1
    )
    set "WAIT_BACKEND_SECONDS=%~2"
    shift
    shift
    goto :parse_start_options
)
echo Unknown option: %~1
exit /b 1