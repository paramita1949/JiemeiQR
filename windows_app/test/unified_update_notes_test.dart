// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
      'execute customer notes generator with real notes and rejected engineering fixtures',
      () async {
    final root = Platform.environment['QRSCAN_WORKSPACE'] ??
        Directory.current.parent.path;
    final result = await Process.run(
        'python',
        [
          '-c',
          r'''
import importlib.util, pathlib, tempfile
root=pathlib.Path(__import__('sys').argv[1])
spec=importlib.util.spec_from_file_location('customer_notes',root/'tool/customer_release_notes.py')
module=importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
for platform,project in [('Windows','windows_app'),('Android','flutter_app')]:
    version=next(line.split(':',1)[1].strip().split('+')[0] for line in (root/project/'pubspec.yaml').read_text(encoding='utf-8').splitlines() if line.startswith('version:'))
    body=module.release_notes(platform,version,root/'RELEASE_NOTES.md')
    assert body.strip() and len(body)<=801
    print(f'CUSTOMER_NOTES {platform} {version}\n{body}',end='')
with tempfile.TemporaryDirectory() as temp:
    source=pathlib.Path(temp)/'notes.md'
    for forbidden in ['测试数量：123','SHA256: abc','stdout: details','workflow: run','工程日志：步骤','代码字段：receivedAt']:
        source.write_text('## Windows 1.2.3\n- '+forbidden+'\n',encoding='utf-8')
        try: module.release_notes('Windows','1.2.3',source)
        except ValueError: pass
        else: raise AssertionError(forbidden)
    print('CUSTOMER_GUARD rejectedEngineeringFixtures=6')
''',
          root
        ],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
        environment: {'PYTHONIOENCODING': 'utf-8'});
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    print(result.stdout);
  });
}
