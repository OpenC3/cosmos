@echo off
setlocal enabledelayedexpansion

REM Check if git is available
git --version >nul 2>&1
if %errorlevel% neq 0 (
    echo git not found!!!
    exit /b 1
)

REM Determine if this is Core or Enterprise installation
for /f "delims=" %%i in ('git rev-parse --show-toplevel') do set REPO_ROOT=%%i
REM Run from the project root so the diff, pathspecs and 'git apply' all agree
REM on paths no matter which directory openc3.bat was started from.
cd /d "%REPO_ROOT%"
if exist "%REPO_ROOT%\openc3-enterprise-traefik" (
    set IS_ENTERPRISE=true
) else (
    set IS_ENTERPRISE=false
)

REM Files the user owns. COSMOS never ships these, so the upgrade must never
REM touch them. Without the exclude, a committed compose.override.yaml shows up
REM in 'git diff -R TAG' as a deletion (it doesn't exist in the tag) and would
REM be removed. plugins/ holds the user's own plugins, and custom/ the Dockerfiles
REM for images that extend COSMOS (docs/guides/container-extension.md).
set EXCLUDE_PATHSPECS=":(exclude)plugins/" ":(exclude)compose.override.yaml" ":(exclude).env.local" ":(exclude)cacert.local.pem" ":(exclude)custom/"

REM Check if arguments are provided
if "%1"=="" goto usage

REM Check for help flag
if "%1"=="--help" goto usage
if "%1"=="-h" goto usage

set TAG=%1

REM Determine whether the target is core or enterprise
echo %1 | findstr /i "enterprise" >nul 2>&1
if "%IS_ENTERPRISE%"=="true" (
    set UPGRADING_TO_ENTERPRISE=true
) else if %errorlevel% equ 0 (
    set UPGRADING_TO_ENTERPRISE=true
) else (
    set UPGRADING_TO_ENTERPRISE=false
)

REM Strip a leading "enterprise-" from the tag argument if present
echo %1 | findstr /b /i "enterprise-" >nul 2>&1
if %errorlevel% equ 0 (
    set TAG=%1
    set TAG=!TAG:enterprise-=!
)

REM Setup the 'cosmos' remote for core or enterprise. Keep a URL the user set
REM (e.g. a mirror) unless it is the official URL of the other edition. Going
REM from Core to Enterprise sets the Enterprise URL even then: the Core project's
REM remote serves Core, which has the same tag names, so keeping it would apply
REM Core files. An Enterprise mirror can take over the official URL with an
REM 'insteadOf' rule. Move projects off the private GitHub enterprise repo that
REM older versions of this script set, unless an 'insteadOf' rule sends that URL
REM somewhere else, like a mirror. That check comes first: an older script going
REM from Core to Enterprise sets that URL, fetches through the rule and then
REM hands off to this one.
set "CORE_URL=https://github.com/OpenC3/cosmos-project.git"
set "ENTERPRISE_URL=https://repos.openc3.com/OpenC3/cosmos-enterprise-project.git"
set "OLD_ENTERPRISE_URL=https://github.com/OpenC3/cosmos-enterprise-project.git"
if "%UPGRADING_TO_ENTERPRISE%"=="true" (
    set "COSMOS_URL=!ENTERPRISE_URL!"
    set REMOTE_DESC=enterprise
) else (
    set "COSMOS_URL=!CORE_URL!"
    set REMOTE_DESC=core
)
REM The configured URL, before any 'insteadOf' rewrite ('git remote get-url' applies them)
set "CURRENT_URL="
for /f "delims=" %%u in ('git config --get remote.cosmos.url 2^>nul') do set "CURRENT_URL=%%u"
set SET_REMOTE=false
if not defined CURRENT_URL goto remote_decided
if "!CURRENT_URL!"=="!COSMOS_URL!" goto remote_decided
if "!CURRENT_URL!"=="!OLD_ENTERPRISE_URL!" (
    REM The other edition when upgrading Core
    if "%UPGRADING_TO_ENTERPRISE%"=="false" set SET_REMOTE=true
    REM Otherwise move it unless it is rewritten to a mirror
    if "%UPGRADING_TO_ENTERPRISE%"=="true" (
        for /f "delims=" %%u in ('git remote get-url cosmos 2^>nul') do set "FETCH_URL=%%u"
        if "!FETCH_URL!"=="!OLD_ENTERPRISE_URL!" set SET_REMOTE=true
        if "!FETCH_URL!"=="!COSMOS_URL!" set SET_REMOTE=true
    )
    goto remote_decided
)
if "%IS_ENTERPRISE%"=="false" if "%UPGRADING_TO_ENTERPRISE%"=="true" (
    set SET_REMOTE=true
    goto remote_decided
)
REM The official URL of the other edition; any other URL is the user's, keep it
if "!CURRENT_URL!"=="!CORE_URL!" set SET_REMOTE=true
if "!CURRENT_URL!"=="!ENTERPRISE_URL!" set SET_REMOTE=true
:remote_decided
if not defined CURRENT_URL (
    echo Adding 'cosmos' remote for the !REMOTE_DESC! repository.
    git remote add cosmos "!COSMOS_URL!"
) else if "!SET_REMOTE!"=="true" (
    echo Setting 'cosmos' remote to the !REMOTE_DESC! repository.
    git remote set-url cosmos "!COSMOS_URL!"
) else (
    echo Using 'cosmos' remote: !CURRENT_URL!
)

REM OPENC3_UPGRADE_REEXEC is set when this script was started by an older
REM version of itself (see below), which already fetched.
if defined OPENC3_UPGRADE_REEXEC goto validate_tag

REM Fetch the latest changes from the 'cosmos' remote
echo Fetching latest changes from 'cosmos' remote.
git fetch cosmos --tags

:validate_tag
REM Check the tag is valid (native git lookup, tolerant of findstr/line-ending quirks)
git rev-parse --verify "refs/tags/%TAG%" >nul 2>&1
if errorlevel 1 (
    echo Error: '%TAG%' is not a valid git tag.
    echo Available tags:
    git tag | sort
    goto usage
)

REM Get the commit hash for the tag from the 'cosmos' remote. The fetch doesn't
REM replace a local tag of the same name, like a Core tag when upgrading to
REM Enterprise, so 'refs/tags/TAG' could still be the Core release.
set "HASH="
for /f "tokens=1" %%h in ('git ls-remote cosmos "refs/tags/%TAG%"') do set "HASH=%%h"
if not defined HASH (
    echo Error: '%TAG%' was not found on the 'cosmos' remote.
    exit /b 1
)

REM Run the upgrade logic from the version being installed rather than this
REM (older) copy, so fixes to the upgrade itself - like new files to exclude -
REM apply to the upgrade that delivers them. Only hand off to a script that
REM knows about cacert.local.pem; an older tag's script would delete that file
REM or hand back.
REM --filters applies .gitattributes so the copy gets the CRLF endings cmd needs.
if defined OPENC3_UPGRADE_REEXEC goto confirm
set NEW_SCRIPT=%TEMP%\openc3_upgrade_%RANDOM%%RANDOM%.bat
git cat-file --filters "%HASH%:scripts/windows/openc3_upgrade.bat" > "%NEW_SCRIPT%" 2>nul
if errorlevel 1 goto cleanup_new_script
findstr /c:"cacert.local.pem" "%NEW_SCRIPT%" >nul 2>&1
if errorlevel 1 goto cleanup_new_script
echo Running the upgrade script from '%TAG%'.
REM cmd re-reads this file from disk at a saved offset after each command, and
REM the handed-off script's 'git apply' rewrites it. Parsing the call and
REM everything after it as one block means nothing is read from the new file.
(
    set OPENC3_UPGRADE_REEXEC=1
    call "%NEW_SCRIPT%" %*
    set NEW_SCRIPT_RESULT=!errorlevel!
    del "%NEW_SCRIPT%" >nul 2>&1
    exit /b !NEW_SCRIPT_RESULT!
)

:cleanup_new_script
del "%NEW_SCRIPT%" >nul 2>&1

:confirm
REM Warn if upgrading from core to enterprise (but not if just previewing)
if "%IS_ENTERPRISE%"=="false" if "%UPGRADING_TO_ENTERPRISE%"=="true" if not "%2"=="--preview" (
    echo.
    echo WARNING: You are upgrading from OpenC3 Core to OpenC3 Enterprise.
    echo This is a ONE-WAY operation and CANNOT be undone.
    echo All your existing data will be preserved, but you will not be able
    echo to downgrade back to the Core version.
    echo.
    set /p CONFIRM="Are you sure you want to continue? (yes/no): "
    if /i not "!CONFIRM!"=="yes" (
        echo Upgrade cancelled.
        exit /b 1
    )
)

REM Run the release's project migrations, if it ships any, before its files
REM replace the user's. They carry user settings forward when a release moves
REM them (e.g. out of a file the upgrade is about to replace) and print anything
REM the user must still do. With --preview they only report. A failure stops
REM the upgrade before anything changes.
set MIGRATE_SCRIPT=%TEMP%\openc3_upgrade_migrate_%RANDOM%%RANDOM%.bat
git cat-file --filters "%HASH%:scripts/windows/openc3_upgrade_migrate.bat" > "%MIGRATE_SCRIPT%" 2>nul
if errorlevel 1 goto migrate_done
call "%MIGRATE_SCRIPT%" %HASH% %2
set MIGRATE_RESULT=!errorlevel!
del "%MIGRATE_SCRIPT%" >nul 2>&1
if not "!MIGRATE_RESULT!"=="0" (
    echo Upgrade stopped: the release's project migration failed.
    exit /b !MIGRATE_RESULT!
)
:migrate_done
del "%MIGRATE_SCRIPT%" >nul 2>&1

REM Move private CAs the user added to cacert.pem into cacert.local.pem. The
REM logic is only in openc3_upgrade.sh: a git alias starting with '!' runs it
REM with the sh that comes with Git for Windows, which isn't on the PATH. The
REM caret keeps delayed expansion from removing the '!'.
set CACERT_SCRIPT=%TEMP%\openc3_upgrade_cacert_%RANDOM%%RANDOM%.sh
REM Older releases don't have this step: git grep returns 1 for those, and more
REM if it can't read the release
git grep -q -e "--migrate-cacert" %HASH% -- scripts/linux/openc3_upgrade.sh
if errorlevel 2 goto cacert_failed
if errorlevel 1 goto cacert_done
REM cmd only reports a failed redirect to '||', not in errorlevel
git cat-file -p "%HASH%:scripts/linux/openc3_upgrade.sh" > "%CACERT_SCRIPT%" || goto cacert_failed
git -c "alias.openc3-sh=^!sh" openc3-sh "%CACERT_SCRIPT:\=/%" --migrate-cacert %HASH% %2
if not errorlevel 1 goto cacert_done
:cacert_failed
del "%CACERT_SCRIPT%" >nul 2>&1
echo Upgrade stopped: could not check cacert.pem for private CAs.
exit /b 1
:cacert_done
del "%CACERT_SCRIPT%" >nul 2>&1

REM If the --preview flag is set, show the diff without applying changes
if "%2"=="--preview" (
    git diff -R %HASH% -- . %EXCLUDE_PATHSPECS%
    exit /b 0
)

REM Apply the changes. 'git apply' can rewrite this file, so the rest is one
REM block that cmd parses before the apply runs (see the handoff above).
(
    git diff -R %HASH% --binary -- . %EXCLUDE_PATHSPECS% | git apply --whitespace=fix
    echo Applied changes from tag '%1'.
    echo We recommend committing these changes to your local repository.
    echo e.g. git commit -am "Upgrade to %1"
    echo You can now run 'openc3.bat run' to start the upgraded OpenC3 environment.
    echo.
    GOTO :EOF
)

:usage
    echo Usage: openc3.bat upgrade ^<tag^> --preview
    echo e.g. openc3.bat upgrade v6.4.1
    echo The '--preview' flag will show the diff without applying changes.
    if "%IS_ENTERPRISE%"=="false" (
        echo.
        echo You can also upgrade to Enterprise versions of OpenC3 if you have access
        echo e.g. openc3.bat upgrade enterprise-v6.4.1
        echo NOTE: Upgrading to Enterprise preserves all your existing data
        echo but is a one-way operation and cannot be undone.
    )
    exit /b 1
