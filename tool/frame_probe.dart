// Run with flutter run --profile -d macos -t tool/frame_probe.dart.
// Synthetic review only. No platform actions or cleanup commands are dispatched.
import 'dart:io';
import 'dart:ui' show FrameTiming;
import 'package:echo/design.dart';
import 'package:echo/engine.dart';
import 'package:echo/review.dart';
import 'package:echo/vault_explorer.dart';
import 'package:flutter/material.dart';

class Fixture extends Engine {
  Fixture() : super('synthetic');
  @override
  Future<Data> call(Data command) async {
    if (command['cmd'] == 'preview') {
      return {'text': 'Generated review fixture'};
    }
    if (command['cmd'] != 'groups') throw StateError('Read-only fixture');
    return {
      'groups': [
        for (int group = 0; group < 30; group++)
          {
            'id': group,
            'size': 4096,
            'copies': 100,
            'files': [
              for (int i = 0; i < 100; i++)
                {
                  'id': group * 100 + i,
                  'path': '/Generated/Drive $i/Travel/Itinerary $group.txt',
                  'size': 4096,
                  'allocated': 4096,
                  'category': 'Documents',
                  'modified': 1765463600000,
                  'links': 1,
                },
            ],
          },
      ],
    };
  }
}

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final key = GlobalKey();
  final engine = Fixture();
  const vault = bool.fromEnvironment("ECHO_VAULT_PROBE");
  final projects = <Data>[
    if (vault)
      for (var i = 0; i < 3000; i++)
        {
          'path': '/Generated/Drive/Projects/Example $i',
          'name': 'Example $i',
          'size': (i + 1) * 1048576,
          'excluded': (i % 61) * 10240,
          'modified': 1765463600000,
          'technologies': [i.isEven ? 'Flutter' : 'Rust'],
          'drive': 'Generated',
          'confidence': 'High',
        },
  ];
  runApp(
    MaterialApp(
      theme: EchoDesign.theme(Brightness.light),
      home: Scaffold(
        body: vault
            ? VaultExplorer(
                key: key,
                projects: projects,
                selected: const {},
                onSelection: (_) {},
                onPreview: (_) {},
                onReveal: (_) {},
              )
            : Review(
                key: key,
                summary: const {
                  'id': 1,
                  'groups': 30,
                  'options': {},
                  'stats': {'files': 3000, 'skipped': 0},
                  'redundant': 12165120,
                },
                engine: engine,
                run: engine.call,
                notify: debugPrint,
                onFinished: () {},
                compareFolders: (_) {},
                protected: const [],
                presets: const {},
                savePresets: (_) {},
              ),
      ),
    ),
  );
  await Future<void>.delayed(const Duration(seconds: 2));
  ScrollController? list;
  void visit(Element e) {
    final widget = e.widget;
    if (widget is ListView && widget.controller != null) {
      list = widget.controller;
    }
    e.visitChildren(visit);
  }

  key.currentContext!.visitChildElements(visit);
  if (list == null || !list!.hasClients) throw StateError('Review not ready');
  final frames = <FrameTiming>[];
  binding.addTimingsCallback(frames.addAll);
  await list!.animateTo(
    24000,
    duration: const Duration(seconds: 5),
    curve: Curves.linear,
  );
  await Future<void>.delayed(const Duration(milliseconds: 1300));
  if (frames.isEmpty) throw StateError('No raster measurements');
  String stats(Duration Function(FrameTiming) value) {
    final times = frames.map((f) => value(f).inMicroseconds).toList()..sort();
    return 'median ${times[times.length ~/ 2]} us, p95 ${times[(times.length * .95).floor()]} us';
  }

  stdout.writeln(
    'ECHO_PROBE ${frames.length} frames, offset ${list!.offset}, build ${stats((f) => f.buildDuration)}, raster ${stats((f) => f.rasterDuration)}',
  );
  exit(0);
}
