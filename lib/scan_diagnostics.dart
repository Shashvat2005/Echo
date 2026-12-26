import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const echoVersion = '0.4.2+9';

// This receives only the aggregate Rust report. Scan status also contains the
// current path and must never be passed to the clipboard.
class CopyDiagnostics extends StatelessWidget {
  const CopyDiagnostics(this.report, {super.key, this.compact = false});
  final Map<String, dynamic> report;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    Future<void> copy() async {
      final text = const JsonEncoder.withIndent('  ').convert({
        'version': echoVersion,
        'native_library_loaded': true,
        ...report,
      });
      try {
        await Clipboard.setData(ClipboardData(text: text));
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Scan diagnostics copied without file paths.'),
          ),
        );
      } on PlatformException {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Clipboard unavailable. Try again.')),
        );
      }
    }

    const label = 'Copy scan diagnostics';
    const icon = Icon(Icons.speed_rounded);
    return compact
        ? IconButton(tooltip: label, onPressed: copy, icon: icon)
        : TextButton.icon(
            onPressed: copy,
            icon: icon,
            label: const Text(label),
          );
  }
}
