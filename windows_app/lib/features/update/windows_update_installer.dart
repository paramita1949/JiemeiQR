import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// An external process can replace the EXE and DLLs after Windows unlocks them.
class WindowsUpdateInstaller {
  Future<void> install(File package, String version, String digest) async {
    if (!Platform.isWindows ||
        p.basename(Platform.resolvedExecutable) != '洁美管家.exe') {
      throw const FileSystemException('请在正式版洁美管家中执行升级');
    }
    final job = await prepare(package, version, digest,
        executable: Platform.resolvedExecutable, parentPid: pid);
    await job.start();
  }

  Future<WindowsUpdateJob> prepare(File package, String version, String digest,
      {required String executable, required int parentPid}) async {
    if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version) ||
        !RegExp(r'^sha256:[a-fA-F0-9]{64}$').hasMatch(digest)) {
      throw const FormatException('自动升级需要有效版本及官方SHA256校验');
    }
    final bytes = await package.readAsBytes();
    if ('sha256:${sha256.convert(bytes)}' != digest.toLowerCase()) {
      throw const FormatException('安装前更新包校验失败');
    }
    final archive = decodeWindowsUpdateArchive(bytes);
    final target = File(p.normalize(p.absolute(executable)));
    if (p.basename(target.path) != '洁美管家.exe' || !await target.exists()) {
      throw const FileSystemException('未找到正在运行的正式版程序');
    }
    final root = await package.parent.createTemp('install-');
    try {
      final stage = Directory(p.join(root.path, 'stage'));
      final files = <Map<String, String>>[];
      for (final entry in archive.files.where((e) => e.isFile)) {
        final name = entry.name.replaceAll('\\', '/');
        final content = entry.content;
        final file = File(p.join(stage.path, name));
        await file.parent.create(recursive: true);
        await file.writeAsBytes(content, flush: true);
        files.add({'name': name, 'sha256': sha256.convert(content).toString()});
      }
      final manifest = File(p.join(root.path, 'manifest.json'));
      await manifest.writeAsString(
          jsonEncode({
            'target': target.parent.path,
            'executable': target.path,
            'parentPid': parentPid,
            'version': version,
            'files': files,
          }),
          flush: true);
      final script = File(p.join(root.path, 'install.ps1'));
      // Windows PowerShell 5.1 needs a BOM for Chinese literals.
      await script.writeAsString('\uFEFF$windowsUpdatePowerShell', flush: true);
      return WindowsUpdateJob(root, manifest, script);
    } catch (_) {
      await root.delete(recursive: true);
      rethrow;
    }
  }
}

Archive decodeWindowsUpdateArchive(List<int> bytes) {
  final archive = ZipDecoder().decodeBytes(bytes, verify: true);
  final names = <String>{};
  var total = 0;
  if (archive.files.length > 10000) {
    throw const FormatException('更新包文件过多');
  }
  for (final file in archive.files) {
    final name = file.name.replaceAll('\\', '/');
    final parts = name.split('/');
    if (name.startsWith('/') ||
        name.contains(':') ||
        parts.any((s) =>
            s == '..' ||
            s == '.' ||
            s.endsWith('.') ||
            s.endsWith(' ') ||
            RegExp(r'[<>"|?*\x00-\x1f]').hasMatch(s) ||
            RegExp(r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)',
                    caseSensitive: false)
                .hasMatch(s)) ||
        file.isSymbolicLink ||
        !names.add(name.toLowerCase())) {
      throw const FormatException('更新包路径不安全或重复');
    }
    if (!file.isFile) continue;
    final allowed = name == '洁美管家.exe' ||
        name == 'native_assets.json' ||
        (parts.length == 1 && name.toLowerCase().endsWith('.dll')) ||
        (name.startsWith('data/') && parts.length > 1 && parts.last.isNotEmpty);
    if (!allowed) throw const FormatException('更新包包含非程序文件');
    total += file.size;
    if (total > 1073741824) throw const FormatException('更新包解压后过大');
  }
  final files = archive.files
      .where((f) => f.isFile)
      .map((f) => f.name.replaceAll('\\', '/'))
      .toSet();
  if (!files.containsAll(['洁美管家.exe', 'flutter_windows.dll', 'data/app.so'])) {
    throw const FormatException('不是完整的 Windows 更新包');
  }
  return archive;
}

