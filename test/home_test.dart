import 'package:echo/home.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('folder labels respect native and mixed Windows separators', () {
    expect(folderLabel('/fixture/photos', paths: p.windows), 'photos');
    expect(folderLabel(r'D:\fixture/photos\', paths: p.windows), 'photos');
    expect(folderLabel(r'\\server\share\photos', paths: p.windows), 'photos');
    expect(folderLabel(r'/fixture/slash\name', paths: p.posix), r'slash\name');
    expect(folderLabel('/', paths: p.posix), '/');
  });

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
  testWidgets('recent scan can restore options', (tester) async {
    Map<String, dynamic>? restored;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScanHome(
            options: const {'roots': <String>[]},
            onChanged: (_) {},
            onScan: () {},
            onSave: () {},
            recent: const [
              {
                'options': {
                  'roots': ['/fixture/photos'],
                },
                'state': 'complete',
                'stats': {'files': 12},
                'created': 1700000000,
              },
            ],
            onReuse: (value) => restored = value,
          ),
        ),
      ),
    );
    await tester.ensureVisible(find.text('Reuse'));
    expect(find.text('photos'), findsOneWidget);
    expect(find.textContaining('/fixture/photos'), findsOneWidget);
    await tester.tap(find.text('Reuse'));
    expect(restored!['roots'], ['/fixture/photos']);
  });
  testWidgets('progress uses live speed and leaves totals pending', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScanProgress(
            status: const {
              'phase': 'Reading',
              'files': 5,
              'elapsed': 3000,
              'read_per_second': 2048,
            },
            onPause: () {},
            onCancel: () {},
          ),
        ),
      ),
    );
    expect(find.text('2.0 KiB/s'), findsOneWidget);
    expect(find.text('Pending'), findsNWidgets(2));
    expect(find.text('3s'), findsOneWidget);
    await tester.pumpAndSettle();
  });
}
