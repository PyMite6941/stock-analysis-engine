# Build the Android APK.
#
# Gradle cannot run from this repo's own path: it lives under
# a path with non-ASCII characters, and the JVM fails to load GradleWrapperMain before
# compiling anything. So this copies the project to an ASCII-only directory,
# builds there, and brings the APK back.
#
#   powershell -ExecutionPolicy Bypass -File build-apk.ps1
#   powershell -ExecutionPolicy Bypass -File build-apk.ps1 -Release

param([switch]$Release)

$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$work = Join-Path $env:TEMP "sae-android-build"
$task = if ($Release) { "assembleRelease" } else { "assembleDebug" }
$kind = if ($Release) { "release" } else { "debug" }

Write-Host "1/4  Building the web app (app mode: relative asset paths)..."
Push-Location (Join-Path $here "..\..\frontend")
npm install --silent
npm run build -- --mode app
Pop-Location

Write-Host "2/4  Syncing it into the native project..."
# cap sync COPIES into the assets folder; it never removes what is already
# there. Vite emits a content-hashed filename per build, so without this the
# folder keeps every bundle ever produced and ships them all. That was 14.4 MB
# of a 15 MB payload -- a month of build history, inside the APK.
$webAssets = Join-Path $here "android\app\src\main\assets\public"
if (Test-Path $webAssets) { Remove-Item -Recurse -Force $webAssets }
Push-Location $here
npx cap sync android
Pop-Location

Write-Host "3/4  Copying to an ASCII path ($work)..."
if (Test-Path $work) { Remove-Item -Recurse -Force $work }
New-Item -ItemType Directory -Force -Path $work | Out-Null
robocopy $here $work /E /NFL /NDL /NJH /NJS /NP /XD node_modules\.cache | Out-Null

Write-Host "4/4  Gradle $task ..."
if (-not $env:ANDROID_HOME) { $env:ANDROID_HOME = "$env:LOCALAPPDATA\Android\Sdk" }

# Prefer Android Studio's bundled JDK over whatever JAVA_HOME points at.
# Deferring to an existing JAVA_HOME looks polite and is wrong here: a machine
# with a current system JDK (25 at time of writing) hands Gradle a Java it is
# too old to run on, and the failure -- "Unsupported class file major version"
# -- says nothing about JDKs. The bundled runtime is the one Android Studio
# itself builds with, so it is the known-good choice.
$jbr = "C:\Program Files\Android\Android Studio\jbr"
if (Test-Path $jbr) {
  $env:JAVA_HOME = $jbr
} elseif (-not $env:JAVA_HOME) {
  Write-Host "No JDK found. Install Android Studio, or set JAVA_HOME to a JDK 17-21." -ForegroundColor Red
  exit 1
}
Write-Host "     JDK:  $env:JAVA_HOME"
Write-Host "     SDK:  $env:ANDROID_HOME"
Push-Location (Join-Path $work "android")
& .\gradlew.bat $task --no-daemon
$code = $LASTEXITCODE
Pop-Location

if ($code -ne 0) {
  Write-Host "`nGradle failed (exit $code)." -ForegroundColor Red
  Write-Host "Common causes:"
  Write-Host "  'Could not resolve com.android.tools.build:gradle' -- something is"
  Write-Host "  blocking dl.google.com, the only source for the Android Gradle Plugin."
  Write-Host "  'Unsupported class file major version' -- Gradle is running on too new"
  Write-Host "  a JDK. This script points at Android Studio's bundled one."
  Write-Host "  'Failed to install the following SDK components' -- accept the licences"
  Write-Host "  once with: \$env:ANDROID_HOME\cmdline-tools\latestin\sdkmanager --licenses"
  exit $code
}

$apk = Get-ChildItem "$work\android\app\build\outputs\apk\$kind" -Filter *.apk |
       Select-Object -First 1
$out = Join-Path $here "dist"
New-Item -ItemType Directory -Force -Path $out | Out-Null
Copy-Item $apk.FullName (Join-Path $out $apk.Name) -Force
Write-Host ""
$final = Join-Path $out $apk.Name
Write-Host "APK -> $final" -ForegroundColor Green
Write-Host "Install on a connected phone with:"
Write-Host "  adb install -r '$final'"
