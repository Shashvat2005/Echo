import 'dart:convert';
import 'package:echo/reports.dart';
import 'dart:io';
import 'package:echo/engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('native assets round trip, scan, review and export stream', () async {
    final temp = await Directory.systemTemp.createTemp('echo-bridge-');
    addTearDown(() => temp.delete(recursive: true));
    final dir = await Directory('${temp.path}/fixture').create();
    for (final name in ['α.txt', 'copy.md']) {
      await File('${dir.path}/$name').writeAsString('example');
    }
    final engine = Engine('${temp.path}/scan.db');
    final output = await engine.call({
      'cmd': 'scan',
      'options': {
        ...defaultOptions,
        'roots': [dir.path],
      },
    });
    expect(output['groups'], 1);
    expect((await engine.export(output['id']).single)['copies'], 2);
  });

  test(
    'large groups page in both directions and stream one valid JSON group',
    () async {
      final temp = await Directory.systemTemp.createTemp('echo-page-');
      addTearDown(() => temp.delete(recursive: true));
      final root = await Directory('${temp.path}/source').create();
      for (int i = 0; i < 203; i++) {
        await File('${root.path}/file-$i').writeAsString('all the same');
      }
      final engine = Engine('${temp.path}/sample.sqlite');
      final scan = await engine.call({
        'cmd': 'scan',
        'options': {
          'roots': [root.path],
        },
      });
      final chunks = await engine.export(scan['id']).toList();
      expect(chunks.map((c) => c['files'].length), [100, 100, 3]);
      final prev = await engine.call({
        'cmd': 'members',
        'id': scan['id'],
        'group': chunks.last['id'],
        'anchor': chunks.last['files'].first['id'],
        'back': true,
      });
      expect(prev['files'], chunks[1]['files']);
      final report = File('${temp.path}/review.json');
      await writeReport(report, 'json', engine.export(scan['id']));
      final groups = jsonDecode(await report.readAsString()) as List;
      final entries = groups.single['files'] as List;
      expect(entries.map((f) => f['id']).toSet(), hasLength(203));
      final plan = await engine.call({
        'cmd': 'plan',
        'id': scan['id'],
        'selected': entries.take(202).map((f) => f['id']).toList(),
      });
      expect(
        (plan['rows'] as List).every((r) => r['other'] == entries.last['path']),
        isTrue,
      );
    },
  );

  test(
    'corrupt SQLite index is preserved when a fresh index is requested',
    () async {
      final dir = await Directory.systemTemp.createTemp('echo-recover-');
      addTearDown(() => dir.delete(recursive: true));
      final engine = await Engine.inDirectory(dir);
      final file = File(engine.db);
      const invalid =
          'This is a generated invalid database fixture, not a SQLite database';
      await file.writeAsString(invalid);
      await expectLater(
        engine.call({'cmd': 'init'}),
        throwsA(isA<CorruptIndex>()),
      );
      await engine.recover();
      expect(engine.db, isNot(file.path));
      expect(await file.readAsString(), invalid);
      final reopened = await Engine.inDirectory(dir);
      expect(reopened.db, engine.db);
      expect((await reopened.call({'cmd': 'library'}))['scans'], isEmpty);
    },
  );
}
