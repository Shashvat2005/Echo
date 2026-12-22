import 'dart:convert';
import 'dart:io';

/// Writes [groups] to a new local report file in CSV, JSON, or HTML format.
///
/// The output is created exclusively, so an existing file is never replaced.
/// Data is consumed incrementally; large groups can span multiple chunks.
Future<void> writeReport(
  File output,
  String format,
  Stream<Map<String, dynamic>> groups,
) async {
  if (format != 'csv' && format != 'json' && format != 'html') {
    throw ArgumentError.value(format, 'format', 'Expected csv, json, or html');
  }

  await output.create(exclusive: true);
  final sink = output.openWrite(mode: FileMode.writeOnly);
  try {
    switch (format) {
      case 'csv':
        sink.writeln('hash,size,category,path,modified');
        await for (final group in groups) {
          final files = group['files'] as List;
          for (final file in files) {
            sink.writeln(
              [
                _csvCell(group['hash']),
                _csvCell(group['size']),
                _csvCell(group['category']),
                _csvCell(file['path']),
                _csvCell(file['modified']),
              ].join(','),
            );
          }
        }
        break;
      case 'json':
        sink.write('[');
        var first = true;
        int seen = 0;
        Object? openId;
        await for (final group in groups) {
          final files = group['files'] as List;
          final start = group['memberOffset'] ?? 0;
          if (start == 0) {
            if (seen != 0) throw StateError('Truncated report group');
            if (!first) sink.write(',');
            first = false;
            final meta = {...group}
              ..remove('files')
              ..remove('memberOffset');
            openId = meta['id'];
            final encoded = jsonEncode(meta);
            sink.write(encoded.substring(0, encoded.length - 1));
            if (meta.isNotEmpty) sink.write(',');
            sink.write('"files":[');
          } else if (start != seen || group['id'] != openId) {
            throw StateError('Unexpected report page');
          }
          for (final file in files) {
            if (seen > 0) sink.write(',');
            sink.write(jsonEncode(file));
            seen++;
          }
          if (seen == (group['copies'] ?? files.length)) {
            sink.write(']}');
            seen = 0;
          }
        }
        if (seen != 0) throw StateError('Incomplete report');
        sink.write(']');
        break;
      case 'html':
        sink.write('''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Duplicate report</title>
<style>
body { font: 16px system-ui, sans-serif; margin: 2rem; color: #202124; }
table { border-collapse: collapse; width: 100%; }
th, td { border: 1px solid #bbb; padding: .5rem; text-align: left; }
th { background: #f1f3f4; }
code { overflow-wrap: anywhere; }
</style>
</head>
<body>
<h1>Duplicate report</h1>
<table>
<thead><tr><th>Hash</th><th>Size</th><th>Category</th><th>Path</th><th>Modified</th></tr></thead>
<tbody>
''');
        await for (final group in groups) {
          final files = group['files'] as List;
          for (final file in files) {
            sink.write(
              '<tr><td><code>${_html(group['hash'])}</code></td>'
              '<td>${_html(group['size'])}</td>'
              '<td>${_html(group['category'])}</td>'
              '<td><code>${_html(file['path'])}</code></td>'
              '<td>${_html(file['modified'])}</td></tr>\n',
            );
          }
        }
        sink.write('''</tbody>
</table>
</body>
</html>
''');
        break;
    }
    await sink.flush();
    await sink.close();
  } catch (_) {
    await sink.close();
    // Do not unlink a path that another process could have replaced.
    rethrow;
  }
}

String _csvCell(Object? value) {
  var text = '$value';
  if (RegExp(r'^\s*[=+\-@]').hasMatch(text)) text = "'$text";
  if (text.contains(RegExp(r'[",\r\n]'))) {
    text = '"${text.replaceAll('"', '""')}"';
  }
  return text;
}

String _html(Object? value) => '$value'
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
