param([switch]$NoBuild,[string]$OutputDirectory)
$ErrorActionPreference = 'Stop'
$app = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if (-not $OutputDirectory) { $OutputDirectory = Join-Path $app '../output' }
$OutputDirectory = [IO.Path]::GetFullPath($OutputDirectory)
$versionLine = Get-Content -LiteralPath (Join-Path $app 'pubspec.yaml') | Where-Object { $_ -match '^version:' } | Select-Object -First 1
$version = ($versionLine -replace '^version:\s*','').Trim().Split('+')[0]
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw "Invalid package version: $version" }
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
Get-ChildItem -LiteralPath $release -Force | Where-Object { $_.Name -ne 'jiemei_windows.exe' } | Copy-Item -Destination $stage -Recurse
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
$notes = @"
洁美管家 Windows 电脑版 $version (x64)

解压整个压缩包，双击 洁美管家.exe。不要只复制 EXE；data 和全部 DLL 必须放在同一目录。
系统：Windows 10/11 x64。若提示缺少 VC++ DLL，请安装微软官方 Visual C++ 2015-2022 x64 Redistributable。
数据：系统 Documents 下 JiemeiQR 子目录，不在程序安装目录；不要覆盖或删除用户数据。
默认 C 组件模板（标签名可自定义），主题及组件设置与业务快照分开。扫码枪按键盘输入、回车确认；Windows 图片由本地文件选择。
Windows 不执行 Android APK 安装或 Android 定位/围栏/下班通知；已有备份/互传沿用原协议。
局域网互传需允许程序访问专用网络。不要自动开放公共网络。
更新时关闭程序，把新包解压到新目录，保留 Documents/JiemeiQR。
手机真机双向互传、云端账号和另一台干净电脑需现场验收，不以单元测试代替。
桌面模块：自命名工作台、拖拽吸附组件、订单/库存/出库日历/基础资料、交货计划、QR生成/范围/破损、新订单与图片复核、AI配置、备份互传。六轮内部优化及原生组件回归已完成；云端账号、实机DPI、屏幕阅读器和扫码硬件仍需现场确认。
程序未经代码签名，可能有 SmartScreen 提示；不要关闭系统安全软件。
"@
Set-Content -LiteralPath (Join-Path $stage '使用说明.txt') -Value $notes -Encoding utf8
[IO.File]::WriteAllText((Join-Path $stage '启动洁美.cmd'),([string]::Join([Environment]::NewLine,@('@echo off','start "" "%~dp0洁美管家.exe"'))),[Text.Encoding]::ASCII)
Copy-Item -LiteralPath (Join-Path $app 'tool/WINDOWS_GUIDE.md') -Destination (Join-Path $stage '电脑版使用指南.md')
$manifest = Get-ChildItem -LiteralPath $stage -File -Recurse | Sort-Object FullName | ForEach-Object {
    [PSCustomObject]@{path=[IO.Path]::GetRelativePath($stage,$_.FullName).Replace('\','/');bytes=$_.Length;sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()}
}
$manifest | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $stage 'SHA256.json') -Encoding utf8
$zip = Join-Path $OutputDirectory ($name + '.zip')
if (Test-Path -LiteralPath $zip) { $zip = Join-Path $OutputDirectory ($name + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.zip') }
Compress-Archive -LiteralPath (Get-ChildItem -LiteralPath $stage -Force).FullName -DestinationPath $zip -CompressionLevel Optimal
Write-Output ('PACKAGE=' + $zip)
Write-Output ('SHA256=' + (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash)
Write-Output ('STAGED=' + $stage)
