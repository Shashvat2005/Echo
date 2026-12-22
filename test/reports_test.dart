import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:echo/reports.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('echo-reports-');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  final groups = Stream<Map<String, dynamic>>.fromIterable([
    {
      'hash': 'abc123',
      'size': 42,
      'category': 'photos',
      'files': [
        {'path': 'safe, "quoted".jpg', 'modified': 1234},
        {'path': '  =1+1.txt', 'modified': 5678},
      ],
    },
  ]);

  test('writes streamed groups as valid JSON', () async {
    final output = File('${temp.path}/report.json');
    await writeReport(output, 'json', groups);
    final decoded = jsonDecode(await output.readAsString()) as List;
    expect(decoded, hasLength(1));
    expect(decoded.single['files'][0]['path'], 'safe, "quoted".jpg');
  });

  test(
    'quotes CSV cells and neutralizes formulas after leading whitespace',
    () async {
      final output = File('${temp.path}/report.csv');
      await writeReport(output, 'csv', groups);
      final csv = await output.readAsString();
      expect(csv, contains('"safe, ""quoted"".jpg"'));
      expect(csv, contains("'  =1+1.txt"));
    },
  );

  test('escapes HTML data and includes a self-contained document', () async {
    final output = File('${temp.path}/report.html');
    final malicious = Stream<Map<String, dynamic>>.value({
      'hash': '<script>&"\'',
      'size': 1,
      'category': 'x',
      'files': [
        {'path': '<img src=x onerror=alert(1)>', 'modified': 0},
      ],
    });
    await writeReport(output, 'html', malicious);
    final html = await output.readAsString();
    expect(html, contains('<!doctype html>'));
    expect(html, contains('<style>'));
    expect(html, contains('&lt;script&gt;&amp;&quot;&#39;'));
    expect(html, contains('&lt;img src=x onerror=alert(1)&gt;'));
    expect(html, isNot(contains('<script>')));
  });

  test('does not overwrite an existing file', () async {
    final output = File('${temp.path}/report.json');
    await output.writeAsString('keep me');
    await expectLater(
      writeReport(output, 'json', groups),
      throwsA(isA<FileSystemException>()),
    );
    expect(await output.readAsString(), 'keep me');
  });

  test('rejects unsupported format before creating output', () async {
    final output = File('${temp.path}/report.txt');
    await expectLater(writeReport(output, 'TXT', groups), throwsArgumentError);
    expect(await output.exists(), isFalse);
  });
}
