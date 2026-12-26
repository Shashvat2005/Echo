import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:echo/engine.dart';
import 'package:echo/home.dart';
import 'package:echo/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'review_test.dart' show Fixture;

class Library extends Fixture {
  String? image;
  @override
  Future<Data> call(Data command) async {
    final cmd = command['cmd'];
    if (cmd == 'similar') {
      Data photo(int id, int size) => {
        'id': id,
        'width': size,
        'height': size * 2 ~/ 3,
        'size': size * 455,
        'path':
            '/Volumes/${id == 11 ? "Orchard/Photos" : "Backup/Exports"}/Headland.jpg',
      };
      return {
        'rows': [
          {'a': photo(11, 3600), 'b': photo(12, 1800), 'distance': 2},
        ],
      };
    }
    if (cmd == 'preview' && command['id'] >= 15) {
      return {'image': image, 'seconds': 31.0, 'width': 1920, 'height': 1080};
    }
    if (cmd == 'preview' && command['id'] >= 11) {
      return {
        'image': image,
        'nearBlack': command['id'] == 11 ? 0.6 : 0.9,
        'nearWhite': command['id'] == 11 ? 1.3 : 2.5,
        'exif': ['35 mm   ·   f/8   ·   ISO 100'],
      };
    }
    if (cmd == 'media') {
      return {
        'rows': [
          {
            'category': 'Videos',
            'firstId': 15,
            'secondId': 16,
            'distance': 3,
            'a': '/Travel/Harbour.mov',
            'b': '/Archive/Harbour.mp4',
            'ms1': 31000,
            'ms2': 30995,
          },
        ],
      };
    }
    if (cmd == 'issues') {
      return {
        'rows': [
          {'path': '/Volumes/Backup/Archive', 'message': 'Permission denied'},
        ],
      };
    }
    if (cmd == 'compare') {
      return {
        'shared': 3,
        'leftCount': 4,
        'rightCount': 3,
        'percent': 75.0,
        'kind': 'Subset',
        'rows': [
          for (final name in [
            'Itinerary.pdf',
            'Sunset.jpg',
            'Notes.txt',
            'Headland.jpg',
          ])
            {
              'left': '/Example/Travel/$name',
              'right': name == 'Headland.jpg' ? '' : '/Example/Archive/$name',
            },
        ],
      };
    }
    if (cmd == 'mergePlan') {
      return {
        'token': 2,
        'rows': [
          for (final name in ['Itinerary.pdf', 'Sunset.jpg', 'Notes.txt'])
            {
              'action': 'Skip identical',
              'path': '/Example/Travel/$name',
              'other': '/Example/Archive/$name',
            },
          {
            'action': 'Copy',
            'path': '/Example/Travel/Headland.jpg',
            'other': '/Example/Archive/Headland.jpg',
          },
        ],
      };
    }
    if (cmd == 'history') {
      return {
        'rows': [
          {
            'created': 1765463600,
            'kind': 'Recycle',
            'path': '/Example/Travel/Ferry notes.txt',
            'other': '/Example/Archive/Ferry notes.txt',
            'state': 'Complete',
          },
        ],
      };
    }
    final data = await super.call(command);
    if (cmd == 'init' || cmd == 'library') {
      data['profiles'] = [
        {
          'name': 'Travel backups',
          'options': {
            ...defaultOptions,
            'roots': ['/Example/Travel', '/Example/Archive'],
          },
        },
      ];
      data['scans'][0]['options'] = data['profiles'][0]['options'];
    }
    if (cmd == 'overview') {
      data['options']['media'] = true;
      data['types'] = [
        for (final (i, cat) in ['Images', 'Documents', 'Other'].indexed)
          {
            'category': cat,
            'bytes': [1260000, 790000, 150000][i],
            'count': [3, 4, 1][i],
            'copies': [2, 4, 0][i],
          },
      ];
    }
    return data;
  }
}

Future<String> plate() async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  canvas.drawColor(const Color(0xffc4ddd9), BlendMode.src);
  canvas.drawCircle(
    const Offset(433, 105),
    55,
    Paint()..color = const Color(0xffffdd91),
  );
  canvas.drawRect(
    const Rect.fromLTWH(0, 225, 600, 175),
    Paint()..color = const Color(0xff438491),
  );
  for (int i = 0; i < 4; i++) {
    canvas.drawPath(
      Path()
        ..moveTo(0, 92 + i * 78)
        ..lineTo(137, 140 + i * 62)
        ..lineTo(220 + i * 83, 183 + i * 50)
        ..lineTo(314 + i * 83, 227 + i * 52)
        ..lineTo(0, 245 + i * 55)
        ..close(),
      Paint()
        ..color = [
          const Color(0xff769c9c),
          const Color(0xff416e72),
          const Color(0xff21555a),
          const Color(0xff173a44),
        ][i],
    );
  }
  final pic = rec.endRecording();
  final image = await pic.toImage(600, 400);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  pic.dispose();
  return base64Encode(bytes!.buffer.asUint8List());
}

