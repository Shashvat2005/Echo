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
}