class WindowsUpdateJob {
  WindowsUpdateJob(this.root, this.manifest, this.script);
  final Directory root;
  final File manifest, script;

  Future<void> start({Duration timeout = const Duration(seconds: 90)}) async {
    final powershell = p.join(
        Platform.environment['SystemRoot'] ?? r'C:\Windows',
        'System32',
        'WindowsPowerShell',
        'v1.0',
        'powershell.exe');
    final args = [
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      script.path,
      '-Manifest',
      manifest.path
    ];
    final argumentList =
        args.map((s) => "'${s.replaceAll("'", "''")}'").join(',');
    final command = '\$a = @($argumentList); '
        'Start-Process -FilePath powershell.exe -WindowStyle Hidden '
        '-ArgumentList (\$a | ForEach-Object { \'"\' + \$_ + \'"\' })';
    final encoded = base64Encode(
        command.codeUnits.expand((x) => [x & 255, x >> 8]).toList());
    final launched = await Process.run(powershell,
        ['-NoProfile', '-NonInteractive', '-EncodedCommand', encoded]);
    if (launched.exitCode != 0) {
      throw FileSystemException('无法启动更新程序：${launched.stderr}');
    }
    final ready = File(p.join(root.path, 'ready'));
    final failure = File(p.join(root.path, 'failure.txt'));
    final watch = Stopwatch()..start();
    while (watch.elapsed < timeout) {
      if (await failure.exists()) {
        throw FileSystemException(await failure.readAsString());
      }
      if (await ready.exists()) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw const FileSystemException('更新程序未就绪，旧程序未退出；请重试');
  }
}

const windowsUpdatePowerShell = r'''
param([Parameter(Mandatory=$true)][string]$Manifest, [switch]$Elevated)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Utility/Microsoft.PowerShell.Utility.psd1')
Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Management/Microsoft.PowerShell.Management.psd1')
$root = [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($Manifest))
$stage = Join-Path $root 'stage'
$backup = Join-Path $root 'backup'
$changed = [Collections.Generic.List[object]]::new()
$lock = $null
$parentExited = $false
$new = $null
function Report([string]$text) {
    Add-Content -LiteralPath (Join-Path $root 'install.log') -Value $text -Encoding UTF8
}
function SafePath([string]$base, [string]$name) {
    $base = [IO.Path]::GetFullPath($base).TrimEnd('\')
    $path = [IO.Path]::GetFullPath((Join-Path $base $name))
    if (-not $path.StartsWith($base + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Unsafe target path' }
    $cursor = $path
    while ($cursor.Length -ge $base.Length) {
        if (Test-Path -LiteralPath $cursor) {
            if ((Get-Item -LiteralPath $cursor -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse point in program path' }
        }
        $cursor = [IO.Path]::GetDirectoryName($cursor)
        if (-not $cursor) { break }
    }
    return $path
}
try {
    $m = Get-Content -LiteralPath $Manifest -Raw -Encoding UTF8 | ConvertFrom-Json
    $target = [IO.Path]::GetFullPath($m.target).TrimEnd('\')
    $exe = SafePath $target '洁美管家.exe'
    $expectedExe = [IO.Path]::GetFullPath([string]$m.executable)
    if ($exe -ne $expectedExe -or -not (Test-Path -LiteralPath $exe -PathType Leaf)) {
        throw ('Invalid program target: computed=' + $exe + '; expected=' + $expectedExe + '; manifest=' + $m.executable + '; target=' + $target + '; exists=' + (Test-Path -LiteralPath $exe -PathType Leaf))
    }
    $parent = [Diagnostics.Process]::GetProcessById([int]$m.parentPid)
    if ([IO.Path]::GetFullPath($parent.MainModule.FileName) -ne $exe) { throw 'Parent process does not match target' }
    try {
        $probe = Join-Path $target ('.jiemei-write-' + [Guid]::NewGuid().ToString('N'))
        [IO.File]::WriteAllText($probe, '')
        Remove-Item -LiteralPath $probe
    } catch [UnauthorizedAccessException] {
        if ($Elevated) { throw }
        $quotedScript = $PSCommandPath.Replace("'", "''")
        $quotedManifest = $Manifest.Replace("'", "''")
        $cmd = "& '$quotedScript' -Manifest '$quotedManifest' -Elevated"
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
        Start-Process -FilePath powershell.exe -ArgumentList @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-EncodedCommand',$encoded) -Verb RunAs -WindowStyle Hidden
        exit 0
    }
    $lockPath = Join-Path $target '.jiemei-update.lock'
    $lock = [IO.File]::Open($lockPath, 'OpenOrCreate', 'ReadWrite', 'None')
    foreach ($f in $m.files) {
        $src = SafePath $stage $f.name
        $null = SafePath $target $f.name
        if ((Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash -ne $f.sha256) { throw ('Staged hash mismatch: ' + $f.name) }
    }
    [IO.File]::WriteAllText((Join-Path $root 'ready'), 'ready')
    Report 'READY: waiting for old process to exit; program unchanged'
    if (-not $parent.WaitForExit(120000)) { throw 'Old application did not exit; program unchanged' }
    $parentExited = $true
    Report 'PARENT_EXITED'
    foreach ($f in $m.files) {
        $src = SafePath $stage $f.name
        $dest = SafePath $target $f.name
        $old = SafePath $backup $f.name
        $existed = Test-Path -LiteralPath $dest -PathType Leaf
        if ($existed) {
            [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($old)) | Out-Null
            Copy-Item -LiteralPath $dest -Destination $old
        }
        $changed.Add([pscustomobject]@{dest=$dest;old=$old;existed=$existed})
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest)) | Out-Null
        Copy-Item -LiteralPath $src -Destination $dest -Force
        if ((Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash -ne $f.sha256) { throw ('Installed hash mismatch: ' + $f.name) }
        Report ('COPIED ' + $f.name)
    }
    $new = Start-Process -FilePath $exe -WorkingDirectory $target -WindowStyle Normal -PassThru
    if ($new.WaitForExit(3000)) { throw 'New application exited during startup' }
    Report ('SUCCESS version=' + $m.version + ' pid=' + $new.Id)
    [IO.File]::WriteAllText((Join-Path $root 'success'), $m.version)
} catch {
    $message = $_.Exception.Message
    Report ('FAILED ' + $message)
    if ($new -and -not $new.HasExited) { $new.Kill(); $new.WaitForExit() }
    if ($changed.Count -gt 0) {
        for ($i = $changed.Count - 1; $i -ge 0; $i--) {
            $f = $changed[$i]
            try {
                if ($f.existed) { Copy-Item -LiteralPath $f.old -Destination $f.dest -Force }
                elseif (Test-Path -LiteralPath $f.dest -PathType Leaf) { Remove-Item -LiteralPath $f.dest }
            } catch { $message += '; rollback failed: ' + $_.Exception.Message }
        }
        Report 'ROLLBACK attempted; backups retained'
    }
    [IO.File]::WriteAllText((Join-Path $root 'failure.txt'), $message, [Text.Encoding]::UTF8)
    if ($parentExited) {
        try { Start-Process -FilePath $exe -WorkingDirectory $target -WindowStyle Normal } catch { Report ('OLD_RESTART_FAILED ' + $_.Exception.Message) }
        Add-Type -AssemblyName System.Windows.Forms
        [Windows.Forms.MessageBox]::Show(('升级失败，已尝试恢复旧程序。订单和库存数据未修改。错误：' + $message + [Environment]::NewLine + '记录：' + $root), '洁美管家升级') | Out-Null
    }
    exit 1
} finally {
    if ($lock) { $lock.Dispose() }
}
''';