void main() {
  const shots = bool.fromEnvironment('ECHO_SNAPSHOTS');
  if (!shots) return;
  for (final (name, width, height, dpr, brightness) in [
    ('light', 1120.0, 740.0, 1.0, Brightness.light),
    ('dark', 1120.0, 740.0, 2.0, Brightness.dark),
    ('small', 830.0, 575.0, 1.0, Brightness.light),
    ('wide', 1728.0, 1070.0, 2.0, Brightness.dark),
  ]) {
    testWidgets('Render $name', (t) async {
      t.view.devicePixelRatio = dpr;
      t.view.physicalSize = Size(width * dpr, height * dpr);
      t.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(() {
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
        t.platformDispatcher.clearPlatformBrightnessTestValue();
      });
      final fixture = Library();
      await t.runAsync(() async {
        final font = ByteData.sublistView(
          await File('/System/Library/Fonts/SFNS.ttf').readAsBytes(),
        );
        await (FontLoader(
          'MaterialIcons',
        )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
        for (final family in [
          'Roboto',
          '.SF Pro Text',
          '.SF Pro Display',
          'monospace',
        ]) {
          await (FontLoader(family)..addFont(Future.value(font))).load();
        }
        fixture.image = await plate();
      });
      Widget wrap(Widget child) => RepaintBoundary(
        key: const Key('capture'),
        child: ProviderScope(
          overrides: [engineProvider.overrideWithValue(fixture)],
          child: child,
        ),
      );
      Future<void> snap(String page) async {
        await t.pumpAndSettle();
        await t.runAsync(() async {
          final boundary = t.renderObject<RenderRepaintBoundary>(
            find.byKey(const Key('capture')),
          );
          final image = await boundary.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File('.local/screens/$name/$page.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
        expect(t.takeException(), isNull, reason: '$name $page');
      }

      Future<void> tap(String label) async {
        final text = find.text(label);
        final target = text.evaluate().isEmpty ? find.byTooltip(label) : text;
        await t.ensureVisible(target.first);
        await t.tap(target.first);
        await t.pumpAndSettle();
      }

      await t.pumpWidget(wrap(const Echo()));
      await t.pumpAndSettle();
      await t.runAsync(
        () => precacheImage(
          const AssetImage('assets/mark.png'),
          t.element(find.byType(Workspace)),
        ),
      );
      await t.pumpAndSettle();
      await snap('home');
      await tap('Reuse');
      await snap('locations');
      await tap('Scan settings');
      await snap('options');
      await tap('Profiles');
      await snap('profiles');
      await tap('History');
      await snap('history');
      await tap('File operations');
      await snap('operations');
      await tap('Scans');
      await tap('Review');
      await t.tap(find.byType(Checkbox).first);
      await snap('review');
      await tap('Review…');
      await snap('cleanup');
      await tap('Cancel');
      for (final label in [
        'Storage',
        'Skipped',
        'Media',
        'Photos',
        'Folders',
      ]) {
        await tap(label);
        if (label == 'Photos' || label == 'Media') {
          await t.runAsync(() async {
            for (final img in t.widgetList<Image>(find.byType(Image))) {
              await precacheImage(img.image, t.element(find.byType(Workspace)));
            }
          });
          await t.pump();
        }
        await snap(label.toLowerCase());
      }
      await tap('Compare tree');
      await snap('folders-setup');
      await t.tap(find.widgetWithText(FilledButton, 'Compare'));
      await snap('comparison');
      await t.tap(find.text('Preview merge'));
      await t.pumpAndSettle();
      expect(find.text('Merge preview'), findsOneWidget);
      await snap('merge');
      await tap('Files');
      await snap('file-comparison');
      await tap('Preferences');
      await snap('preferences');
      await t.pumpWidget(
        wrap(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: Theme.of(t.element(find.byType(Workspace))),
            home: Scaffold(
              body: Center(
                child: ScanProgress(
                  status: const {
                    'phase': 'Hashing files',
                    'files': 34081,
                    'total': 23213,
                    'done': 16114,
                    'path': '/Volumes/Orchard/Travel/Summer/Headland.jpg',
                    'elapsed': 12400,
                    'read': 781802211,
                    'read_per_second': 78180221,
                    'skipped': 3,
                  },
                  onPause: () {},
                  onCancel: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await snap('progress');
      await t.pumpWidget(const SizedBox());
    });
  }
}
