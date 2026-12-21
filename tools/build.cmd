@echo off
rem SonicAmi500 - build script. Builds everything from scratch with one command:
rem
rem   tools\build.cmd [release | adf | adf512 | whd | tools] [--check]        (default: release)
rem
rem   release  three files in dist\ocs\: ADF 1 MiB, ADF 512 KiB and an LHA archive for WHDLoad
rem   adf      only the 1 MiB ADF;  adf512  only the 512 KiB ADF;  whd  only the WHDLoad archive
rem   tools    only prepare the tools (no build);  --check  only report what is present and what is missing
rem
rem The script finds Python (PYTHON, py -3, python); if there is none it downloads a portable Python into
rem .toolchain\python (SHA-256 checked). tools\bootstrap.py then downloads whatever else is missing (vasm, vlink,
rem salvador, WHDLoad and NDK include files, Python packages) into .toolchain and .venv, and runs the build.
rem The only thing it never downloads is the Sega Master System ROM: put your own dump of Sonic The Hedgehog
rem (any *.sms file name) into assets\rom\sms\ (see README.md).
setlocal EnableExtensions
set "HERE=%~dp0"
for %%I in ("%HERE%..") do set "ROOT=%%~fI"
cd /d "%ROOT%"

set "PY="
if defined PYTHON call :try "%PYTHON%"
if not defined PY (py -3 -c "import sys;sys.exit(0 if sys.version_info[:2]>=(3,9) else 1)" >nul 2>nul && set "PY=py -3")
if not defined PY call :try python
if not defined PY call :try "%ROOT%\.toolchain\python\tools\python.exe"
if not defined PY call :getpython
if not defined PY (
  echo [build] ERROR: Python was not found and could not be downloaded. 1>&2
  exit /b 1
)

%PY% "%HERE%bootstrap.py" %*
exit /b %ERRORLEVEL%

:try
"%~1" -c "import sys;sys.exit(0 if sys.version_info[:2]>=(3,9) else 1)" >nul 2>nul
if not errorlevel 1 set PY="%~1"
exit /b 0

:getpython
rem Portable CPython from the NuGet package (python.org): no installer, no administrator rights.
rem The URL and SHA-256 must match PINS["python"] in tools\bootstrap.py.
echo [build] Python 3.9+ not found, downloading portable Python 3.14.3 into .toolchain\python
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference='Stop'; [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12;" ^
  "$dl=Join-Path $env:ROOT '.toolchain\dl'; New-Item -ItemType Directory -Force $dl | Out-Null;" ^
  "$f=Join-Path $dl 'python.3.14.3.nupkg';" ^
  "if(-not (Test-Path $f)){Invoke-WebRequest -UseBasicParsing 'https://api.nuget.org/v3-flatcontainer/python/3.14.3/python.3.14.3.nupkg' -OutFile $f};" ^
  "$h=(Get-FileHash -Algorithm SHA256 $f).Hash.ToLower();" ^
  "if($h -ne 'ef63a18b486268cbfd1fa59e7b6094c42521b25f0184af8b267e1718dd0cb3a5'){Remove-Item $f; throw ('wrong SHA-256 of the Python package: '+$h)};" ^
  "$d=Join-Path $env:ROOT '.toolchain\python'; if(Test-Path $d){Remove-Item -Recurse -Force $d};" ^
  "Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory($f,$d)"
if errorlevel 1 exit /b 0
call :try "%ROOT%\.toolchain\python\tools\python.exe"
exit /b 0
