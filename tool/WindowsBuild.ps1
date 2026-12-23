$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$pubspec = Join-Path $root 'pubspec.yaml'
$versionLine = Select-String -Path $pubspec -Pattern '^version:\s+(\d+\.\d+\.\d+)\+(\d+)\s*$' | Select-Object -First 1
if (-not $versionLine) { throw "Expected version: major.minor.patch+build in $pubspec" }
$appVersion = $versionLine.Matches[0].Groups[1].Value
$appBuild = $versionLine.Matches[0].Groups[2].Value
$setupVersion = "$appVersion.$appBuild"
$bundle = Join-Path $root "build\windows\x64\runner\Release"

foreach ($required in @('echo.exe', 'echo_core.dll', 'flutter_windows.dll', 'data\flutter_assets', 'data\icudtl.dat', 'data\app.so')) {
    if (-not (Test-Path (Join-Path $bundle $required))) { throw "Windows bundle is missing $required; run flutter build windows --release first." }
}

# Stage the x64 dynamic MSVC runtime beside Echo so an install does not depend
# on a separately installed Visual C++ redistributable.
$redistRoot = $env:VCToolsRedistDir
if (-not $redistRoot) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (Test-Path $vswhere) {
        $installPath = & $vswhere -latest -products '*' -property installationPath
        if ($installPath) { $redistRoot = Join-Path $installPath 'VC\Redist\MSVC' }
    }
}
if (-not $redistRoot -or -not (Test-Path $redistRoot)) { throw 'Cannot locate the Visual C++ x64 runtime redist directory.' }
$crtCandidates = Get-ChildItem -Path $redistRoot -Directory -Recurse -Filter 'Microsoft.VC*.CRT' |
    Where-Object { $_.FullName -match '[\\/]x64[\\/]Microsoft\.VC[^\\/]+\.CRT$' } |
    Sort-Object FullName -Descending
if (-not $crtCandidates) { throw "Cannot find x64 Microsoft.VC*.CRT under $redistRoot" }
$crtDlls = @(Get-ChildItem $crtCandidates[0].FullName -File -Filter '*.dll')
foreach ($name in @('msvcp140.dll', 'vcruntime140.dll')) {
    if (-not ($crtDlls.Name -contains $name)) { throw "MSVC runtime folder lacks ${name}: $($crtCandidates[0].FullName)" }
}
foreach ($dll in $crtDlls) { Copy-Item $dll.FullName $bundle -Force }

$dist = Join-Path $root 'build\dist'
New-Item -Path $dist -ItemType Directory -Force | Out-Null
$output = Join-Path $dist "Echo-$appVersion+$appBuild-Windows-x64-Setup.exe"
if (Test-Path -LiteralPath $output) { throw "Installer already exists: $output" }
$compiler = Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'
if (-not (Test-Path $compiler)) { throw "Inno Setup 6 compiler missing: $compiler" }
& $compiler "/DAppVersion=$appVersion" "/DAppBuild=$appBuild" "/DSetupVersion=$setupVersion" (Join-Path $PSScriptRoot 'windows.iss')
if ($LASTEXITCODE -ne 0) { throw "Inno Setup failed with exit code $LASTEXITCODE" }
if (-not (Test-Path $output)) { throw "Expected installer was not created: $output" }
Write-Host "Created $output"
