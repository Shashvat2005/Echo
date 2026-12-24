import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'design.dart';
import 'scan_diagnostics.dart';

String folderLabel(String path, {p.Context? paths}) {
  final name = (paths ?? p.context).basename(path);
  return name.isEmpty ? path : name;
}

class ScanHome extends StatefulWidget {
  const ScanHome({
    super.key,
    required this.options,
    required this.onChanged,
    required this.onScan,
    required this.onSave,
    this.recent = const [],
    this.onReuse,
  });
  final Map<String, dynamic> options;
  final ValueChanged<Map<String, dynamic>> onChanged;
  final VoidCallback onScan, onSave;
  final List<Map<String, dynamic>> recent;
  final ValueChanged<Map<String, dynamic>>? onReuse;
  @override
  State<ScanHome> createState() => _ScanHomeState();
}

class _ScanHomeState extends State<ScanHome> {
  bool dragging = false;
  String? dropMessage;
  Map<String, dynamic> get options => widget.options;
  void update(String key, dynamic value) =>
      widget.onChanged({...options, key: value});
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
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 992),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            32,
            MediaQuery.sizeOf(context).height < 650 ? 24 : 38,
            32,
            32,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Find duplicate files',
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  fontSize: 25,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Compare folders and drives on this computer. Scanning leaves every file in place.',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 26),
              DropTarget(
                onDragEntered: (_) => setState(() => dragging = true),
                onDragExited: (_) => setState(() => dragging = false),
                onDragDone: (details) async {
                  final paths = <String>[];
                  var rejected = 0;
                  for (final file in details.files) {
                    if (await FileSystemEntity.isDirectory(file.path)) {
                      paths.add(file.path);
                    } else {
                      rejected++;
                    }
                  }
                  if (!mounted) return;
                  setState(() {
                    dragging = false;
                    dropMessage = rejected > 0
                        ? 'Only folders can be added. $rejected item(s) skipped.'
                        : null;
                  });
                  if (paths.isNotEmpty) {
                    update(
                      'roots',
                      {
                        ...List<String>.from(options['roots'] ?? []),
                        ...paths,
                      }.toList(),
                    );
                  }
                },
                child: AnimatedContainer(
                  duration: EchoDesign.motion(context),
                  curve: Curves.easeOutCubic,
                  padding: EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: roots.isEmpty ? 26 : 12,
                  ),
                  decoration: BoxDecoration(
                    color: dragging
                        ? theme.colorScheme.primaryContainer
                        : theme.colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: dragging
                          ? theme.colorScheme.primary
                          : theme.colorScheme.outlineVariant,
                    ),
                  ),
                  child: Row(
                    children: [
                      CustomPaint(
                        size: Size(
                          roots.isEmpty ? 106 : 70,
                          roots.isEmpty ? 84 : 56,
                        ),
                        painter: _FolderArt(theme.colorScheme),
                      ),
                      const SizedBox(width: 20),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              dragging
                                  ? 'Release to add'
                                  : roots.isEmpty
                                  ? 'Drop folders here'
                                  : 'Add another location',
                              style: theme.textTheme.titleLarge,
                            ),
                            const SizedBox(height: 5),
                            Text(
                              roots.isEmpty
                                  ? 'Select one folder, or compare several at once.'
                                  : "${roots.length} ${roots.length == 1 ? 'location' : 'locations'} selected",
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      if (roots.isEmpty)
                        FilledButton.icon(
                          onPressed: addFolder,
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('Choose folder'),
                        )
                      else
                        OutlinedButton.icon(
                          onPressed: addFolder,
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('Add folder'),
                        ),
                    ],
                  ),
                ),
              ),
              if (dropMessage != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    dropMessage!,
                    style: TextStyle(color: theme.colorScheme.error),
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
                    title: Text(folderLabel(path)),
                    subtitle: Text(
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
                leading: Icon(
                  Icons.tune_rounded,
                  color: theme.colorScheme.primary,
                ),
                title: Text(
                  'Scan settings',
                  style: theme.textTheme.titleMedium,
                ),
                subtitle: Text(
                  '${options['recursive'] == true ? 'Subfolders included' : 'Selected folders only'} · ${options['hidden'] == true ? 'Hidden files included' : 'Hidden files excluded'} · ${options['scope'] == 'across'
                      ? 'Across folders'
                      : options['scope'] == 'within'
                      ? 'Within folders'
                      : 'Compare everywhere'}',
                ),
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
              const SizedBox(height: 10),
              const Divider(),
              const SizedBox(height: 18),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: roots.isEmpty ? null : widget.onScan,
                    icon: const Icon(Icons.search),
                    label: const Text('Start scan'),
                  ),
                  OutlinedButton.icon(
                    onPressed: widget.onSave,
                    icon: const Icon(Icons.bookmark_border),
                    label: const Text('Save settings'),
                  ),
                ],
              ),
              if (widget.recent.isNotEmpty) ...[
                const SizedBox(height: 36),
                Text('Recent scans', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                for (final scan in widget.recent.take(5))
                  Builder(
                    builder: (context) {
                      final opts = scan['options'];
                      final paths = opts is Map
                          ? (opts['roots'] as List? ?? const [])
                          : const [];
                      final stats = scan['stats'];
                      final created = scan['created'];
                      final date = created is num
                          ? DateTime.fromMillisecondsSinceEpoch(
                              created.toInt() * 1000,
                            ).toLocal()
                          : null;
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          Icons.history,
                          color: theme.colorScheme.primary,
                        ),
                        title: Text(
                          paths.isEmpty
                              ? 'Scan'
                              : paths
                                    .map((path) => folderLabel('$path'))
                                    .join(', '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${paths.join(' · ')}${date == null ? '' : ' · ${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}'} · ${scan['state'] ?? ''}${stats is Map && stats['files'] != null ? ' · ${stats['files']} files' : ''}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: widget.onReuse != null && opts is Map
                            ? TextButton(
                                onPressed: () => widget.onReuse!(
                                  Map<String, dynamic>.from(opts),
                                ),
                                child: const Text('Reuse'),
                              )
                            : null,
                      );
                    },
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FolderArt extends CustomPainter {
  _FolderArt(this.colors);
  final ColorScheme colors;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 106, size.height / 84);
    final dark = colors.brightness == Brightness.dark;
    final back = Path()
      ..moveTo(8, 21)
      ..quadraticBezierTo(8, 13, 16, 13)
      ..lineTo(38, 13)
      ..cubicTo(44, 13, 46, 22, 52, 22)
      ..lineTo(87, 22)
      ..quadraticBezierTo(95, 22, 95, 30)
      ..lineTo(95, 68)
      ..lineTo(8, 68)
      ..close();
    canvas.drawPath(
      back,
      Paint()..color = dark ? const Color(0xff42796f) : const Color(0xff9ddbd1),
    );
    for (final (index, x) in [13.0, 18.0].indexed) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, 26.0 + index * 4, 76, 37),
          const Radius.circular(5),
        ),
        Paint()
          ..color = index == 0
              ? const Color(0xfff7fdfb)
              : const Color(0xffc4ecdf),
      );
    }
    final cover = Path()
      ..moveTo(8, 32)
      ..lineTo(25, 32)
      ..cubicTo(32, 32, 35, 38, 42, 38)
      ..lineTo(94, 38)
      ..quadraticBezierTo(101, 38, 100, 45)
      ..lineTo(97, 68)
      ..quadraticBezierTo(96, 75, 88, 75)
      ..lineTo(16, 75)
      ..quadraticBezierTo(8, 75, 7, 68)
      ..lineTo(3, 39)
      ..quadraticBezierTo(2, 32, 8, 32)
      ..close();
    final paint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xff0eaa90), Color(0xff006855)],
      ).createShader(cover.getBounds());
    canvas.drawPath(cover, paint);
    final line = Paint()
      ..color = const Color(0xffd7fff6)
      ..strokeWidth = 2.3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final r in [7.0, 12.0]) {
      canvas.drawArc(
        Rect.fromCircle(center: const Offset(52, 56), radius: r),
        .38,
        5.52,
        false,
        line,
      );
    }
    canvas.drawLine(const Offset(51, 56), const Offset(59, 56), line);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _FolderArt oldDelegate) =>
      oldDelegate.colors != colors;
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
    final scanning = operation == 'scan' || operation == 'scheduled';
    final title = switch (operation) {
      'folderPage' => 'Loading comparison',
      'scheduled' => 'Scheduled scan',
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
    final phase = '${status['phase'] ?? 'Preparing'}';
    final elapsed = ((status['elapsed'] as num?) ?? 0) ~/ 1000;
    final speed = (status['read_per_second'] as num?) ?? 0;
    final duplicateFiles = status['duplicate_files'];
    final redundant = status['redundant'];
    final stage = switch (phase) {
      'Preparing' || 'Reading folders' => 0,
      'Checking index' || 'Checking file samples' || 'Hashing files' => 1,
      'Grouping matches' ||
      'Comparing photographs' ||
      'Sampling video and audio' => 2,
      'Saving index' => 3,
      _ => 0,
    };
    String bytes(num n) => n >= 1073741824
        ? '${(n / 1073741824).toStringAsFixed(1)} GiB'
        : n >= 1048576
        ? '${(n / 1048576).toStringAsFixed(1)} MiB'
        : n >= 1024
        ? '${(n / 1024).toStringAsFixed(1)} KiB'
        : '$n B';
    Widget metric(String label, String value) => SizedBox(
      width: 114,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: t.textTheme.bodyMedium?.copyWith(
              color: t.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Text(value, style: t.textTheme.titleMedium),
        ],
      ),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 872),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              cancelled
                  ? 'Stopping…'
                  : paused
                  ? 'Paused'
                  : title,
              style: t.textTheme.headlineMedium?.copyWith(
                fontSize: 25,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 20),
            if (scanning) ...[
              Row(
                children: [
                  for (final (i, label) in [
                    'Discover',
                    'Check files',
                    'Match',
                    'Save',
                  ].indexed)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 5),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              label,
                              style: t.textTheme.labelLarge?.copyWith(
                                color: i <= stage
                                    ? t.colorScheme.primary
                                    : t.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 6),
                            AnimatedContainer(
                              duration: EchoDesign.motion(context),
                              height: 4,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(3),
                                color: i <= stage
                                    ? t.colorScheme.primary
                                    : t.colorScheme.surfaceContainerHighest,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 24),
            ],
            Text(phase, style: t.textTheme.titleMedium),
            const SizedBox(height: 10),
            if (total > 0)
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: total > 0 ? (done / total).clamp(0.0, 1.0) : 0,
                  minHeight: 6,
                ),
              ),
            const SizedBox(height: 8),
            if (total > 0) Text('$done of $total'),
            if ((status['path'] ?? '').toString().isNotEmpty) ...[
              const SizedBox(height: 20),
              Text('Current location', style: t.textTheme.labelLarge),
              const SizedBox(height: 4),
              SelectableText(
                '${status['path']}',
                style: t.textTheme.bodyMedium?.copyWith(
                  color: t.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 24),
            Wrap(
              spacing: 18,
              runSpacing: 20,
              children: [
                metric(
                  scanning ? 'Files discovered' : 'Files',
                  '${status['files'] ?? 0}',
                ),
                if (scanning) metric('Skipped', '${status['skipped'] ?? 0}'),
                metric('Elapsed', '${elapsed}s'),
                if (phase == 'Reading folders' && status['diagnostics'] != null)
                  metric(
                    'Discovery',
                    "${status['diagnostics']['discovery_files_s']} files/s",
                  )
                else
                  metric('Read speed', '${bytes(speed)}/s'),
                if (scanning)
                  metric(
                    'Duplicate files',
                    duplicateFiles == null ? 'Pending' : '$duplicateFiles',
                  ),
                if (scanning)
                  metric(
                    'Redundant space',
                    redundant is num ? bytes(redundant) : 'Pending',
                  ),
              ],
            ),
            const SizedBox(height: 28),
            Wrap(
              spacing: 12,
              children: [
                if (status['diagnostics']
                    case final Map<String, dynamic> report)
                  CopyDiagnostics(report),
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
    );
  }
}
