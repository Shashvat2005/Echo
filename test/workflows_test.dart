import 'package:echo/engine.dart';
import 'package:echo/main.dart';
import 'package:echo/review.dart';
import 'package:echo/selection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'review_test.dart' show Fixture;

Future<void> workspace(WidgetTester t, Engine engine) async {
  t.view.physicalSize = const Size(1120, 740);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    ProviderScope(
      overrides: [engineProvider.overrideWithValue(engine)],
      child: const Echo(),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  test('quality advice separates detail from resolution and handles ties', () {
    expect(photoAdvice(1, -1), contains('softer'));
    expect(photoAdvice(0, 1), contains('stronger'));
    expect(photoAdvice(0, 0), contains('check both'));
  });
  testWidgets(
    'arrow keys inspect the next path and Space selects only that row',
    (t) async {
      final e = Fixture();
      await workspace(t, e);
      await t.tap(find.text('History'));
      await t.pumpAndSettle();
      await t.tap(find.text('Review'));
      await t.pumpAndSettle();
      await t.tap(find.text('/Example/Travel').first);
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pumpAndSettle();
      expect(find.text('/Example/Archive/Ferry notes.txt'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pumpAndSettle();
      expect(t.widget<Checkbox>(find.byType(Checkbox).at(1)).value, true);
      expect(t.widget<Checkbox>(find.byType(Checkbox).at(0)).value, false);
      await t.tap(find.text('Review…'));
      await t.pumpAndSettle();
      final paths = t.widgetList<SelectableText>(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(SelectableText),
        ),
      );
      expect(paths.map((p) => p.data), [
        '/Example/Archive/Ferry notes.txt',
        '/Example/Travel/Ferry notes.txt',
      ]);
      expect(
        find.descendant(of: find.byType(AlertDialog), matching: find.text(bin)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Keep'),
        ),
        findsOneWidget,
      );
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(e.log, isNot(contains('confirm')));
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'preferences search and no results recover without changing saved settings',
    (t) async {
      final e = Fixture();
      await workspace(t, e);
      await t.tap(find.text('Preferences'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'protected');
      await t.pumpAndSettle();
      expect(find.text('Protected folders'), findsOneWidget);
      expect(find.text('Scheduled scan'), findsNothing);
      await t.enterText(find.byType(TextField), 'not-a-preference');
      await t.pumpAndSettle();
      expect(find.text('No matching preferences'), findsOneWidget);
      await t.enterText(find.byType(TextField), '');
      await t.pumpAndSettle();
      expect(find.text('Scheduled scan'), findsOneWidget);
      expect(e.log, isNot(contains('preference')));
      await t.pumpWidget(const SizedBox());
    },
  );
  test('drive preference honors device identity and protected survivors', () {
    final first = <String, dynamic>{
      'path': '/Volumes/A/file',
      'volume': '1',
      'links': 1,
    };
    final second = <String, dynamic>{
      'path': '/Volumes/Backups/file',
      'volume': '2',
      'links': 1,
    };
    const rule = Selection('Preferred drive', preference: '2');
    expect(rule.keep([first, second], []), same(second));
    expect(
      rule.keep([
        {...first, 'links': 2},
        second,
      ], [])['volume'],
      '1',
    );
  });
}
