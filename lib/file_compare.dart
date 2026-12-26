import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import 'compare_pair.dart';

class FileCompare extends StatefulWidget {
  const FileCompare({
    super.key,
    required this.run,
    required this.notify,
    this.chooseFile,
  });
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) run;
  final void Function(String) notify;
  final Future<String?> Function()? chooseFile;
  @override
  State<FileCompare> createState() => _FileCompareState();
}

class _FileCompareState extends State<FileCompare> {
  String? left, right;
  Map<String, dynamic>? result;
  bool busy = false;
  Future<void> compare() async {
    setState(() {
      busy = true;
      result = null;
    });
    try {
      final value = await widget.run({
        'cmd': 'compareFiles',
        'left': left,
        'right': right,
      });
      if (mounted) setState(() => result = value);
    } catch (e) {
      widget.notify(e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final same = result?['sameObject'] == true;
    final identical = result?['identical'] == true;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Compare files', style: theme.textTheme.headlineMedium),
          const SizedBox(height: 6),
          Text(
            'Compare two files byte by byte.',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 20),
          ComparePair(
            files: true,
            left: left,
            right: right,
            leftDetail: result == null ? null : '${result!['aSize']} bytes',
            rightDetail: result == null ? null : '${result!['bSize']} bytes',
            pick: widget.chooseFile ?? () async => (await openFile())?.path,
            busy: busy,
            notify: widget.notify,
            changed: (a, b) => setState(() {
              left = a;
              right = b;
              result = null;
            }),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: busy || left == null || right == null ? null : compare,
            icon: const Icon(Icons.compare_arrows),
            label: const Text('Compare files'),
          ),
          if (result != null) ...[
            const SizedBox(height: 24),
            Text(
              same
                  ? 'Same file object'
                  : identical
                  ? 'Identical contents'
                  : 'Different contents',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            Text(
              same
                  ? 'Both paths refer to the same file.'
                  : identical
                  ? 'These are independent files with identical bytes.'
                  : 'The file contents differ.',
            ),
            const SizedBox(height: 12),
            Text('${result!['compared']} bytes compared'),
          ],
        ],
      ),
    );
  }
}
