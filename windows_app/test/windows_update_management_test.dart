// ignore_for_file: avoid_print
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'windows_update_test.dart' show release;

void main() {
  test('built-ins edit/delete/reorder persist with no resurrection', () async {
    final store = MemoryDesktopStore();
    final s = WindowsUpdateService(lineStore: store);
    await s.loadLines();
    final before = s.lines.toList();
    final edited = WindowsUpdateLine(
        id: before[0].id, name: '自有镜像', prefix: 'https://mirror.example/');
    final ordered = [before[3], edited, ...before.skip(4)];
    await s.setLines(ordered);
    final reopened = WindowsUpdateService(lineStore: store);
    await reopened.loadLines();
    expect(reopened.lines.map((x) => x.id), ordered.map((x) => x.id));
    expect(reopened.lines[1].name, '自有镜像');
    final uris = reopened.routes(Uri.parse('https://github.com/a.zip'));
    expect(uris[0].host, 'v4.gh-proxy.org');
    expect(uris[1].host, 'mirror.example');
    expect(uris.any((x) => x.host == 'githubcdn.com'), false);
    expect(uris.any((x) => x.host == 'cdn.akaere.online'), false);
    print(
        'MANAGED_LINES edit=true delete=true orderPersisted=true deletedNotResurrected=true');
  });
  test('only saved order drives checks, including direct when explicitly first',
      () async {
    final calls = <Uri>[];
    final s = WindowsUpdateService(
        lineStore: MemoryDesktopStore(),
        jsonLoader: (uri) async {
          calls.add(uri);
          if (uri.host != 'download.githubcdn.com') {
            throw const SocketException('failed');
          }
          return [release('4.7.42')];
        });
    await s.setLines(const [
      WindowsUpdateLine(id: 'direct', name: '官方', prefix: ''),
      WindowsUpdateLine(id: 'cdn', name: '第二', prefix: 'https://githubcdn.com/')
    ]);
    await expectLater(s.check(), throwsA(isA<Exception>()));
    await s.setLine('https://githubcdn.com/');
    expect((await s.check())!.version, '4.7.42');
    expect(
        calls.map((x) => x.host), ['api.github.com', 'download.githubcdn.com']);
    await s.setLines(const [
      WindowsUpdateLine(
          id: 'only', name: '唯一', prefix: 'https://githubcdn.com/')
    ]);
    expect(s.routes(Uri.parse('https://github.com/a.zip')).map((x) => x.host),
        ['download.githubcdn.com']);
  });
  testWidgets('manager edits deletes and drag sorts builtin rows', (t) async {
    final store = MemoryDesktopStore();
    final s = WindowsUpdateService(lineStore: store);
    await s.loadLines();
    final original = s.lines.toList();
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: WindowsUpdateLinesDialog(service: s))));
    await t.pumpAndSettle();
    final list =
        t.widget<ReorderableListView>(find.byType(ReorderableListView));
    list.onReorder(0, 3);
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('line-edit-${original[1].id}')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('line-name')), '可编辑内置');
    await t.enterText(
        find.byKey(const ValueKey('line-prefix')), 'https://edited.example/');
    await t.tap(find.byKey(const ValueKey('line-editor-save')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('line-delete-${original[0].id}')));
    await t.pumpAndSettle();
    await t.tap(find.text('删除'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('line-manager-save')));
    await t.pumpAndSettle();
    final next = WindowsUpdateService(lineStore: store);
    await next.loadLines();
    expect(next.lines.first.name, '可编辑内置');
    expect(next.lines.first.prefix, 'https://edited.example/');
    expect(next.lines.any((x) => x.id == original[0].id), false);
    print(
        'MANAGER_UI dragReorder=true builtinEdit=true builtinDelete=true saved=true');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
  testWidgets(
      'actual drag handle changes saved priority and cancel keeps settings',
      (t) async {
    final store = MemoryDesktopStore(),
        service = WindowsUpdateService(lineStore: MemoryDesktopStore());
    await service.setLines(const [
      WindowsUpdateLine(id: 'a', name: '甲', prefix: 'https://a.example/'),
      WindowsUpdateLine(id: 'b', name: '乙', prefix: 'https://b.example/'),
      WindowsUpdateLine(id: 'c', name: '丙', prefix: 'https://c.example/'),
    ]);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: WindowsUpdateLinesDialog(service: service))));
    await t.pumpAndSettle();
    await t.drag(
        find.byKey(const ValueKey('line-drag-a')), const Offset(0, 150));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('line-manager-save')));
    await t.pumpAndSettle();
    expect(service.lines.first.id, isNot('a'));
    expect(service.routes(Uri.parse('https://github.com/a.zip')).first.host,
        '${service.lines.first.id}.example');
    print('ACTUAL_DRAG priorityChanged=true orderDrivesRoutes=true');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    final persisted = WindowsUpdateService(lineStore: store);
    await persisted.loadLines();
    final before = persisted.lines.map((x) => x.prefix).toList();
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () => showDialog<bool>(
                    context: c,
                    builder: (_) =>
                        WindowsUpdateLinesDialog(service: persisted)),
                child: const Text('打开')))));
    await t.tap(find.text('打开'));
    await t.pumpAndSettle();
    t
        .widget<ReorderableListView>(find.byType(ReorderableListView))
        .onReorder(0, 2);
    await t.pumpAndSettle();
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(persisted.lines.map((x) => x.prefix).toList(), before);
    expect(store.documents['update-lines'], isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
  test(
      'save failure leaves original settings intact and empty list is rejected',
      () async {
    final store = MemoryDesktopStore();
    final service = WindowsUpdateService(lineStore: store);
    await service.loadLines();
    final old = service.lines.toList();
    store.failWrite = true;
    await expectLater(service.setLines(old.reversed.toList()),
        throwsA(isA<FileSystemException>()));
    expect(service.lines.map((x) => x.id), old.map((x) => x.id));
    expect(store.documents['update-lines'], isNull);
    await expectLater(service.setLines([]), throwsFormatException);
    store.failWrite = false;
    await service.setLines([old[1]]);
    final next = WindowsUpdateService(lineStore: store);
    await next.loadLines();
    expect(next.lines.length, 1);
    expect(next.routes(Uri.parse('https://github.com/a.zip')).length, 1);
    print(
        'MANAGED_SETTINGS atomicSave=true minimumOne=true noImplicitDefaults=true');
  });
}
