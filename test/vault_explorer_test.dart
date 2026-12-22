import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:echo/engine.dart';
import 'package:echo/vault_explorer.dart';

void main() {
  testWidgets('hierarchy selection excludes overlapping projects', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(680, 425);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final projects = <Data>[
      {
        'path': '/synthetic/root',
        'excluded': 100,
        'name': 'Root',
        'size': 1000,
        'technologies': ['Dart'],
        'drive': 'Test',
      },
      {
        'path': '/synthetic/root/child',
        'name': 'Child',
        'parent': '/synthetic/root',
        'size': 500,
        'technologies': ['Dart'],
        'drive': 'Test',
      },
      {
        'path': '/synthetic/huge',
        'name': 'Huge',
        'size': 90000000,
        'excluded': 0,
        'technologies': ['Node.js'],
        'drive': 'Test',
      },
    ];
    var selected = <String>{};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => VaultExplorer(
              projects: projects,
              selected: selected,
              onSelection: (value) => setState(() => selected = value),
              onPreview: (_) {},
              onReveal: (_) {},
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Framework'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Root')).dy,
      lessThan(tester.getTopLeft(find.text('Huge')).dy),
    );
    await tester.tap(find.byTooltip('Expand'));
    await tester.pump();
    expect(find.text('Child'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Breakdown'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Select Root'));
    await tester.pump();
    expect(selected, {'/synthetic/root'});
    await tester.tap(find.bySemanticsLabel('Select Child'));
    await tester.pump();
    expect(selected, {'/synthetic/root/child'});
    expect(tester.takeException(), isNull);
  });
}
