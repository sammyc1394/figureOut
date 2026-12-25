# Dot-source before preparation. Do not forward user arguments or secrets.
function Start-SunnyAndroidSession {
    param([switch]$QaApk)
    $lock = [Threading.Mutex]::new($false, 'Local\SunnyAndroidPreparationV1')
    $owned = $false
    $previous = $env:CMAKE_BUILD_PARALLEL_LEVEL
    $opts = $env:GRADLE_OPTS
    $previousQa = $env:SUNNY_LOCAL_QA_APK
    try {
        try { $owned = $lock.WaitOne(0) }
        catch [Threading.AbandonedMutexException] { $owned = $true }
        if (!$owned) { throw 'Another Android wrapper is active. Wait for completion before starting this build.' }
        $workers = [Math]::Min(2, [Math]::Max(1, [Environment]::ProcessorCount - 1))
        if ($env:OS -eq 'Windows_NT') {
            try {
                $memory = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
                $free = [Math]::Min([long]$memory.FreePhysicalMemory, [long]$memory.FreeVirtualMemory) * 1KB
                if ($free -lt 6GB) { $workers = 1 }
                if ($free -lt 4GB) { Write-Warning 'Low available memory. Check Android build headroom.' }
            } catch { Write-Warning 'Memory unavailable. Limiting Android workers to one.'; $workers = 1 }
        }
        $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($PSScriptRoot))
        if ($drive.AvailableFreeSpace -lt 10GB) { Write-Warning 'Less than 10 GiB available on the Android workspace drive.' }
        $project = Split-Path -Parent $PSScriptRoot
        # Keep diagnostics out of the session object returned through the pipeline.
        & python -B (Join-Path $PSScriptRoot 'release_flow.py') android-warnings | Out-Host
        if ($LASTEXITCODE -ne 0) { throw 'Android warning inspection could not run.' }
        $homeDir = if ($env:GRADLE_USER_HOME) { $env:GRADLE_USER_HOME } else { Join-Path $HOME '.gradle' }
        foreach ($path in @((Join-Path $project 'android/gradle.properties'), (Join-Path $homeDir 'gradle.properties'))) {
            if ([IO.File]::Exists($path) -and [IO.File]::ReadAllText($path) -match '(?m)^\s*org\.gradle\.workers\.max\s*[=:]\s*1\s*$') { $workers = 1 }
        }
        if ($opts -match '-Dorg\.gradle\.workers\.max=1(\s|$)') { $workers = 1 }
        if ($opts -notmatch '-Dorg\.gradle\.workers\.max=') {
            $env:GRADLE_OPTS = "$opts -Dorg.gradle.workers.max=$workers"
        }
        if (!$previous -or ($previous -match '^\d+$' -and [int]$previous -gt $workers)) {
            $env:CMAKE_BUILD_PARALLEL_LEVEL = "$workers"
        }
        $env:SUNNY_LOCAL_QA_APK = if ($QaApk) { '1' } else { $null }
        return @{ Lock=$lock; Previous=$previous; Options=$opts; Workers=$workers; PreviousQa=$previousQa; Clock=[Diagnostics.Stopwatch]::StartNew() }
    } catch {
        $env:SUNNY_LOCAL_QA_APK = $previousQa
        $env:CMAKE_BUILD_PARALLEL_LEVEL = $previous
        $env:GRADLE_OPTS = $opts
        if ($owned) { $lock.ReleaseMutex() }
        $lock.Dispose()
        throw
    }
}

function Stop-SunnyAndroidSession($Session) {
    $env:SUNNY_LOCAL_QA_APK = $Session.PreviousQa
    try {
        $env:CMAKE_BUILD_PARALLEL_LEVEL = $Session.Previous
        $env:GRADLE_OPTS = $Session.Options
        Write-Host "[Android] wrapper elapsed $($Session.Clock.ElapsedMilliseconds) ms, worker ceiling $($Session.Workers)"
    } finally {
        $Session.Lock.ReleaseMutex()
        $Session.Lock.Dispose()
    }
}
