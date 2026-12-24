// Opt-in release test harness. Never initialize a regular Echo profile here.
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'engine.dart';

class ScanBenchmark {
  ScanBenchmark._(this.mode, this.fixture, this.output);
  final String mode;
  final String fixture;
  final Directory output;

  static Future<ScanBenchmark?> fromArguments(List<String> args) async {
    if (!Platform.isWindows ||
        args.length != 2 ||
        args.first != '--echo-scan-test') {
      return null;
    }
    final mode = args.last;
    final fixture = Platform.environment['ECHO_SCAN_FIXTURE'];
    if (fixture == null ||
        !p.isAbsolute(fixture) ||
        !{'discovery', 'exact', 'advanced'}.contains(mode) ||
        !await File(p.join(fixture, 'flat', 'file0.bin')).exists() ||
        !await File(p.join(fixture, 'flat', 'file42.png')).exists()) {
      throw ArgumentError('Expected a generated ScanFixture directory');
    }
    final output = await Directory(
      p.dirname(fixture),
    ).createTemp('echo-test-$mode-');
    return ScanBenchmark._(mode, fixture, output);
  }

  Data get options => {
    ...defaultOptions,
    'roots': [fixture],
    'images': mode == 'advanced',
    'media': mode == 'advanced',
  };

  Future<void> finish(Data report, Stopwatch clock, {int? groups}) async {
    final file = File(p.join(output.path, 'timing.json'));
    await file.create(exclusive: true);
    await file.writeAsString(
      jsonEncode({
        'mode': mode,
        'wall_ms': clock.elapsedMilliseconds,
        'groups': groups,
        'native_library_loaded': true,
        'report': report,
      }),
      flush: true,
    );
    exit(0);
  }
}
