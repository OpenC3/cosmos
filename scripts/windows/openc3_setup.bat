@echo off

REM Check for help flag
if "%1" == "--help" (
  GOTO usage
)
if "%1" == "-h" (
  GOTO usage
)
GOTO main

:usage
  @echo Usage: openc3_setup.bat 1>&2
  @echo. 1>&2
  @echo Sets up OpenC3 dependencies and downloads necessary certificates. 1>&2
  @echo. 1>&2
  @echo This script: 1>&2
  @echo   - Downloads cacert.pem from curl.se if not present 1>&2
  @echo   - Copies cacert.pem ^(plus cacert.local.pem, if present^) to required service directories 1>&2
  @echo. 1>&2
  @echo Options: 1>&2
  @echo   -h, --help    Show this help message 1>&2
  exit /b 0

:main

REM If your org has its own certificate authority, put it in cacert.local.pem in this folder before running
REM This will allow docker to work through local SSL infrastructure such as decryption devices
if not exist .\cacert.pem (
  if DEFINED SSL_CERT_FILE (
    copy %SSL_CERT_FILE% .\cacert.pem
    echo Using %SSL_CERT_FILE% as cacert.pem
  ) else (
    echo "Downloading cacert.pem from curl"
    powershell -Command "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; (New-Object Net.WebClient).DownloadFile('https://curl.se/ca/cacert.pem', '.\cacert.pem')"
    if errorlevel 1 (
      echo ERROR: Problem downloading .\cacert.pem file from https://curl.se/ca/cacert.pem
      echo openc3_start FAILED
      exit /b 1
    ) else (
      echo Successfully downloaded .\cacert.pem file from: https://curl.se/ca/cacert.pem
    )
  )
) else (
  echo Using existing cacert.pem
)

set "CACERT_SOURCE=.\cacert.pem"
if exist .\cacert.local.pem (
  (type .\cacert.pem & echo. & type .\cacert.local.pem) > .\cacert.pem.bundle || exit /b 1
  set "CACERT_SOURCE=.\cacert.pem.bundle"
)
copy "%CACERT_SOURCE%" openc3-ruby\cacert.pem
copy "%CACERT_SOURCE%" openc3-redis\cacert.pem
copy "%CACERT_SOURCE%" openc3-traefik\cacert.pem
copy "%CACERT_SOURCE%" openc3-buckets\cacert.pem
copy "%CACERT_SOURCE%" openc3-tsdb\cacert.pem

@echo on
