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
}
