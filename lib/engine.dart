import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:ffi/ffi.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class CorruptIndex implements Exception {
  const CorruptIndex(this.message);
  final String message;
  @override
  String toString() => message;
}

typedef Data = Map<String, dynamic>;
@Native<Pointer<Utf8> Function(Pointer<Utf8>)>(symbol: 'echo_call')
external Pointer<Utf8> _call(Pointer<Utf8> request);
@Native<Void Function(Pointer<Utf8>)>(symbol: 'echo_free')
external void _free(Pointer<Utf8> response);

Data invoke(Data command) {
  final request = jsonEncode(command).toNativeUtf8();
  try {
    final response = _call(request);
    try {
      final result = jsonDecode(response.toDartString()) as Data;
      if (result['corrupt'] == true) throw CorruptIndex(result['error']);
      if (result.containsKey('error')) throw Exception(result['error']);
      return result;
    } finally {
      _free(response);
    }
  } finally {
    malloc.free(request);
  }
}

final engineProvider = Provider<Engine>(
  (ref) => throw StateError('Missing database'),
);

class Engine {
  Engine(this.db);
  Future<void> _tail = Future.value();
  String db;
  static Future<Engine> inDirectory(Directory root) async {
    var generation = 0;
    await for (final entry in root.list(followLinks: false)) {
      if (entry is! File) continue;
      final match = RegExp(
        r'^Echo-(\d+)\.sqlite$',
      ).firstMatch(p.basename(entry.path));
      if (match != null) {
        final id = int.tryParse(match.group(1)!) ?? 0;
        if (id > generation) generation = id;
      }
    }
    return Engine(
      p.join(
        root.path,
        generation == 0 ? 'Echo.sqlite' : 'Echo-$generation.sqlite',
      ),
    );
  }

  /// Explicit recovery is available only when SQLite identifies corruption.
  /// Preserve the old database and its sidecars in place for offline recovery.
  Future<void> recover() async {
    try {
      await call({'cmd': 'init'});
      return;
    } on CorruptIndex {
      final root = File(db).parent;
      final name = 'Echo-${DateTime.now().microsecondsSinceEpoch}.sqlite';
      final fresh = await File(p.join(root.path, name)).create(exclusive: true);
      final candidate = Engine(fresh.path);
      await candidate.call({'cmd': 'init'});
      db = candidate.db;
    }
  }

  Future<Data> call(Data command) {
    final input = {...command, 'db': db};
    final result = _tail.then((_) => _run(input));
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  static Future<Data> _run(Data input) => Isolate.run(() => invoke(input));
  Stream<Data> export(int id) async* {
    for (int offset = 0; ; offset += 30) {
      final page = await call({'cmd': 'groups', 'id': id, 'offset': offset});
      final groups = (page['groups'] as List).cast<Data>();
      for (final group in groups) {
        var chunk = (group['files'] as List).cast<Data>();
        var sent = 0;
        while (true) {
          yield {...group, 'files': chunk, 'memberOffset': sent};
          sent += chunk.length;
          if (sent == group['copies']) break;
          if (chunk.isEmpty || sent > group['copies']) {
            throw StateError('Incomplete group');
          }
          final next = await call({
            'cmd': 'members',
            'id': id,
            'group': group['id'],
            'anchor': chunk.last['id'],
          });
          chunk = (next['files'] as List).cast<Data>();
        }
      }
      if (groups.length < 30) return;
    }
  }
}

const defaultOptions = <String, dynamic>{
  'roots': <String>[],
  'hidden': false,
  'recursive': true,
  'min': 0,
  'max': 0,
  'extensions': <String>[],
  'exclude': <String>[],
  'scope': 'all',
  'images': false,
  'media': false,
  'threshold': 6,
  'workers': 3,
};
