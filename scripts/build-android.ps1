[CmdletBinding()]
param(
    [ValidateSet('apk','appbundle')][string]$Target='appbundle',
    [switch]$LocalQaApk,
    [ValidateSet('FirstReview','Production')][string]$AdProfile='FirstReview'
)
if ($LocalQaApk -and !$PSBoundParameters.ContainsKey('Target')) { $Target='apk' }
if ($LocalQaApk -and ($Target -ne 'apk' -or $AdProfile -eq 'Production')) {
    throw 'Local QA requires an APK with test ads.'
}
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'android-optimizer.ps1')
Push-Location -LiteralPath $root
try {
    $session = Start-SunnyAndroidSession -QaApk:($LocalQaApk -and $Target -eq 'apk')
    try {
        $module = @('android/app/build.gradle','android/app/build.gradle.kts' | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
        $settings = @('android/settings.gradle','android/settings.gradle.kts' | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
        if ($module.Count -ne 1 -or $settings.Count -ne 1 -or !(Test-Path -LiteralPath 'android/gradlew.bat' -PathType Leaf)) {
            throw 'Restore the original Figure Out Android project and Gradle wrapper first.'
        }
        $source = Get-Content -LiteralPath $module[0] -Raw
        if ($source -match 'com\.example\.' -or $source -match '(?im)^\s*signingConfig\b[^\r\n]*debug') {
            throw 'Review the original application ID and release signing before building.'
        }
        & python -B scripts/release_flow.py status
        if ($LASTEXITCODE) { throw 'Cannot inspect release records.' }
        $sunnyShopFlags = @()
        if ($env:SUNNY_LOCAL_QA_APK -eq '1') { $sunnyShopFlags += '--qa-apk' }
        & node scripts/verify-shop-currency.cjs @sunnyShopFlags
        if ($LASTEXITCODE) { throw 'Shop preflight blocked preparation.' }
        & node scripts/wire-android-optimizer.cjs $root
        if ($LASTEXITCODE) { throw 'Android optimizer wiring failed.' }
        $hook = if ($module[0].EndsWith('.kts')) { 'apply(from = rootProject.file("../scripts/android-optimizer.gradle"))' } else { 'apply from: rootProject.file("../scripts/android-optimizer.gradle")' }
        $lines = @(Get-Content -LiteralPath $module[0] | Where-Object { $_.Trim() -ceq $hook })
        if ($lines.Count -ne 1) { throw 'Review missing or duplicate Android optimizer hook.' }
        $productionAds = if ($AdProfile -eq 'Production') { 'true' } else { 'false' }
        $flutterFlags = @("--dart-define=FIGUREOUT_PRODUCTION_ADS=$productionAds")
        if ($LocalQaApk -and $Target -eq 'apk') {
            $flutterFlags += '--dart-define=FIGUREOUT_QA_APK=true'
        }
        & python -B scripts/sync_sheet.py
        if ($LASTEXITCODE) { throw 'Could not embed the current Google Sheet.' }
        & flutter build $Target --release @flutterFlags
        if ($LASTEXITCODE) { throw "Flutter build failed ($LASTEXITCODE)." }
    } finally {
        Stop-SunnyAndroidSession $session
    }
} finally {
    Pop-Location
}
