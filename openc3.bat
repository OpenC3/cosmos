@echo off
setlocal ENABLEDELAYEDEXPANSION

REM Detect if this is a development (build) environment or runtime environment
REM by checking for compose-build.yaml
set OPENC3_DEVEL=0
if exist "%~dp0compose-build.yaml" (
  set OPENC3_DEVEL=1
)

REM Detect if this is enterprise by checking for enterprise-specific services
set OPENC3_ENTERPRISE=0
if exist "%~dp0compose-build.yaml" (
  findstr /C:"openc3-enterprise-gem" "%~dp0compose-build.yaml" >nul 2>&1
  if !ERRORLEVEL! == 0 (
    set OPENC3_ENTERPRISE=1
  )
)
if !OPENC3_ENTERPRISE! == 0 (
  if exist "%~dp0compose.yaml" (
    findstr /C:"openc3-metrics" "%~dp0compose.yaml" >nul 2>&1
    if !ERRORLEVEL! == 0 (
      set OPENC3_ENTERPRISE=1
    )
  )
)

REM Set display name based on enterprise flag
if "%OPENC3_ENTERPRISE%" == "1" (
  set COSMOS_NAME=COSMOS Enterprise
) else (
  set COSMOS_NAME=COSMOS Core
)

REM Detect container runtime (docker or podman)
set CONTAINER_CMD=
where docker >nul 2>&1 && set CONTAINER_CMD=docker
if not defined CONTAINER_CMD (
  where podman >nul 2>&1 && set CONTAINER_CMD=podman
)
if not defined CONTAINER_CMD (
  echo Neither docker nor podman found! 1>&2
  exit /b 1
)

REM Detect compose command. Never fall back to podman-compose; COSMOS only
REM supports docker-compose as the standalone compose tool, even under podman.
set CONTAINER_COMPOSE_CMD=
%CONTAINER_CMD% compose version >nul 2>&1 && set CONTAINER_COMPOSE_CMD=%CONTAINER_CMD% compose
if not defined CONTAINER_COMPOSE_CMD (
  where docker-compose >nul 2>&1 && set CONTAINER_COMPOSE_CMD=docker-compose
)
if not defined CONTAINER_COMPOSE_CMD (
  echo No compose command found! 1>&2
  exit /b 1
)

REM Merge a user-provided compose.override.yaml (if present) on top of
REM compose.yaml so local customizations layer on without editing compose.yaml.
REM COSMOS ships only compose.override.example.yaml, which is not loaded, so
REM upgrades never touch the user's file.
REM See https://github.com/OpenC3/cosmos/issues/3024
set COMPOSE_OVERRIDE=
if exist "%~dp0compose.override.yaml" (
  set COMPOSE_OVERRIDE=-f "%~dp0compose.override.yaml"
)

REM Env files: .env ships the upstream defaults (tracked). .env.local (if
REM present) is loaded last so its values override .env. .env.local is
REM gitignored, so it is the place to put SECRET overrides (passwords, keys)
REM that must NOT be checked in. Compose interpolation precedence is:
REM   shell env  >  last --env-file  >  earlier --env-file
REM so a value in .env.local wins over the same value in .env. Once we pass
REM --env-file explicitly, Compose stops auto-loading .env from the cwd,
REM which is why .env must be listed explicitly here.
REM See https://github.com/OpenC3/cosmos/issues/3710
set COMPOSE_ENV_FILES=--env-file "%~dp0.env"
if exist "%~dp0.env.local" (
  set COMPOSE_ENV_FILES=!COMPOSE_ENV_FILES! --env-file "%~dp0.env.local"
)

REM cacert.pem is replaced by upgrades, so users put private CAs in
REM cacert.local.pem. compose.yaml mounts one file, so join the two. Running
REM containers have the bundle mounted: write it only on a change, and never
REM from a failed read. Keep an existing bundle current without
REM cacert.local.pem too: .env.local may select it, with a CA the user removed.
set "CACERT_LOCAL="
if exist "%~dp0cacert.pem.bundle" set "CACERT_LOCAL=nul"
if exist "%~dp0cacert.local.pem" set "CACERT_LOCAL=%~dp0cacert.local.pem"
if exist "%~dp0cacert.pem" if defined CACERT_LOCAL (
  set "CACERT_TMP=%TEMP%\openc3_cacert_%RANDOM%%RANDOM%.pem"
  (type "%~dp0cacert.pem" && echo. && type "!CACERT_LOCAL!") > "!CACERT_TMP!" && (
    fc /b "!CACERT_TMP!" "%~dp0cacert.pem.bundle" >nul 2>&1 || copy /y "!CACERT_TMP!" "%~dp0cacert.pem.bundle" >nul
  ) || (
    @echo WARNING: Could not update cacert.pem.bundle, so TLS connections may fail. Check its permissions and the disk space, then run this again. 1>&2
  )
  del "!CACERT_TMP!" >nul 2>&1
  if exist "%~dp0cacert.pem.bundle" if not "!CACERT_LOCAL!"=="nul" if not defined OPENC3_CACERT_FILE set "OPENC3_CACERT_FILE=./cacert.pem.bundle"
)

