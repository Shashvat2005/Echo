import 'package:echo/engine.dart';
import 'package:echo/review.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class EmptyEngine extends Engine {
  EmptyEngine() : super('mock');
  @override
  Future<Data> call(Data command) async => {'groups': <Data>[]};
}

void main() {
  testWidgets('folder modes fetch from empty results', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final calls = <Data>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Review(
            summary: {
              'id': 1,
              'groups': 0,
              'redundant': 0,
              'options': <String, dynamic>{},
              'stats': {'files': 2, 'skipped': 0},
            },
            engine: EmptyEngine(),
            run: (command) async {
              calls.add(Map<String, dynamic>.from(command));
              return {'rows': <Data>[]};
            },
            notify: (_) {},
            onFinished: () {},
            compareFolders: (_) {},
            protected: const [],
            presets: {},
            savePresets: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Folders'));
    await tester.pumpAndSettle();
    expect(calls.last['exhaustive'], false);
    await tester.tap(find.text('Quick suggestions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All folder pairs').last);
    await tester.pumpAndSettle();
    expect(calls.last['exhaustive'], true);
    expect(calls.last['recursive'], false);
    expect(calls.last['offset'], 0);
    await tester.tap(find.text('All folder pairs').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Include subfolders').last);
    await tester.pumpAndSettle();
    expect(calls.last['exhaustive'], true);
    expect(calls.last['recursive'], true);
    expect(calls.last['offset'], 0);
  });
}
