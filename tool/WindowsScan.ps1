# Run against a generated fixture only. Each launch uses a fresh database.
param([Parameter(Mandatory)][string]$Application,
      [Parameter(Mandatory)][string]$Fixture,
      [int]$Count = 10000)
$ErrorActionPreference = 'Stop'
$Application = (Resolve-Path -LiteralPath $Application).Path
$env:ECHO_SCAN_FIXTURE = (Resolve-Path -LiteralPath $Fixture).Path
$parent = Split-Path $env:ECHO_SCAN_FIXTURE
foreach ($mode in @('discovery','exact','advanced')) {
    $before = @(Get-ChildItem -LiteralPath $parent -Directory -Filter "echo-test-$mode-*" | ForEach-Object { $_.Name })
    $process = Start-Process -FilePath $Application -ArgumentList @('--echo-scan-test',$mode) -PassThru
    if (!$process.WaitForExit(120000)) {
        $process.Refresh()
        Write-Host "Stalled $mode, CPU seconds $($process.CPU), peak bytes $($process.PeakWorkingSet64)"
        $process.Kill()
        throw "Timed out in $mode"
    }
    if ($process.ExitCode) { throw "Installed $mode scan failed with exit code $($process.ExitCode)" }
    $folder = @(Get-ChildItem -LiteralPath $parent -Directory -Filter "echo-test-$mode-*" | Where-Object { $before -notcontains $_.Name })
    if ($folder.Count -ne 1) { throw "Missing isolated $mode report" }
    $text = Get-Content -LiteralPath (Join-Path $folder[0].FullName 'timing.json') -Raw
    Write-Host $text
    $outcome = $text | ConvertFrom-Json
    if (!$outcome.native_library_loaded -or $outcome.report.engine -ne 'echo_core' -or
        $outcome.report.profile -ne 'release' -or $outcome.report.arch -ne 'x86_64' -or
        $outcome.report.details.accepted -ne $Count -or $outcome.report.discovery_content_bytes -ne 0) {
        throw "Unexpected backend, coverage or discovery reads in $mode"
    }
    if ($mode -ne 'discovery' -and $outcome.groups -ne 2) { throw "Incorrect duplicate groups in $mode" }
}