REM Load the env files now, with delayed expansion DISABLED, so values that
REM contain '!' (common in the passwords .env.local is meant to hold) are
REM stored literally instead of being eaten by delayed expansion. Delayed
REM expansion is re-enabled immediately afterwards for the rest of the script;
REM variables set in the outer scope are inherited by the inner one and both
REM scopes are popped when the script exits.
setlocal DisableDelayedExpansion
CALL :load_env
setlocal EnableDelayedExpansion

if "%1" == "" (
  GOTO usage
)
if "%1" == "--help" (
  GOTO usage
)
if "%1" == "-h" (
  GOTO usage
)
if "%1" == "cli" (
  set params=%*
  call set params=%%params:*%1=%%
  call :warn_paths_outside_cd !params!
  REM Start (and remove when done --rm) the cmd-tlm-api container with the current working directory
  REM mapped as volume (-v) /openc3/local and container working directory (-w) also set to /openc3/local.
  REM This allows tools running in the container to have a consistent path to the current working directory.
  REM Run the command "ruby /openc3/bin/openc3cli" with all parameters ignoring the first.
  REM Note: The service name is always openc3-cosmos-cmd-tlm-api; compose.yaml pulls the correct image
  REM (enterprise or non-enterprise) based on environment variables.
  if "%OPENC3_ENTERPRISE%" == "1" (
    !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! -f %~dp0compose.yaml !COMPOSE_OVERRIDE! run -it --rm -v %cd%:/openc3/local -w /openc3/local -e OPENC3_API_USER=!OPENC3_API_USER! -e OPENC3_API_PASSWORD=!OPENC3_API_PASSWORD! --no-deps openc3-cosmos-cmd-tlm-api ruby /openc3/bin/openc3cli !params!
  ) else (
    !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! -f %~dp0compose.yaml !COMPOSE_OVERRIDE! run -it --rm -v %cd%:/openc3/local -w /openc3/local -e OPENC3_API_PASSWORD=!OPENC3_API_PASSWORD! --no-deps openc3-cosmos-cmd-tlm-api ruby /openc3/bin/openc3cli !params!
  )
  GOTO :EOF
)
if "%1" == "cliroot" (
  set params=%*
  call set params=%%params:*%1=%%
  call :warn_paths_outside_cd !params!
  REM Note: The service name is always openc3-cosmos-cmd-tlm-api; compose.yaml pulls the correct image
  REM (enterprise or non-enterprise) based on environment variables.
  if "%OPENC3_ENTERPRISE%" == "1" (
    !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! -f %~dp0compose.yaml !COMPOSE_OVERRIDE! run -it --rm --user=root -v %cd%:/openc3/local -w /openc3/local -e OPENC3_API_USER=!OPENC3_API_USER! -e OPENC3_API_PASSWORD=!OPENC3_API_PASSWORD! --no-deps openc3-cosmos-cmd-tlm-api ruby /openc3/bin/openc3cli !params!
  ) else (
    !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! -f %~dp0compose.yaml !COMPOSE_OVERRIDE! run -it --rm --user=root -v %cd%:/openc3/local -w /openc3/local -e OPENC3_API_PASSWORD=!OPENC3_API_PASSWORD! --no-deps openc3-cosmos-cmd-tlm-api ruby /openc3/bin/openc3cli !params!
  )
  GOTO :EOF
)
if "%1" == "start" (
  GOTO startup
)
if "%1" == "stop" (
  GOTO stop
)
if "%1" == "list" (
  GOTO list
)
if "%1" == "status" (
  GOTO status
)
if "%1" == "cleanup" (
  GOTO cleanup
)
if "%1" == "build" (
  GOTO build
)
if "%1" == "run" (
  GOTO run
)
if "%1" == "dev" (
  GOTO dev
)
if "%1" == "test" (
  GOTO test
)
if "%1" == "upgrade" (
  GOTO upgrade
)
if "%1" == "util" (
  GOTO util
)

