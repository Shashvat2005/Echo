import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

class ScanHome extends StatelessWidget {
  const ScanHome({
    super.key,
    required this.options,
    required this.onChanged,
    required this.onScan,
    required this.onSave,
  });
  final Map<String, dynamic> options;
  final ValueChanged<Map<String, dynamic>> onChanged;
  final VoidCallback onScan, onSave;
  void update(String key, dynamic value) => onChanged({...options, key: value});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final roots = List<String>.from(options['roots'] ?? []);
    Future<void> addFolder() async {
      final path = await getDirectoryPath();
      if (path != null && !roots.contains(path)) {
        update('roots', [...roots, path]);
      }
    }

    Widget toggle(String title, String key) => SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      value: options[key] == true,
      onChanged: (v) => update(key, v),
    );
    Widget field(String label, String key, {bool number = false}) =>
        TextFormField(
          key: ValueKey(key),
          initialValue: options[key] is List
              ? (options[key] as List).join(', ')
              : '${options[key] ?? ''}',
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: (v) => update(
            key,
            number
                ? (int.tryParse(v) ?? 0).clamp(0, 0x7fffffffffffffff)
                : v
                      .split(',')
                      .map((e) => e.trim())
                      .where((e) => e.isNotEmpty)
                      .toList(),
          ),
        );
    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 940),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Find duplicate files',
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Choose folders to compare. Echo scans them locally and leaves your files in place.',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 24),
              DropTarget(
                onDragDone: (details) {
                  final paths = details.files.map((f) => f.path);
                  update('roots', {...roots, ...paths}.toList());
                },
                child: InkWell(
                  onTap: addFolder,
                  borderRadius: BorderRadius.circular(18),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant,
                      ),
                    ),
                    child: Column(
                      children: [
                        CustomPaint(
                          size: const Size(88, 68),
                          painter: _FolderArt(theme.colorScheme.primary),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Drop folders here',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'or click to choose a folder',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (roots.isNotEmpty) ...[
                const SizedBox(height: 16),
                ...roots.map(
                  (path) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.folder_outlined,
                      color: theme.colorScheme.primary,
                    ),
                    title: Text(
                      path,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: IconButton(
                      tooltip: 'Remove folder',
                      icon: const Icon(Icons.close),
                      onPressed: () => update(
                        'roots',
                        roots.where((p) => p != path).toList(),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Scan settings'),
                subtitle: const Text('Fine-tune what Echo looks for'),
                children: [
                  toggle('Include subfolders', 'recursive'),
                  toggle('Include hidden files', 'hidden'),
                  toggle('Find similar images', 'images'),
                  toggle(
                    'Compare video and audio samples (requires FFmpeg)',
                    'media',
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: options['scope'] ?? 'all',
                    decoration: const InputDecoration(
                      labelText: 'Compare files',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'all', child: Text('Everywhere')),
                      DropdownMenuItem(
                        value: 'across',
                        child: Text('Across selected folders'),
                      ),
                      DropdownMenuItem(
                        value: 'within',
                        child: Text('Within each folder'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) update('scope', v);
                    },
                  ),
                  const SizedBox(height: 16),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final width = constraints.maxWidth > 500
                          ? (constraints.maxWidth - 12) / 2
                          : constraints.maxWidth;
                      return Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          SizedBox(
                            width: width,
                            child: field(
                              'Minimum size (bytes)',
                              'min',
                              number: true,
                            ),
                          ),
                          SizedBox(
                            width: width,
                            child: field(
                              'Maximum size (0 = unlimited)',
                              'max',
                              number: true,
                            ),
                          ),
                          SizedBox(
                            width: width,
                            child: field(
                              'Extensions, comma separated',
                              'extensions',
                            ),
                          ),
                          SizedBox(
                            width: width,
                            child: field('Exclude paths containing', 'exclude'),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Media similarity per 64 bits: ${options['threshold'] ?? 0} differing bits',
                  ),
                  Slider(
                    value: ((options['threshold'] ?? 0) as num)
                        .toDouble()
                        .clamp(0, 16),
                    min: 0,
                    max: 16,
                    divisions: 16,
                    onChanged: (v) => update('threshold', v.round()),
                  ),
                  Text('Workers: ${options['workers'] ?? 1}'),
                  Slider(
                    value: ((options['workers'] ?? 1) as num).toDouble().clamp(
                      1,
                      8,
                    ),
                    min: 1,
                    max: 8,
                    divisions: 7,
                    onChanged: (v) => update('workers', v.round()),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: roots.isEmpty ? null : onScan,
                    icon: const Icon(Icons.search),
                    label: const Text('Start scan'),
                  ),
                  OutlinedButton.icon(
                    onPressed: onSave,
                    icon: const Icon(Icons.bookmark_border),
                    label: const Text('Save settings'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FolderArt extends CustomPainter {
  _FolderArt(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final folder = Path()
      ..moveTo(12, 25)
      ..lineTo(12, 52)
      ..quadraticBezierTo(12, 57, 17, 57)
      ..lineTo(68, 57)
      ..quadraticBezierTo(73, 57, 73, 52)
      ..lineTo(73, 29)
      ..quadraticBezierTo(73, 25, 68, 25)
      ..lineTo(40, 25)
      ..lineTo(34, 19)
      ..lineTo(17, 19)
      ..quadraticBezierTo(12, 19, 12, 25);
    canvas.drawPath(folder, p);
    canvas.drawArc(const Rect.fromLTWH(36, 30, 14, 14), -1.2, 2.4, false, p);
    canvas.drawArc(const Rect.fromLTWH(32, 26, 22, 22), -1.2, 2.4, false, p);
    canvas.drawCircle(const Offset(43, 37), 2, p);
  }

  @override
  bool shouldRepaint(covariant _FolderArt oldDelegate) =>
      oldDelegate.color != color;
}

class ScanProgress extends StatelessWidget {
  const ScanProgress({
    super.key,
    required this.status,
    this.operation = 'scan',
    required this.onPause,
    required this.onCancel,
  });
  final Map<String, dynamic> status;
  final String operation;
  final VoidCallback onPause, onCancel;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final total = (status['total'] as num?) ?? 0;
    final done = (status['done'] as num?) ?? 0;
    final scanning = operation == 'scan';
    final title = switch (operation) {
      'merge' => 'Copying files',
      'confirm' => 'Verifying selected copies',
      'mergePlan' => 'Preparing merge preview',
      'compareFiles' => 'Comparing files',
      'compare' => 'Comparing folders',
      'plan' => 'Preparing cleanup review',
      'folderMatches' => 'Finding related folders',
      'clear' => 'Clearing cache',
      _ => 'Scanning your folders',
    };
    final paused = status['paused'] == true;
    final cancelled = status['cancelled'] == true;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                cancelled
                    ? 'Stopping…'
                    : paused
                    ? 'Paused'
                    : title,
                style: t.textTheme.headlineMedium,
              ),
              const SizedBox(height: 12),
              Text(
                '${status['phase'] ?? 'Preparing'}',
                style: t.textTheme.titleMedium,
              ),
              const SizedBox(height: 24),
              LinearProgressIndicator(
                value: total > 0 ? (done / total).clamp(0.0, 1.0) : null,
              ),
              const SizedBox(height: 12),
              Text(total > 0 ? '$done of $total' : 'Working…'),
              const SizedBox(height: 20),
              Text(
                '${status['path'] ?? ''}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.bodyMedium?.copyWith(
                  color: t.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 28,
                runSpacing: 16,
                children: [
                  for (final item in [
                    ('Files', 'files'),
                    ('Bytes indexed', 'bytes'),
                    ('Bytes read', 'read'),
                    ('Skipped', 'skipped'),
                  ])
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${status[item.$2] ?? 0}',
                          style: t.textTheme.titleLarge,
                        ),
                        Text(item.$1, style: t.textTheme.bodySmall),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 24),
              Text('Elapsed: ${((status['elapsed'] as num?) ?? 0) ~/ 1000}s'),
              Text(
                '${(((status['read'] ?? 0) as num) / 1048576 / (((status['elapsed'] ?? 0) as num).clamp(1, double.infinity) / 1000)).toStringAsFixed(1)} MiB/s read',
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                children: [
                  OutlinedButton.icon(
                    onPressed: cancelled ? null : onPause,
                    icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                    label: Text(paused ? 'Resume' : 'Pause'),
                  ),
                  TextButton(
                    onPressed: cancelled ? null : onCancel,
                    child: Text(scanning ? 'Stop scan' : 'Stop'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
