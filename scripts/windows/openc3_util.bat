@echo off

if "%1" == "" (
  GOTO usage
)
if "%1" == "--help" (
  GOTO usage
)
if "%1" == "-h" (
  GOTO usage
)
if "%1" == "encode" (
  GOTO encode
)
if "%1" == "hash" (
  GOTO hash
)
if "%1" == "pull" (
  GOTO pull
)
if "%1" == "save" (
  GOTO save
)
if "%1" == "load" (
  GOTO load
)
if "%1" == "tag" (
  GOTO tag
)
if "%1" == "push" (
  GOTO push
)
if "%1" == "zip" (
  GOTO zip
)
if "%1" == "clean" (
  GOTO clean
)
if "%1" == "hostsetup" (
  GOTO hostsetup
)
if "%1" == "hostenter" (
  GOTO hostenter
)

GOTO usage

:encode
  powershell -c "[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("""%2"""))"
GOTO :EOF

:hash
  powershell -c "new-object System.Security.Cryptography.SHA256Managed | ForEach-Object {$_.ComputeHash([System.Text.Encoding]::UTF8.GetBytes("""%2"""))} | ForEach-Object {$_.ToString("""x2""")} | Write-Host -NoNewline"
GOTO :EOF

:pull
  if "%2" == "" (
    @echo "Usage: pull <TAG> [REPO] [NAMESPACE]" 1>&2
    @echo "e.g. pull 7.0.0" 1>&2
    @echo "e.g. pull 7.0.0 docker.io openc3inc" 1>&2
    GOTO :EOF
  )
  set tag=%~2
  if "%3" == "" (
    set repo=docker.io
  ) else (
    set repo=%~3
  )
  if "%4" == "" (
    set namespace=openc3inc
  ) else (
    set namespace=%~4
  )

  echo on
  docker pull !repo!/!namespace!/openc3-buckets:!tag! || exit /b
  docker pull !repo!/!namespace!/openc3-cosmos-cmd-tlm-api:!tag! || exit /b
  docker pull !repo!/!namespace!/openc3-cosmos-init:!tag! || exit /b
  docker pull !repo!/!namespace!/openc3-cosmos-script-runner-api:!tag! || exit /b
  docker pull !repo!/!namespace!/openc3-operator:!tag! || exit /b
  docker pull !repo!/!namespace!/openc3-redis:!tag! || exit /b
  docker pull !repo!/!namespace!/openc3-traefik:!tag! || exit /b
  docker pull !repo!/!namespace!/openc3-tsdb:!tag! || exit /b
  echo off
GOTO :EOF

:save
  if "%5" == "" (
    set repo=%~2
    set namespace=%~3
    set tag=%~4
    if not exist tmp md tmp

    echo on
    docker pull !repo!/!namespace!/openc3-buckets:!tag! || exit /b
    docker pull !repo!/!namespace!/openc3-cosmos-cmd-tlm-api:!tag! || exit /b
    docker pull !repo!/!namespace!/openc3-cosmos-init:!tag! || exit /b
    docker pull !repo!/!namespace!/openc3-cosmos-script-runner-api:!tag! || exit /b
    docker pull !repo!/!namespace!/openc3-operator:!tag! || exit /b
    docker pull !repo!/!namespace!/openc3-redis:!tag! || exit /b
    docker pull !repo!/!namespace!/openc3-traefik:!tag! || exit /b
    docker pull !repo!/!namespace!/openc3-tsdb:!tag! || exit /b

    docker save !repo!/!namespace!/openc3-buckets:!tag! -o tmp/openc3-buckets-!tag!.tar || exit /b
    docker save !repo!/!namespace!/openc3-cosmos-cmd-tlm-api:!tag! -o tmp/openc3-cosmos-cmd-tlm-api-!tag!.tar || exit /b
    docker save !repo!/!namespace!/openc3-cosmos-init:!tag! -o tmp/openc3-cosmos-init-!tag!.tar || exit /b
    docker save !repo!/!namespace!/openc3-cosmos-script-runner-api:!tag! -o tmp/openc3-cosmos-script-runner-api-!tag!.tar || exit /b
    docker save !repo!/!namespace!/openc3-operator:!tag! -o tmp/openc3-operator-!tag!.tar || exit /b
    docker save !repo!/!namespace!/openc3-redis:!tag! -o tmp/openc3-redis-!tag!.tar || exit /b
    docker save !repo!/!namespace!/openc3-traefik:!tag! -o tmp/openc3-traefik-!tag!.tar || exit /b
    docker save !repo!/!namespace!/openc3-tsdb:!tag! -o tmp/openc3-tsdb-!tag!.tar || exit /b
    echo off
  ) else (
    @echo "Usage: save <REPO> <NAMESPACE> <TAG>" 1>&2
    @echo "e.g. save docker.io openc3inc 5.1.0" 1>&2
  )
GOTO :EOF

:load
  if "%2" == "" (
    set tag=latest
  ) else (
    set tag=%~2
  )
  echo on
  docker load -i tmp/openc3-buckets-!tag!.tar || exit /b
  docker load -i tmp/openc3-cosmos-cmd-tlm-api-!tag!.tar || exit /b
  docker load -i tmp/openc3-cosmos-init-!tag!.tar || exit /b
  docker load -i tmp/openc3-cosmos-script-runner-api-!tag!.tar || exit /b
  docker load -i tmp/openc3-operator-!tag!.tar || exit /b
  docker load -i tmp/openc3-redis-!tag!.tar || exit /b
  docker load -i tmp/openc3-traefik-!tag!.tar || exit /b
  docker load -i tmp/openc3-tsdb-!tag!.tar || exit /b
  echo off
GOTO :EOF

:tag
  if "%5" == "" (
    @echo "Usage: tag <REPO1> <REPO2> <NAMESPACE1> <TAG1> <NAMESPACE2> <TAG2>" 1>&2
    @echo "e.g. tag docker.io localhost:12345 openc3 latest" 1>&2
    @echo "Note: NAMESPACE2 and TAG2 default to NAMESPACE1 and TAG1 if not given" 1>&2
    GOTO :EOF
  )

  set repo1=%~2
  set repo2=%~3
  set namespace1=%~4
  set tag1=%~5
  if "%6" == "" (
    set namespace2=!namespace1!
  ) else (
    set namespace2=%~6
  )
  if "%7" == "" (
    set tag2=!tag1!
  ) else (
    set tag2=%~7
  )

  echo on
  docker tag !repo1!/!namespace1!/openc3-buckets:!tag1! !repo2!/!namespace2!/openc3-buckets:!tag2!
  docker tag !repo1!/!namespace1!/openc3-cosmos-cmd-tlm-api:!tag1! !repo2!/!namespace2!/openc3-cosmos-cmd-tlm-api:!tag2!
  docker tag !repo1!/!namespace1!/openc3-cosmos-init:!tag1! !repo2!/!namespace2!/openc3-cosmos-init:!tag2!
  docker tag !repo1!/!namespace1!/openc3-cosmos-script-runner-api:!tag1! !repo2!/!namespace2!/openc3-cosmos-script-runner-api:!tag2!
  docker tag !repo1!/!namespace1!/openc3-operator:!tag1! !repo2!/!namespace2!/openc3-operator:!tag2!
  docker tag !repo1!/!namespace1!/openc3-redis:!tag1! !repo2!/!namespace2!/openc3-redis:!tag2!
  docker tag !repo1!/!namespace1!/openc3-traefik:!tag1! !repo2!/!namespace2!/openc3-traefik:!tag2!
  docker tag !repo1!/!namespace1!/openc3-tsdb:!tag1! !repo2!/!namespace2!/openc3-tsdb:!tag2!
  echo off
GOTO :EOF

:push
  if "%5" == "" (
    set repo=%~2
    set namespace=%~3
    set tag=%~4
    if not exist tmp md tmp

    echo on
    docker push !repo!/!namespace!/openc3-buckets:!tag!
    docker push !repo!/!namespace!/openc3-cosmos-cmd-tlm-api:!tag!
    docker push !repo!/!namespace!/openc3-cosmos-init:!tag!
    docker push !repo!/!namespace!/openc3-cosmos-script-runner-api:!tag!
    docker push !repo!/!namespace!/openc3-operator:!tag!
    docker push !repo!/!namespace!/openc3-redis:!tag!
    docker push !repo!/!namespace!/openc3-traefik:!tag!
    docker push !repo!/!namespace!/openc3-tsdb:!tag!
    echo off
  ) else (
    @echo "Usage: push <REPO> <NAMESPACE> <TAG>" 1>&2
    @echo "e.g. push localhost:12345 openc3 latest" 1>&2
  )
GOTO :EOF

:zip
  zip -r openc3.zip *.* -x "*.git*" -x "*coverage*" -x "*tmp/cache*" -x "*node_modules*"
GOTO :EOF

:clean
  for /d /r %%i in (*node_modules*) do (
    echo Removing "%%i"
    @rmdir /s /q "%%i"
  )
  for /d /r %%i in (*coverage*) do (
    echo Removing "%%i"
    @rmdir /s /q "%%i"
  )
  REM Prompt for removing pnpm-lock.yaml files
  forfiles /S /M pnpm-lock.yaml /C "cmd /c del /P @path"
  REM Prompt for removing Gemfile.lock files
  forfiles /S /M Gemfile.lock /C "cmd /c del /P @path"
GOTO :EOF

:hostsetup
  if "%5" == "" (
    set repo=%~2
    set namespace=%~3
    set tag=%~4

    echo on
    docker run --rm --privileged --pid=host --entrypoint="" --user root !repo!/!namespace!/openc3-operator:!tag! nsenter -t 1 -m -u -n -i -- sh -c "echo never > /sys/kernel/mm/transparent_hugepage/enabled" || exit /b
    docker run --rm --privileged --pid=host --entrypoint="" --user root !repo!/!namespace!/openc3-operator:!tag! nsenter -t 1 -m -u -n -i -- sh -c "echo never > /sys/kernel/mm/transparent_hugepage/defrag" || exit /b
    REM OPENC3_MAX_MAP_COUNT is defined once in .env and resolved by openc3.bat
    REM before this script is called. No default is repeated here so the two can
    REM never disagree.
    if not defined OPENC3_MAX_MAP_COUNT (
      @echo "OPENC3_MAX_MAP_COUNT is not set. Define it in .env and retry." 1>&2
      exit /b 1
    )
    docker run --rm --privileged --pid=host --entrypoint="" --user root !repo!/!namespace!/openc3-operator:!tag! nsenter -t 1 -m -u -n -i -- sh -c "sysctl -w vm.max_map_count=!OPENC3_MAX_MAP_COUNT!" || exit /b
    echo off
  ) else (
    @echo "Usage: hostsetup <REPO> <NAMESPACE> <TAG>" 1>&2
    @echo "e.g. hostsetup docker.io openc3inc latest" 1>&2
  )
GOTO :EOF

:hostenter
  REM Same image as hostenter in scripts/linux/openc3_util.sh. DEBIAN_RELEASE
  REM comes from .env; default to trixie like the Linux script when unset.
  if not defined DEBIAN_RELEASE set "DEBIAN_RELEASE=trixie"
  docker run -it --rm --privileged --pid=host !OPENC3_DEPENDENCY_REGISTRY!/debian:!DEBIAN_RELEASE!-slim nsenter -t 1 -m -u -n -i sh
GOTO :EOF

:usage
  @echo Usage: %1 [encode, hash, save, load, tag, push, pull, zip, clean, hostsetup] 1>&2
  @echo *  encode: encode a string to base64 1>&2
  @echo *  hash: hash a string using SHA-256 1>&2
  @echo *  save: save openc3 to tar files 1>&2
  @echo *  load: load openc3 tar files 1>&2
  @echo *  tag: tag images 1>&2
  @echo *  push: push images 1>&2
  @echo *  pull: pull images from a registry 1>&2
  @echo *  zip: create openc3 zipfile 1>&2
  @echo *  clean: remove node_modules, coverage, etc 1>&2
  @echo *  hostsetup: configure host for redis 1>&2
  @echo *  hostenter: sh into vm host 1>&2

@echo on