GOTO usage

:startup
  if "%OPENC3_DEVEL%" == "1" (
    CALL openc3 build || exit /b
    !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! -f compose.yaml !COMPOSE_OVERRIDE! up -d
  ) else (
    !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! -f compose.yaml !COMPOSE_OVERRIDE! up -d
  )
  @echo off
GOTO :EOF

:stop
  !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! stop openc3-operator
  !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! stop openc3-cosmos-script-runner-api
  !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! stop openc3-cosmos-cmd-tlm-api
  if "%OPENC3_ENTERPRISE%" == "1" (
    !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! stop openc3-metrics
  )
  timeout /t 5 /nobreak
  !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! -f compose.yaml !COMPOSE_OVERRIDE! down -t 30
  @echo off
GOTO :EOF

:list
  REM Build the list of compose files to query
  set "COMPOSE_FILES=-f %~dp0compose.yaml"
  if "%OPENC3_DEVEL%" == "1" (
    if exist "%~dp0compose-build.yaml" (
      set "COMPOSE_FILES=!COMPOSE_FILES! -f %~dp0compose-build.yaml"
    )
  )
  REM Get image repositories from compose config
  REM Strip docker.io/ prefix and :tag suffix so we match all tags per repository
  set "FILTER_ARGS="
  for /f "delims=" %%i in ('!CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! !COMPOSE_FILES! config --images 2^>nul') do (
    set "IMG=%%i"
    set "IMG=!IMG:docker.io/=!"
    REM Strip :tag suffix by splitting on colon
    for /f "tokens=1 delims=:" %%r in ("!IMG!") do set "REPO=%%r"
    REM Check if any local images exist for this repository
    for /f %%q in ('!CONTAINER_CMD! images -q "!REPO!" 2^>nul') do (
      set "FILTER_ARGS=!FILTER_ARGS! --filter reference=!REPO!"
    )
  )
  if "!FILTER_ARGS!" == "" (
    @echo No %COSMOS_NAME% images found locally.
    GOTO :EOF
  )
  !CONTAINER_CMD! images --format "table {{.Repository}}\t{{.Tag}}\t{{.ID}}\t{{.CreatedSince}}\t{{.Size}}" !FILTER_ARGS!
  @echo off
GOTO :EOF

:status
  !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! -f %~dp0compose.yaml !COMPOSE_OVERRIDE! ps
  @echo off
GOTO :EOF

:cleanup
  if "%2" == "force" (
    goto :cleanup_y
  )
  if "%3" == "force" (
    goto :cleanup_y
  )

:try_cleanup
  REM After an upgrade from an older version, cmd can resume anywhere in this
  REM file. %1 is still 'upgrade' then, so never offer or run a cleanup.
  if not "%1" == "cleanup" GOTO :EOF
  set /P c=Are you sure? Cleanup removes ALL docker volumes and all %COSMOS_NAME% data! [Y/N]?
  if /I "!c!" EQU "Y" goto :cleanup_y
  if /I "!c!" EQU "N" goto :EOF
goto :try_cleanup

:cleanup_y
  if "%1" == "cleanup" !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! -f compose.yaml !COMPOSE_OVERRIDE! down -t 30 -v

  if "%2" == "local" (
    FOR /d %%a IN (%~dp0plugins\DEFAULT\*) DO RD /S /Q "%%a"
    FOR %%a IN (%~dp0plugins\DEFAULT\*) DO IF /i NOT "%%~nxa"=="README.md" DEL "%%a"
  )
  @echo off
GOTO :EOF

:build
  if "%OPENC3_DEVEL%" == "0" (
    @echo Error: 'build' command is only available in development environments 1>&2
    @echo This appears to be a runtime-only installation. 1>&2
    exit /b 1
  )
  CALL scripts\windows\openc3_setup || exit /b
  if "%OPENC3_ENTERPRISE%" == "1" (
    REM Enterprise: build core images first when OPENC3_TAG=latest, then enterprise
    CALL :build_core_images
    !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! -f compose.yaml !COMPOSE_OVERRIDE! -f compose-build.yaml build openc3-enterprise-gem || GOTO :pull_failed
  ) else (
    !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! -f compose.yaml !COMPOSE_OVERRIDE! -f compose-build.yaml build openc3-ruby || GOTO :pull_failed
    !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! -f compose.yaml !COMPOSE_OVERRIDE! -f compose-build.yaml build openc3-base || GOTO :pull_failed
    !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! -f compose.yaml !COMPOSE_OVERRIDE! -f compose-build.yaml build openc3-node || GOTO :pull_failed
  )
  !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! -f compose.yaml !COMPOSE_OVERRIDE! -f compose-build.yaml build || GOTO :pull_failed
  @echo off
