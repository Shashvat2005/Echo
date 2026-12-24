$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:ECHO_RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows' -or -not $env:RUNNER_TEMP) {
    throw 'Installer smoke is restricted to an ephemeral GitHub Actions Windows runner.'
}
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$versionLine = Select-String -Path (Join-Path $root 'pubspec.yaml') -Pattern '^version:\s+(\d+\.\d+\.\d+)\+(\d+)\s*$' | Select-Object -First 1
if (-not $versionLine) { throw 'Cannot read Echo version from pubspec.yaml.' }
$appVersion = $versionLine.Matches[0].Groups[1].Value
$appBuild = $versionLine.Matches[0].Groups[2].Value
$installer = Join-Path $root "build\dist\Echo-$appVersion+$appBuild-Windows-x64-Setup.exe"
$smoke = Join-Path $root 'tool\smoke.py'
if (-not (Test-Path $installer)) { throw "Installer missing: $installer" }

$scratch = Join-Path $env:RUNNER_TEMP ("echo-installer-smoke-" + [guid]::NewGuid().ToString('N'))
$installDir = Join-Path $scratch 'install'
# path_provider uses the executable's CompanyName and ProductName.
$dataDir = Join-Path $env:APPDATA 'Echo\Echo'
if (Test-Path -LiteralPath $dataDir) { throw 'Smoke testing requires a fresh Echo profile.' }
$sentinel = Join-Path $dataDir 'preserve-me.txt'
New-Item -Path $scratch -ItemType Directory -Force | Out-Null
New-Item -Path $dataDir -ItemType Directory -Force | Out-Null
[IO.File]::WriteAllText($sentinel, 'generated installer upgrade and uninstall sentinel')

function Invoke-Installer {
    $arguments = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/DIR=`"$installDir`"")
    $process = Start-Process -FilePath $installer -ArgumentList $arguments -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw "Installer exited with code $($process.ExitCode)" }
}

function Get-BundleHashes([string]$directory) {
    $hashes = @{}
    foreach ($file in Get-ChildItem -LiteralPath $directory -File -Recurse) {
        $relative = $file.FullName.Substring($directory.Length).TrimStart('\')
        $hashes[$relative] = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
    }
    return $hashes
}

try {
    Invoke-Installer
    foreach ($required in @('echo.exe', 'echo_core.dll', 'flutter_windows.dll', 'vcruntime140.dll', 'msvcp140.dll', 'data\flutter_assets', 'data\icudtl.dat', 'data\app.so')) {
        if (-not (Test-Path (Join-Path $installDir $required))) { throw "Installed bundle is missing $required" }
    }
    $expectedHashes = Get-BundleHashes (Join-Path $root 'build\windows\x64\runner\Release')
    $installedHashes = Get-BundleHashes $installDir
    foreach ($relative in $expectedHashes.Keys) {
        if (-not $installedHashes.ContainsKey($relative) -or $installedHashes[$relative] -ne $expectedHashes[$relative]) {
            throw "Installed bundle differs from build output: $relative"
        }
    }

    # Exercise the installed DLL with generated files only.
    & python $smoke (Join-Path $installDir 'echo_core.dll')
    if ($LASTEXITCODE -ne 0) { throw "Installed engine smoke failed with exit code $LASTEXITCODE" }

    $app = Start-Process -FilePath (Join-Path $installDir 'echo.exe') -PassThru
    try {
        $deadline = (Get-Date).AddSeconds(45)
        $dbFile = Join-Path $dataDir 'Echo.sqlite'
        do {
            Start-Sleep -Milliseconds 500
            $app.Refresh()
            if ($app.HasExited) { throw "Installed Echo exited during launch (code $($app.ExitCode))." }
        } while (($app.MainWindowHandle -eq 0 -or !(Test-Path -LiteralPath $dbFile)) -and (Get-Date) -lt $deadline)
        if ($app.MainWindowHandle -eq 0) { throw 'Installed Echo did not expose a main window within 45 seconds.' }
    } finally {
        if (-not $app.HasExited) {
            [void]$app.CloseMainWindow()
            if (-not $app.WaitForExit(10000)) { Stop-Process -Id $app.Id -Force }
        }
    }

    $generator = Join-Path $scratch 'ScanFixture.exe'
    & "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /optimize+ "/out:$generator" (Join-Path $PSScriptRoot 'ScanFixture.cs')
    if ($LASTEXITCODE) { throw 'Failed to build the NTFS fixture generator' }
    $fixture = Join-Path $scratch 'data10'
    & $generator $fixture 10000
    if ($LASTEXITCODE) { throw 'Failed to generate the NTFS fixture' }
    & (Join-Path $PSScriptRoot 'WindowsScan.ps1') -Application (Join-Path $installDir 'echo.exe') -Fixture $fixture

    $index = Join-Path $dataDir 'Echo.sqlite'
    if (!(Test-Path -LiteralPath $index)) { throw 'App launch did not initialize its data store.' }
    $indexHash = (Get-FileHash -LiteralPath $index -Algorithm SHA256).Hash
    # Re-running the same-version setup exercises repair/reinstall semantics.
    Invoke-Installer
    if ((Get-Content $sentinel -Raw) -ne 'generated installer upgrade and uninstall sentinel') { throw 'Reinstall changed generated user data.' }

    $uninstaller = Join-Path $installDir 'unins000.exe'
    if (-not (Test-Path $uninstaller)) { throw 'Installed uninstaller is missing.' }
    $uninstall = Start-Process -FilePath $uninstaller -ArgumentList @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART') -Wait -PassThru
    if ($uninstall.ExitCode -ne 0) { throw "Uninstaller exited with code $($uninstall.ExitCode)" }
    if (Test-Path (Join-Path $installDir 'echo.exe')) { throw 'Uninstall left the application executable behind.' }
    if ((Get-Content $sentinel -Raw) -ne 'generated installer upgrade and uninstall sentinel') { throw 'Uninstall changed generated user data.' }
    if ((Get-FileHash -LiteralPath $index -Algorithm SHA256).Hash -ne $indexHash) {
        throw 'Setup or uninstall modified the application database.'
    }
    Write-Host 'Windows installer install, installed-DLL smoke, launch, reinstall and uninstall passed.'
} finally {
    # The hosted Actions runner is disposable; leave generated fixtures for its teardown.
}
