import 'package:echo/home.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('scan starts only when a folder is selected', (tester) async {
    var started = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScanHome(
            options: const {'roots': <String>[]},
            onChanged: (_) {},
            onScan: () => started = true,
            onSave: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('Start scan'));
    expect(started, isFalse);
  });
  testWidgets('progress shows pause and stop controls', (tester) async {
    var paused = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScanProgress(
            status: const {'phase': 'Reading', 'done': 2, 'total': 4},
            onPause: () => paused = true,
            onCancel: () {},
          ),
        ),
      ),
    );
    expect(find.text('2 of 4'), findsOneWidget);
    await tester.tap(find.text('Pause'));
    expect(paused, isTrue);
  });
}