GOTO :EOF

:run
  !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! -f compose.yaml !COMPOSE_OVERRIDE! up -d || GOTO :pull_failed
  @echo off
GOTO :EOF

:dev
  !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! -f compose.yaml !COMPOSE_OVERRIDE! -f compose-dev.yaml up -d
  @echo off
GOTO :EOF

:test
  REM Building COSMOS
  CALL scripts\windows\openc3_setup || exit /b
  !CONTAINER_COMPOSE_CMD! !COMPOSE_ENV_FILES! -f compose.yaml !COMPOSE_OVERRIDE! -f compose-build.yaml build
  set args=%*
  call set args=%%args:*%1=%%
  REM Running tests
  CALL scripts\windows\openc3_test %args% || exit /b
  @echo off
GOTO :EOF

:upgrade
  if "%OPENC3_DEVEL%" == "1" (
    @echo Error: 'upgrade' command is only available in runtime environments 1>&2
    @echo This appears to be a development installation. 1>&2
    exit /b 1
  )
  REM Send the remaining arguments to openc3_upgrade
  set args=%*
  call set args=%%args:*%1=%%
  REM The upgrade can rewrite this file, and cmd re-reads it from disk after
  REM CALL returns, so return on the same line rather than reading another.
  CALL scripts\windows\openc3_upgrade %args% & exit /b

:util
  REM Send the remaining arguments to openc3_util
  CALL :resolve_max_map_count
  set args=%*
  call set args=%%args:*%1=%%
  CALL scripts\windows\openc3_util %args% || exit /b
  @echo off
GOTO :EOF

:resolve_max_map_count
  REM Resolve OPENC3_MAX_MAP_COUNT from the env file if not already set. The
  REM value is defined once in .env; deliberately no fallback here so this and
  REM .env can never disagree. openc3_util reports the error if it stays unset.
  if not defined OPENC3_MAX_MAP_COUNT FOR /F "tokens=1,* delims==" %%a in ('findstr /B /C:"OPENC3_MAX_MAP_COUNT=" "%~dp0.env" 2^>nul') do set "OPENC3_MAX_MAP_COUNT=%%b"
  exit /b 0

:resolve_openc3_tag
  REM Resolve OPENC3_TAG from the env files if not already set.
  REM .env.local is checked first so its override wins over the .env default.
  if not defined OPENC3_TAG if exist "%~dp0.env.local" FOR /F "tokens=1,* delims==" %%a in ('findstr /B /C:"OPENC3_TAG=" "%~dp0.env.local" 2^>nul') do set "OPENC3_TAG=%%b"
  if not defined OPENC3_TAG FOR /F "tokens=1,* delims==" %%a in ('findstr /B /C:"OPENC3_TAG=" "%~dp0.env" 2^>nul') do set "OPENC3_TAG=%%b"
  if not defined OPENC3_TAG set "OPENC3_TAG=latest"
  exit /b 0

:build_core_images
  REM Build all core images from the sibling cosmos repo when OPENC3_TAG=latest.
  CALL :resolve_openc3_tag
  if not "!OPENC3_TAG!" == "latest" exit /b 0
  set "CORE_DIR=%~dp0..\cosmos"
  if exist "!CORE_DIR!\compose-build.yaml" (
    @echo Building core images from !CORE_DIR! ...
    !CONTAINER_COMPOSE_CMD! --project-directory "!CORE_DIR!" -f "!CORE_DIR!\compose.yaml" -f "!CORE_DIR!\compose-build.yaml" build || exit /b
  ) else (
    @echo Warning: Core repo not found at !CORE_DIR! — using existing latest tagged images
  )
  exit /b 0

REM Reached when a compose build/run fails. We do NOT login automatically:
REM forcing a login would require credentials for public registries (e.g.
REM docker.io) and break air-gapped builds. Instead suggest logging in.
:pull_failed
  CALL :suggest_registry_login
  exit /b 1

