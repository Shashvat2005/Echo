import 'package:echo/file_compare.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('compares mocked files and clears result on change', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(650, 450);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final paths = ['/a', '/b', '/c'];
    final calls = <Map<String, dynamic>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FileCompare(
            chooseFile: () async => paths.removeAt(0),
            notify: (_) {},
            run: (request) async {
              calls.add(request);
              return {
                'identical': true,
                'sameObject': false,
                'aSize': 3,
                'bSize': 3,
                'compared': 3,
              };
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choose file').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose file'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Compare files'));
    await tester.pumpAndSettle();
    expect(calls.single, {'cmd': 'compareFiles', 'left': '/a', 'right': '/b'});
    expect(find.text('Identical contents'), findsOneWidget);
    await tester.tap(find.text('First file'));
    await tester.pumpAndSettle();
    expect(find.text('Identical contents'), findsNothing);
    expect(find.text('First: /c'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
