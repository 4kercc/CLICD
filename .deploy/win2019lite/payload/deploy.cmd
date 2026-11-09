@echo off
setlocal enableextensions
echo ==========================================================
echo   Windows Server 2019 Lite - unattended install
echo ==========================================================

echo [0/6] Locating the source media (2019.wim) ...
set "SRC="
for /l %%i in (1,1,12) do (
  if not defined SRC (
    for %%d in (D E F G H I J K L M N O P Q R S T U V W Y Z) do if exist %%d:\2019.wim set "SRC=%%d:"
    if not defined SRC ping -n 3 127.0.0.1 >nul
  )
)
if not defined SRC (
  echo *** 2019.wim not found on any drive - dropping to shell
  cmd /k
  exit /b 1
)
echo     source media = %SRC%

echo [1/3] Partitioning disk 0 ...
diskpart /s X:\part.txt
if errorlevel 1 goto fail

echo [2/3] Applying %SRC%\2019.wim (index 1) to C: ...
dism /Apply-Image /ImageFile:%SRC%\2019.wim /Index:1 /ApplyDir:C:\ /CheckIntegrity
if errorlevel 1 goto fail

echo [3/4] Creating boot files ...
bcdboot C:\Windows /s C: /f BIOS
if errorlevel 1 goto fail

echo [4/4] Fixing netprofm and enabling RDP ...
REM Root cause of the OOBE boot loop: this slimmed build ships netprofm
REM (Network List Service) as Start=3 (manual). OOBE's msoobe.exe waits for it to
REM reach SERVICE_RUNNING, nothing ever starts it, the wait times out
REM (0x8007041D) and msoobe then dies with a PANTHR exception. Making it start
REM automatically lets the stock OOBE finish, which is exactly the path a CGI /
REM ImageX restore takes (CGI does not touch the Setup flags either).
reg load HKLM\CLICDSYS C:\Windows\System32\config\SYSTEM
reg add "HKLM\CLICDSYS\ControlSet001\Services\netprofm" /v Start /t REG_DWORD /d 2 /f
reg add "HKLM\CLICDSYS\ControlSet001\Control\Terminal Server" /v fDenyTSConnections /t REG_DWORD /d 0 /f
reg add "HKLM\CLICDSYS\ControlSet001\Services\TermService" /v Start /t REG_DWORD /d 2 /f
reg unload HKLM\CLICDSYS
wpeutil reboot

:fail
echo.
echo *** DEPLOY FAILED (errorlevel=%errorlevel%) - dropping to WinPE shell
cmd /k