REM Load the env files into the environment, .env first then .env.local so
REM .env.local overrides .env. findstr /V = print lines that don't match,
REM /B beginning of line, /L literal search string, /C:# match #
:load_env
  if exist "%~dp0.env" (
    FOR /F "tokens=*" %%i in ('findstr /V /B /L /C:# "%~dp0.env"') do SET %%i
  )
  if exist "%~dp0.env.local" (
    FOR /F "tokens=*" %%i in ('findstr /V /B /L /C:# "%~dp0.env.local"') do SET %%i
  )
  GOTO :EOF

:suggest_registry_login
  @echo. 1>&2
  @echo The command failed. If this was a registry authentication error (403), 1>&2
  @echo login to the registry and retry the command: 1>&2
  if defined OPENC3_REGISTRY (
    @echo   !CONTAINER_CMD! login !OPENC3_REGISTRY! 1>&2
  )
  if "!OPENC3_ENTERPRISE!" == "1" (
    if defined OPENC3_ENTERPRISE_REGISTRY (
      @echo   !CONTAINER_CMD! login !OPENC3_ENTERPRISE_REGISTRY! 1>&2
    )
  )
  if not defined OPENC3_REGISTRY (
    @echo   !CONTAINER_CMD! login ^<registry^> 1>&2
  )
  exit /b 0

REM 'cli' and 'cliroot' mount only the current directory (at /openc3/local) into a
REM throwaway (--rm) container, so a host path outside it doesn't exist there. The
REM CLI can't read it, and anything it writes there (e.g. xtce_converter --output)
REM is lost when the container exits, with no error. Warn about every argument that
REM resolves outside the current directory. CALL splits --opt=value and KEY=value
REM on "=", so the value is checked on its own. Paths under /openc3 are container
REM paths and are left alone.
:warn_paths_outside_cd
  set "_cwd=%cd%"
  if not "%_cwd:~-1%" == "\" set "_cwd=%_cwd%\"
:warn_paths_loop
  if "%~1" == "" exit /b 0
  set "_arg=%~1"
  if /i "!_arg:~0,7!" == "/openc3" goto warn_paths_next
  REM %~f1 resolves relative paths and ".." against the current directory. The
  REM leading "|" anchors the replacement so only a current directory prefix matches.
  REM Inside the block, !CD! and !_arg! are used rather than %cd% and %~1, which
  REM expand when the block is parsed and break it on a ")" in the path.
  set "_full=|%~f1\"
  if "!_full:|%_cwd%=!" == "!_full!" (
    @echo WARNING: '!_arg!' is outside the current directory ^(!CD!^). 1>&2
    @echo          Only the current directory is mounted into the container ^(at /openc3/local^), 1>&2
    @echo          so the CLI can't read that path, and anything it writes there is lost when 1>&2
    @echo          the container exits. Run from a directory that contains it and use a 1>&2
    @echo          relative path instead. 1>&2
  )
:warn_paths_next
  shift
  goto warn_paths_loop

