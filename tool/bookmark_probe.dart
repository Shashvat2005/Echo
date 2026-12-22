// macOS-only sandbox test. No index or personal folder access.
import 'dart:io';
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
    await folder.delete();
  }
  exit(code);
}
