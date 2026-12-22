// macOS-only sandbox test. Generated files and a private temporary index.
import 'dart:io';
import 'package:echo/engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const MaterialApp(
      home: Scaffold(body: Center(child: Text('Checking a generated folder…'))),
    ),
  );
  const channel = MethodChannel('echo/files');
  // Let the profile runner attach before this short-lived check exits.
  await Future<void>.delayed(const Duration(seconds: 3));
  final folder = await Directory.systemTemp.createTemp('echo-grant-');
  var code = 1;
  try {
    final path = await folder.resolveSymbolicLinks();
    final saved = await channel.invokeMapMethod<String, String>(
      'rememberFolders',
      [path],
    );
    if (saved?[path]?.isNotEmpty != true) throw StateError('No bookmark');
    final args = {
      'name': 'generated',
      'saved': saved,
      'roots': [path],
    };
    await channel.invokeMethod<void>('accessFolders', args);
    // On sandboxed macOS, the default temporary directory can be below
    // Library. A working bookmark must never override protected locations.
    if (path.split('/').contains('Library')) {
      final engine = Engine('$path/check.sqlite');
      final left = await Directory('$path/A').create();
      final right = await Directory('$path/B').create();
      final fixture = await File(
        '${left.path}/one.txt',
      ).writeAsString('Generated pair');
      await File('${right.path}/two.txt').writeAsString('Generated pair');
      try {
        await engine.call({
          'cmd': 'scan',
          'options': {
            'roots': [left.path, right.path],
          },
        });
        throw StateError('Accepted a protected directory');
      } on Exception catch (e) {
        if (!e.toString().contains(
          'None of the selected folders were accessible',
        )) {
          rethrow;
        }
      }
      final details = await engine.call({'cmd': 'issues', 'id': 1});
      final rows = details['rows'] as List;
      if (rows.length != 2 ||
          !rows.every(
            (row) => row['message'] == 'Protected, offline or linked folder',
          )) {
        throw StateError('Missing protected folder diagnostics');
      }
      try {
        await engine.call({
          'cmd': 'mergePlan',
          'left': left.path,
          'right': right.path,
        });
        throw StateError('Accepted a protected merge');
      } on Exception catch (e) {
        if (!e.toString().contains('Protected or relative path')) rethrow;
      }
      final history = await engine.call({'cmd': 'history'});
      if ((history['rows'] as List).isNotEmpty ||
          await fixture.readAsString() != 'Generated pair' ||
          await File('${right.path}/one.txt').exists()) {
        throw StateError('Unexpected effect in a protected directory');
      }
      stdout.writeln('ECHO_SANDBOX protected Library scan and merge refused');
    }
    await channel.invokeMethod<void>('releaseFolders', 'generated');
    try {
      await channel.invokeMethod<void>('accessFolders', {
        ...args,
        'roots': ['$path/no-access'],
      });
      throw StateError('Bookmark path mismatch accepted');
    } on PlatformException catch (e) {
      if (e.code != 'folder_access') rethrow;
    }
    stdout.writeln(
      'ECHO_GRANT passed create, resolve, release and mismatch refusal',
    );
    code = 0;
  } catch (e) {
    stderr.writeln('ECHO_GRANT failed $e');
  } finally {
    await folder.delete(recursive: true);
  }
  exit(code);
}
