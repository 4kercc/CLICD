// Generates the unattended-install payload for the win2019-lite ISO.
// Run: node gen-payload.mjs <outDir> <adminPassword> <computerName>
//
// deploy.cmd/part.txt/unattend.xml are injected INTO boot.wim (so they land on the
// PE ramdisk X:), while 2019.wim stays on the optical media — the script locates
// the CD by scanning drive letters for it.
//
// The answer file is taken from the CLICD unattend CD when one is attached (that
// file is generated per-instance and carries the real password plus a
// FirstLogon.ps1 that configures the static NAT address). The built-in
// unattend.xml is only a fallback and mirrors CLICD's proven structure.
import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const [outDir, password, computerName] = process.argv.slice(2);
if (!outDir || !password || !computerName) {
  console.error("usage: node gen-payload.mjs <outDir> <adminPassword> <computerName>");
  process.exit(1);
}
mkdirSync(outDir, { recursive: true });

const crlf = (s) => s.replace(/\r?\n/g, "\r\n");
const xmlEsc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

// --- diskpart script -------------------------------------------------------
const partTxt = `select disk 0
clean
create partition primary
format fs=ntfs quick label="System"
active
assign letter=C
exit
`;

// --- deploy.cmd (runs inside WinPE, started by winpeshl.ini) ----------------
const deployCmd = `@echo off
setlocal enableextensions
echo ==========================================================
echo   Windows Server 2019 Lite - unattended install
echo ==========================================================

echo [0/6] Locating the source media (2019.wim) ...
set "SRC="
for /l %%i in (1,1,12) do (
  if not defined SRC (
    for %%d in (D E F G H I J K L M N O P Q R S T U V W Y Z) do if exist %%d:\\2019.wim set "SRC=%%d:"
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
diskpart /s X:\\part.txt
if errorlevel 1 goto fail

echo [2/3] Applying %SRC%\\2019.wim (index 1) to C: ...
dism /Apply-Image /ImageFile:%SRC%\\2019.wim /Index:1 /ApplyDir:C:\\ /CheckIntegrity
if errorlevel 1 goto fail

echo [3/4] Creating boot files ...
bcdboot C:\\Windows /s C: /f BIOS
if errorlevel 1 goto fail

echo [4/4] Fixing netprofm and enabling RDP ...
REM Root cause of the OOBE boot loop: this slimmed build ships netprofm
REM (Network List Service) as Start=3 (manual). OOBE's msoobe.exe waits for it to
REM reach SERVICE_RUNNING, nothing ever starts it, the wait times out
REM (0x8007041D) and msoobe then dies with a PANTHR exception. Making it start
REM automatically lets the stock OOBE finish, which is exactly the path a CGI /
REM ImageX restore takes (CGI does not touch the Setup flags either).
reg load HKLM\\CLICDSYS C:\\Windows\\System32\\config\\SYSTEM
reg add "HKLM\\CLICDSYS\\ControlSet001\\Services\\netprofm" /v Start /t REG_DWORD /d 2 /f
reg add "HKLM\\CLICDSYS\\ControlSet001\\Control\\Terminal Server" /v fDenyTSConnections /t REG_DWORD /d 0 /f
reg add "HKLM\\CLICDSYS\\ControlSet001\\Services\\TermService" /v Start /t REG_DWORD /d 2 /f
reg unload HKLM\\CLICDSYS
wpeutil reboot

:fail
echo.
echo *** DEPLOY FAILED (errorlevel=%errorlevel%) - dropping to WinPE shell
cmd /k
`;

// --- winpeshl.ini (injected at Windows\System32 inside boot.wim index 2) ----
const winpeshlIni = `[LaunchApps]
X:\\Windows\\System32\\cmd.exe, /c X:\\deploy.cmd
`;

// --- fallback unattend.xml (mirrors CLICD's proven generator) ---------------
const ns = `xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"`;
const pw = xmlEsc(password);

const unattendXml = `<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend">
  <settings pass="specialize">
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" ${ns}>
      <ComputerName>${xmlEsc(computerName)}</ComputerName>
      <TimeZone>UTC</TimeZone>
    </component>
  </settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-International-Core" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" ${ns}>
      <InputLocale>zh-CN</InputLocale><SystemLocale>zh-CN</SystemLocale><UILanguage>zh-CN</UILanguage><UserLocale>zh-CN</UserLocale>
    </component>
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" ${ns}>
      <AutoLogon><Password><Value>${pw}</Value><PlainText>true</PlainText></Password><Enabled>true</Enabled><Username>Administrator</Username><LogonCount>1</LogonCount></AutoLogon>
      <UserAccounts><AdministratorPassword><Value>${pw}</Value><PlainText>true</PlainText></AdministratorPassword></UserAccounts>
      <OOBE><HideEULAPage>true</HideEULAPage><HideLocalAccountScreen>true</HideLocalAccountScreen><HideOEMRegistrationScreen>true</HideOEMRegistrationScreen><HideOnlineAccountScreens>true</HideOnlineAccountScreens><HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE><ProtectYourPC>3</ProtectYourPC></OOBE>
      <FirstLogonCommands><SynchronousCommand wcm:action="add"><Order>1</Order><Description>CLICD Windows initialization</Description><CommandLine>cmd.exe /c if exist C:\\CLICD\\FirstLogon.ps1 (powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\\CLICD\\FirstLogon.ps1) else (for %d in (D E F G H I J K L M N O P Q R S T U V W X Y Z) do @if exist %d:\\FirstLogon.ps1 powershell.exe -NoProfile -ExecutionPolicy Bypass -File %d:\\FirstLogon.ps1)</CommandLine></SynchronousCommand></FirstLogonCommands>
    </component>
  </settings>
</unattend>
`;

writeFileSync(join(outDir, "part.txt"), crlf(partTxt), "latin1");
writeFileSync(join(outDir, "deploy.cmd"), crlf(deployCmd), "latin1");
writeFileSync(join(outDir, "winpeshl.ini"), crlf(winpeshlIni), "latin1");
writeFileSync(join(outDir, "unattend.xml"), unattendXml, "utf8");
console.log("written to", outDir);
console.log("fallback password:", password, "computerName:", computerName);
