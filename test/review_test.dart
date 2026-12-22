import 'dart:io';
import 'dart:ui' as ui;
import 'package:echo/engine.dart';
import 'package:echo/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class Fixture extends Engine {
  Fixture() : super('mock');
  final log = <String>[];
  @override
  Future<Data> call(Data command) async {
    final String cmd = command['cmd'];
    log.add(cmd);
    return switch (cmd) {
      'init' || 'library' => {
        'profiles': [],
        'scans': [
          {
            'id': 1,
            'created': 1765463600,
            'options': {
              'roots': ['/Example/'],
            },
            'state': 'Complete',
            'stats': {'files': 8},
          },
        ],
      },
      'overview' => {
        'id': 1,
        'groups': 3,
        'redundant': 905780,
        'options': {'images': true},
        'stats': {
          'files': 8,
          'bytes': 2200000,
          'skipped': 1,
          'hits': 0,
          'read': 2200000,
        },
        'types': [],
      },
      'groups' => {
        'groups': [
          for (final (index, name) in [
            'Ferry notes.txt',
            'Itinerary.pdf',
            'Sunset.jpg',
          ].indexed)
            {
              'size': 256000,
              'copies': 2,
              'files': [
                for (int i = 0; i < 2; i++)
                  {
                    'id': index * 2 + i,
                    'path': '/Example/${i == 0 ? 'Travel' : 'Archive'}/$name',
                    'size': 256000,
                    'allocated': 258048,
                    'modified': 1765463600000 + i,
                    'category': 'Documents',
                    'links': 1,
                  },
              ],
            },
        ],
      },
      'folderMatches' => {
        'rows': [
          {
            'left': '/Example/Travel',
            'right': '/Example/Archive',
            'shared': 3,
            'kind': 'Subset',
            'percent': 75.0,
          },
        ],
      },
      'preview' => {'text': 'Ferry leaves at 08:45'},
      'plan' => {
        'token': 1,
        'rows': [
          for (final id in command['selected'] as List<int>)
            {
              'path':
                  '/Example/${id.isEven ? 'Travel' : 'Archive'}/Ferry notes.txt',
              'other':
                  '/Example/${id.isEven ? 'Archive' : 'Travel'}/Ferry notes.txt',
            },
        ],
      },
      _ => throw StateError(cmd),
    };
  }
}

Future<void> snapshot(WidgetTester t, String name) async {
  if (!const bool.fromEnvironment('ECHO_SNAPSHOTS')) return;
  final boundary = t.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key('snap')),
  );
  await t.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('.local/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  testWidgets(
    'compact and wide review protect survivor and require confirmation',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1120, 740);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      if (const bool.fromEnvironment('ECHO_SNAPSHOTS')) {
        await tester.runAsync(() async {
          final data = ByteData.sublistView(
            await File('/System/Library/Fonts/SFNS.ttf').readAsBytes(),
          );
          await (FontLoader('MaterialIcons')
                ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
              .load();
          for (final family in [
            'Roboto',
            '.SF Pro Text',
            '.SF Pro Display',
            'monospace',
          ]) {
            await (FontLoader(family)..addFont(Future.value(data))).load();
          }
        });
      }
      final fixture = Fixture();
      await tester.pumpWidget(
        RepaintBoundary(
          key: const Key('snap'),
          child: ProviderScope(
            overrides: [engineProvider.overrideWithValue(fixture)],
            child: const Echo(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await snapshot(tester, 'home');
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      expect(find.byType(Checkbox), findsNWidgets(6));
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      await snapshot(tester, 'review');
      await tester.tap(find.byType(Checkbox).at(1));
      await tester.pumpAndSettle();
      expect(find.text('Keep one file in every group.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(830, 575);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review…'));
      await tester.pumpAndSettle();
      expect(find.text('Cancel'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(fixture.log, isNot(contains('confirm')));
      await tester.tap(find.text('Folders'));
      await tester.pumpAndSettle();
      expect(find.textContaining('75.0%'), findsOneWidget);
      await tester.tap(find.text('Compare tree'));
      await tester.pumpAndSettle();
      expect(find.text('/Example/Travel'), findsWidgets);
      expect(find.text('/Example/Archive'), findsWidgets);
      expect(fixture.log, isNot(contains('merge')));
      await tester.tap(find.text('Files'));
      await tester.pumpAndSettle();
      expect(find.text('Choose file'), findsNWidgets(2));
      await tester.tap(find.byTooltip('Preferences'));
      await tester.pumpAndSettle();
      expect(find.text('Protected folders'), findsOneWidget);
      expect(find.text('Scheduled scan'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
