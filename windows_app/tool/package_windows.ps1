param([switch]$NoBuild,[string]$OutputDirectory)
$ErrorActionPreference = 'Stop'
$app = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if (-not $OutputDirectory) { $OutputDirectory = Join-Path $app '../output' }
$OutputDirectory = [IO.Path]::GetFullPath($OutputDirectory)
$versionLine = Get-Content -LiteralPath (Join-Path $app 'pubspec.yaml') | Where-Object { $_ -match '^version:' } | Select-Object -First 1
$version = ($versionLine -replace '^version:\s*','').Trim().Split('+')[0]
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw "Invalid package version: $version" }
$runtimeSource = Get-Content -Raw -LiteralPath (Join-Path $app 'lib/features/update/windows_version.dart')
$runtimeVersion = [regex]::Match($runtimeSource, "windowsVersion\s*=\s*'([^']+)'").Groups[1].Value
if ($runtimeVersion -ne $version) { throw "Runtime updater version $runtimeVersion differs from package $version" }
if (-not $NoBuild) {
    $flutter = if (Test-Path 'C:/tools/flutter/bin/flutter.bat') { 'C:/tools/flutter/bin/flutter.bat' } else { 'flutter' }
    Push-Location $app
    try { & $flutter build windows --release; if ($LASTEXITCODE -ne 0) { throw 'Windows release build failed' } } finally { Pop-Location }
}
$release = Join-Path $app 'build/windows/x64/runner/Release'
if (-not (Test-Path -LiteralPath (Join-Path $release '洁美管家.exe'))) { throw 'Missing release EXE' }
if (-not (Test-Path -LiteralPath (Join-Path $release 'data/app.so'))) { throw 'Missing AOT data/app.so' }
if (-not (Test-Path -LiteralPath (Join-Path $release 'flutter_windows.dll'))) { throw 'Missing Flutter runtime' }
New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$name = "洁美管家-Windows-v$version-x64"
$stage = Join-Path $OutputDirectory ($name + '-' + [Guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $stage | Out-Null
# Deliver only the application, native runtimes and Flutter resources.
Get-ChildItem -LiteralPath $release -File | Where-Object { $_.Name -in @('洁美管家.exe','native_assets.json') -or $_.Extension -eq '.dll' } | Copy-Item -Destination $stage
Copy-Item -LiteralPath (Join-Path $release 'data') -Destination $stage -Recurse
# Use Microsoft's redistributable CRT, never developer debug DLLs.
$vswhere = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio/Installer/vswhere.exe'
$crt = $null
if (Test-Path -LiteralPath $vswhere) {
    $install = & $vswhere -latest -products '*' -property installationPath
    if ($install) {
        $redist = Join-Path $install 'VC/Redist/MSVC'
        if (Test-Path -LiteralPath $redist) {
            $crt = Get-ChildItem -LiteralPath $redist -Filter 'Microsoft.VC*.CRT' -Directory -Recurse |
                Where-Object { $_.Parent.Name -eq 'x64' } | Sort-Object FullName -Descending | Select-Object -First 1
        }
    }
}
if ($crt) {
    foreach ($dll in @('msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll')) {
        $file = Join-Path $crt.FullName $dll
        if (Test-Path -LiteralPath $file) { Copy-Item -LiteralPath $file -Destination $stage }
    }
}
$zip = Join-Path $OutputDirectory ($name + '.zip')
if (Test-Path -LiteralPath $zip) { $zip = Join-Path $OutputDirectory ($name + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.zip') }
Compress-Archive -LiteralPath (Get-ChildItem -LiteralPath $stage -Force).FullName -DestinationPath $zip -CompressionLevel Optimal
Write-Output ('PACKAGE=' + $zip)
Write-Output ('SHA256=' + (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash)
Write-Output ('STAGED=' + $stage)
