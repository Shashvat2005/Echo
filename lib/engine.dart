import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'package:ffi/ffi.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
  final String db;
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