:usage
  if "%OPENC3_DEVEL%" == "1" (
    if "%OPENC3_ENTERPRISE%" == "1" (
      @echo OpenC3 COSMOS - Command and Control System (Enterprise Development Installation) 1>&2
    ) else (
      @echo OpenC3 COSMOS - Command and Control System (Development Installation) 1>&2
    )
  ) else (
    if "%OPENC3_ENTERPRISE%" == "1" (
      @echo OpenC3 COSMOS - Command and Control System (Enterprise Runtime-Only Installation) 1>&2
    ) else (
      @echo OpenC3 COSMOS - Command and Control System (Runtime-Only Installation) 1>&2
    )
  )
  @echo Usage: %0 COMMAND [OPTIONS] 1>&2
  @echo. 1>&2
  @echo DESCRIPTION: 1>&2
  @echo   %COSMOS_NAME% is a command and control system for embedded systems. This script 1>&2
  if "%OPENC3_DEVEL%" == "1" (
    @echo   provides a convenient interface for building, running, testing, and managing 1>&2
    @echo   %COSMOS_NAME% in Docker containers. 1>&2
    @echo. 1>&2
    if "%OPENC3_ENTERPRISE%" == "1" (
      @echo   This is an ENTERPRISE DEVELOPMENT installation with source code and build capabilities. 1>&2
    ) else (
      @echo   This is a DEVELOPMENT installation with source code and build capabilities. 1>&2
    )
  ) else (
    @echo   provides a convenient interface for running, testing, and managing 1>&2
    @echo   %COSMOS_NAME% in Docker containers. 1>&2
    @echo. 1>&2
    if "%OPENC3_ENTERPRISE%" == "1" (
      @echo   This is an ENTERPRISE RUNTIME-ONLY installation using pre-built images. 1>&2
    ) else (
      @echo   This is a RUNTIME-ONLY installation using pre-built images. 1>&2
    )
  )
  @echo. 1>&2
  @echo COMMON COMMANDS: 1>&2
  if "%OPENC3_DEVEL%" == "1" (
    @echo   start                 Build and run %COSMOS_NAME% (equivalent to: build + run) 1>&2
    @echo                         This is the typical command to get %COSMOS_NAME% running. 1>&2
    @echo. 1>&2
  ) else (
    @echo   run                   Start %COSMOS_NAME% containers 1>&2
    @echo                         Access at: http://localhost:2900 1>&2
    @echo. 1>&2
  )
  @echo   stop                  Stop all running %COSMOS_NAME% containers gracefully 1>&2
  @echo                         Allows containers to shutdown cleanly. 1>&2
  @echo. 1>&2
  @echo   cli [COMMAND]         Run %COSMOS_NAME% CLI commands in a container 1>&2
  @echo                         Use 'cli help' for available commands 1>&2
  @echo                         Examples: 1>&2
  @echo                           %0 cli generate plugin MyPlugin 1>&2
  @echo                           %0 cli validate myplugin.gem 1>&2
  @echo. 1>&2
  @echo   cliroot [COMMAND]     Run %COSMOS_NAME% CLI commands as root user 1>&2
  @echo                         For operations requiring root privileges 1>&2
  @echo. 1>&2
  if "%OPENC3_DEVEL%" == "1" (
    @echo DEVELOPMENT COMMANDS: 1>&2
    @echo   build                 Build all %COSMOS_NAME% Docker containers from source 1>&2
    @echo                         Required before first run or after code changes. 1>&2
    @echo. 1>&2
    @echo   run                   Start %COSMOS_NAME% containers in detached mode 1>&2
    @echo                         Access at: http://localhost:2900 1>&2
    @echo. 1>&2
    @echo   dev                   Start %COSMOS_NAME% containers in development mode 1>&2
    @echo                         Uses compose-dev.yaml for development. 1>&2
    @echo. 1>&2
  )
  @echo   test [COMMAND]        Run test suites (rspec, playwright) 1>&2
  @echo                         Use '%0 test' to see available test commands. 1>&2
  @echo. 1>&2
  @echo   util [COMMAND]        Utility commands (encode, hash, etc.) 1>&2
  @echo                         Use '%0 util' to see available utilities. 1>&2
  @echo. 1>&2
  if "%OPENC3_DEVEL%" == "0" (
    @echo   upgrade               Upgrade %COSMOS_NAME% to latest version 1>&2
    @echo                         Downloads and installs latest release. 1>&2
    @echo. 1>&2
  )
  @echo STATUS: 1>&2
  @echo   list                  List %COSMOS_NAME% Docker images for this installation 1>&2
  @echo                         Only shows images belonging to the current installation. 1>&2
  @echo. 1>&2
  @echo   status                Show container status for this %COSMOS_NAME% installation 1>&2
  @echo. 1>&2
  @echo CLEANUP: 1>&2
  @echo   cleanup [OPTIONS]     Remove Docker volumes and data 1>&2
  @echo                         WARNING: This deletes all %COSMOS_NAME% data! 1>&2
  @echo                         Options: 1>&2
  @echo                           local  - Also remove local plugin files 1>&2
  @echo                           force  - Skip confirmation prompt 1>&2
  @echo. 1>&2
  @echo GETTING STARTED: 1>&2
  @echo   1. First time setup:     %0 start 1>&2
  @echo   2. Access %COSMOS_NAME%:        http://localhost:2900 1>&2
  @echo   3. Stop when done:       %0 stop 1>&2
  @echo   4. Remove everything:    %0 cleanup 1>&2
  @echo. 1>&2
  @echo MORE INFORMATION: 1>&2
  @echo   Documentation: https://docs.openc3.com 1>&2
  @echo. 1>&2
  @echo OPTIONS: 1>&2
  @echo   -h, --help            Show this help message 1>&2
  @echo. 1>&2

@echo on
