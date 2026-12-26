import 'package:echo/compare.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('prompts for folders before comparison', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FolderCompare(run: (_) async => {}, notify: (_) {}),
        ),
      ),
    );
    expect(find.text('Choose two folders to get started.'), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Compare'),
    );
    expect(button.onPressed, isNull);
  });
  testWidgets('compares and confirms a preview at compact size', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(650, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final folders = ['/source', '/destination'];
    final calls = <Data>[];
    final notices = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FolderCompare(
            selectDirectory: () async => folders.removeAt(0),
            notify: notices.add,
            run: (args) async {
              calls.add(args);
              switch (args['cmd']) {
                case 'compare':
                  return {
                    'shared': 1,
                    'leftCount': 2,
                    'rightCount': 1,
                    'percent': 50.123,
                    'kind': 'Partial',
                    'rows': [
                      {'left': '/source/a', 'right': '/destination/a'},
                      {'left': '/source/b', 'right': ''},
                    ],
                  };
                case 'mergePlan':
                  return {
                    'token': 7,
                    'rows': [
                      {
                        'path': '/source/b',
                        'other': '/destination/b',
                        'action': 'Copy',
                      },
                    ],
                  };
                default:
                  return {'completed': 0, 'remaining': 1};
              }
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choose folder').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose folder'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Compare'));
    await tester.pumpAndSettle();
    expect(find.text('50.1% overlap · Partial'), findsOneWidget);
    expect(calls.first['left'], '/source');
    await tester.tap(find.text('Preview merge'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Review and confirm merge'));
    await tester.tap(find.text('Review and confirm merge'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls.length, 2);
    await tester.tap(find.text('Review and confirm merge'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm merge'));
    await tester.pumpAndSettle();
    expect(calls.last, {'cmd': 'merge', 'confirmed': true, 'token': 7});
    expect(notices.single, contains('1 remaining'));
    expect(notices.single, isNot(contains('complete:')));
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'conflicts refresh the plan, filters do not limit the confirmation, swapping clears it',
    (tester) async {
      final calls = <Data>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: FolderCompare(
              initialLeft: '/Disk/Trip',
              initialRight: '/Backup/Trip',
              notify: (e) => fail(e),
              run: (args) async {
                calls.add(args);
                final skip = args['skipConflicts'] == true;
                return {
                  'token': skip ? 2 : 1,
                  'rows': [
                    {
                      'path': '/Disk/Trip/Hills.jpg',
                      'other': '/Backup/Trip/Hills.jpg',
                      'action': 'Copy',
                    },
                    {
                      'path': '/Disk/Trip/Map.pdf',
                      'other': skip
                          ? '/Backup/Trip/Map.pdf'
                          : '/Backup/Trip/Map (2).pdf',
                      'action': skip ? 'Skip conflict' : 'Keep both',
                    },
                  ],
                };
              },
            ),
          ),
        ),
      );
      Future<void> tap(String label) async {
        await tester.tap(find.text(label).first);
        await tester.pumpAndSettle();
      }

      await tap('Preview merge');
      expect(find.text('Map (2).pdf'), findsOneWidget);
      await tap('Skip file');
      expect(calls.last['skipConflicts'], true);
      expect(find.text('Map (2).pdf'), findsNothing);
      await tap('Skip conflict');
      expect(find.text('Hills.jpg'), findsNothing);
      await tap('Review and confirm merge');
      expect(find.text('Copy 1 file?'), findsOneWidget);
      expect(find.text('To\n/Backup/Trip'), findsOneWidget);
      await tap('Cancel');
      await tester.tap(find.byTooltip('Swap source and destination'));
      await tester.pumpAndSettle();
      expect(find.text('Review and confirm merge'), findsNothing);
      await tap('Preview merge');
      expect(calls.last['left'], '/Backup/Trip');
      expect(calls.last['right'], '/Disk/Trip');
      expect(calls.every((e) => e['cmd'] == 'mergePlan'), isTrue);
    },
  );

  testWidgets(
    'pages use the native preview and cannot confirm a failed refresh',
    (tester) async {
      final calls = <Data>[];
      final errors = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FolderCompare(
              initialLeft: '/A',
              initialRight: '/B',
              notify: errors.add,
              run: (args) async {
                calls.add(args);
                if (args['skipConflicts'] == true) {
                  throw Exception('Preview expired');
                }
                final start = args['offset'] ?? 0;
                return {
                  if (args['cmd'] == 'mergePlan') 'token': 3,
                  'preview': 42,
                  'counts': {'All': 201, 'Copy': 201},
                  'rows': [
                    for (var i = start; i < start + 200 && i < 201; i++)
                      {
                        'path': '/A/$i.txt',
                        'other': '/B/$i.txt',
                        'action': 'Copy',
                      },
                  ],
                };
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Preview merge'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Next page'));
      await tester.pumpAndSettle();
      expect(calls.last, {
        'cmd': 'folderPage',
        'preview': 42,
        'offset': 200,
        'filter': 'All',
      });
      expect(find.text('200.txt'), findsNWidgets(2));
      await tester.tap(find.text('Skip file'));
      await tester.pumpAndSettle();
      expect(errors.single, contains('Preview expired'));
      expect(find.text('Review and confirm merge'), findsNothing);
      expect(calls.where((e) => e['cmd'] == 'merge'), isEmpty);
    },
  );
}
