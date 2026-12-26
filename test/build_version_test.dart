import 'dart:io';

import 'package:echo/scan_diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('diagnostics match the version both desktop packages use', () {
    final manifest = File('pubspec.yaml').readAsStringSync();
    final version = RegExp(
      r'^version: (\S+)',
      multiLine: true,
    ).firstMatch(manifest)![1];
    expect(echoVersion, version);
  });
}
