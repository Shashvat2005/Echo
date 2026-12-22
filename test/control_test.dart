import 'dart:async';
import 'dart:io';

import 'package:echo/engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Dart can pause and cancel an active scan without blocking on the worker',
    () async {
      final tmp = await Directory.systemTemp.createTemp('echo-control-');
      addTearDown(() => tmp.delete(recursive: true));
      final input = await Directory('${tmp.path}/files').create();
      final payload = List<int>.filled(32768, 65);
      for (var i = 0; i < 1200; i++) {
        await File('${input.path}/$i.bin').writeAsBytes(payload);
      }
      final engine = Engine('${tmp.path}/echo.sqlite');
      final watch = Stopwatch()..start();
      var polls = 0;
      final worker = engine.call({
        'cmd': 'scan',
        'options': {
          'roots': [input.path],
          'workers': 1,
        },
      });
      try {
        while (watch.elapsed.inSeconds < 10) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
          final status = invoke({'cmd': 'status'});
          polls++;
          if (status['phase'] == 'Reading folders' ||
              status['phase'] == 'Hashing files') {
            final paused = invoke({'cmd': 'pause'});
            expect(paused['paused'], true);
            await Future<void>.delayed(const Duration(milliseconds: 70));
            final atRest = invoke({'cmd': 'status'});
            await Future<void>.delayed(const Duration(milliseconds: 70));
            final stillPaused = invoke({'cmd': 'status'});
            expect(stillPaused['files'], atRest['files']);
            expect(stillPaused['read'], atRest['read']);
            expect(invoke({'cmd': 'pause'})['paused'], false);
            break;
          }
        }
        expect(polls, greaterThan(0));
        expect(watch.elapsed.inSeconds, lessThan(10));
      } finally {
        invoke({'cmd': 'cancel'});
      }
      final scan = await worker;
      expect(scan['state'], 'Cancelled');
      final state = await engine.call({'cmd': 'library'});
      expect(state['scans'].first['state'], 'Cancelled');
      expect((await engine.call({'cmd': 'history'}))['rows'], isEmpty);
    },
  );
}
