import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'compare_pair.dart';

typedef Data = Map<String, dynamic>;

class FolderCompare extends StatefulWidget {
  const FolderCompare({
    super.key,
    required this.run,
    required this.notify,
    this.selectDirectory,
    this.initialLeft,
    this.initialRight,
  });
  final String? initialLeft, initialRight;
  final Future<Data> Function(Data) run;
  final void Function(String) notify;
  final Future<String?> Function()? selectDirectory;
  @override
  State<FolderCompare> createState() => _FolderCompareState();
}

class _FolderCompareState extends State<FolderCompare> {
  late String? left = widget.initialLeft, right = widget.initialRight;
  Data? active;
  bool busy = false, skipConflicts = false;
  int offset = 0;
  String filter = 'All';
  final scroll = ScrollController();

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  bool get planning => active?['token'] != null;
  List<Data> get items => (active?['rows'] as List? ?? []).cast<Data>();

  String category(Data row) {
    if (planning) return row['action'] as String;
    if ((row['left'] ?? '') == '') return 'Destination only';
    return (row['right'] ?? '') == '' ? 'Source only' : 'Shared';
  }

  int count(String kind) {
    final counts = active?['counts'] as Map?;
    if (counts != null) return counts[kind] ?? 0;
    return kind == 'All'
        ? items.length
        : items.where((e) => category(e) == kind).length;
  }

  int get copies => count('Copy') + count('Keep both');

  void reset() {
    active = null;
    filter = 'All';
    offset = 0;
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Future<Data?> request(Data args) async {
    setState(() => busy = true);
    try {
      return await widget.run(args);
    } catch (e) {
      if (mounted) widget.notify(e.toString());
      return null;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> inspect({bool preview = false}) async {
    // A fresh native operation invalidates the previous preview, even on error.
    setState(reset);
    final value = await request({
      'cmd': preview ? 'mergePlan' : 'compare',
      'left': left,
      'right': right,
      if (preview) 'skipConflicts': skipConflicts,
    });
    if (mounted && value != null) setState(() => active = value);
  }

  Future<void> page(String kind, int start) async {
    final id = active?['preview'];
    if (id != null) {
      final value = await request({
        'cmd': 'folderPage',
        'preview': id,
        'offset': start,
        'filter': kind,
      });
      if (!mounted) return;
      if (value == null) {
        setState(reset);
        return;
      }
      active = {...active!, ...value};
    }
    setState(() {
      filter = kind;
      offset = start;
    });
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Future<void> merge() async {
    final token = active?['token'];
    if (token == null || busy || copies == 0) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Copy ${fileCount(copies)}?'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'This includes all planned copies across every page and filter.',
            ),
            const SizedBox(height: 12),
            Text('From\n$left'),
            const SizedBox(height: 12),
            Text('To\n$right'),
            const SizedBox(height: 16),
            Text(
              '${count("Keep both")} renamed · ${count("Skip identical")} identical skipped · ${count("Skip conflict")} conflicts skipped',
            ),
            const SizedBox(height: 8),
            const Text(
              'Originals stay in place. Existing files will not be overwritten.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm merge'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || token != active?['token']) return;
    setState(reset);
    final value = await request({
      'cmd': 'merge',
      'confirmed': true,
      'token': token,
    });
    if (mounted && value != null) {
      widget.notify(
        (value['remaining'] as num? ?? 0) > 0
            ? "Merge stopped · ${value['completed']} completed, ${value['remaining']} remaining."
            : "Merge complete · ${value['completed']} completed, 0 remaining.",
      );
    }
  }

  String fileCount(int n) => n == 1 ? '1 file' : '$n files';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final ready = left != null && right != null && left != right && !busy;
    final compared = active != null && !planning;
    final rows = active?['preview'] != null || filter == 'All'
        ? items
        : items.where((r) => category(r) == filter).toList();
    final categories = planning
        ? ['All', 'Copy', 'Keep both', 'Skip identical', 'Skip conflict']
        : ['All', 'Source only', 'Shared', 'Destination only'];
    final total = count(filter);
    final compare = FilledButton.icon(
      onPressed: ready ? () => inspect() : null,
      icon: const Icon(Icons.compare_arrows),
      label: const Text('Compare'),
    );
    final preview = FilledButton.icon(
      onPressed: ready ? () => inspect(preview: true) : null,
      icon: const Icon(Icons.arrow_forward),
      label: const Text('Preview merge'),
    );
    final pair = ComparePair(
      left: left,
      right: right,
      leftDetail: compared ? fileCount(active!['leftCount']) : null,
      rightDetail: compared ? fileCount(active!['rightCount']) : null,
      pick: widget.selectDirectory ?? () => getDirectoryPath(),
      notify: widget.notify,
      busy: busy,
      changed: (a, b) => setState(() {
        left = a;
        right = b;
        reset();
      }),
    );
    return Column(
      children: [
        Expanded(
          child: CustomScrollView(
            controller: scroll,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                sliver: SliverList.list(
                  children: [
                    Wrap(
                      spacing: 18,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          planning ? 'Merge preview' : 'Compare folders',
                          style: theme.textTheme.headlineMedium,
                        ),
                        if (planning)
                          Text(
                            itemName(left!) == itemName(right!)
                                ? 'Copy from $left to $right'
                                : 'Copy from ${itemName(left!)} to ${itemName(right!)}',
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: comparisonAccent(context),
                            ),
                          ),
                        if (compared)
                          Text(
                            '${(active!['percent'] as num).toStringAsFixed(1)}% overlap · ${active!['kind']}',
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: comparisonAccent(context),
                            ),
                          ),
                      ],
                    ),
                    if (active == null) ...[
                      const SizedBox(height: 6),
                      Text(
                        left != null && left == right
                            ? 'Choose two different folders.'
                            : left == null || right == null
                            ? 'Choose two folders to get started.'
                            : 'Ready to compare files in both folders and their subfolders.',
                      ),
                    ],
                    const SizedBox(height: 14),
                    pair,
                    if (active == null) ...[
                      const SizedBox(height: 18),
                      Wrap(
                        spacing: 12,
                        runSpacing: 6,
                        children: [
                          compare,
                          OutlinedButton.icon(
                            onPressed: ready
                                ? () => inspect(preview: true)
                                : null,
                            icon: const Icon(Icons.arrow_forward),
                            label: const Text('Preview merge'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      const Divider(),
                      const SizedBox(height: 12),
                      const _Hint(
                        Icons.compare_arrows,
                        'Compare contents',
                        'Find matching contents, even when names differ. Both folders stay unchanged.',
                      ),
                      const SizedBox(height: 16),
                      const _Hint(
                        Icons.arrow_forward,
                        'Merge',
                        'Preview copies from source to destination. Identical files are skipped. Nothing is copied until you confirm.',
                      ),
                    ] else ...[
                      if (planning)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Wrap(
                            spacing: 14,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              const Text('When names conflict'),
                              SegmentedButton<bool>(
                                segments: const [
                                  ButtonSegment(
                                    value: false,
                                    label: Text('Rename copy'),
                                  ),
                                  ButtonSegment(
                                    value: true,
                                    label: Text('Skip file'),
                                  ),
                                ],
                                selected: {skipConflicts},
                                onSelectionChanged: busy
                                    ? null
                                    : (selection) {
                                        if (selection.single == skipConflicts) {
                                          return;
                                        }
                                        skipConflicts = selection.single;
                                        inspect(preview: true);
                                      },
                              ),
                            ],
                          ),
                        )
                      else
                        const SizedBox(height: 14),
                      _Filters(
                        counts: {
                          for (final kind in categories) kind: count(kind),
                        },
                        selected: filter,
                        onTap: busy ? null : (kind) => page(kind, 0),
                      ),
                    ],
                  ],
                ),
              ),
              if (active != null) ...[
                PinnedHeaderSliver(
                  child: Container(
                    color: c.surfaceContainerLow,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 8,
                    ),
                    child: DefaultTextStyle(
                      style: theme.textTheme.labelLarge!,
                      child: Row(
                        children: [
                          const Expanded(child: Text('Source')),
                          SizedBox(
                            width: 118,
                            child: Text(
                              planning ? 'Action' : 'Contents',
                              textAlign: TextAlign.center,
                            ),
                          ),
                          const Expanded(child: Text('Destination')),
                        ],
                      ),
                    ),
                  ),
                ),
                if (rows.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        filter != 'All'
                            ? 'No files match this filter.'
                            : planning
                            ? 'There are no source files to copy.'
                            : 'Both folders are empty.',
                      ),
                    ),
                  ),
                SliverList.builder(
                  itemCount: rows.length,
                  itemBuilder: (_, i) {
                    final row = rows[i];
                    return _ComparisonRow(
                      left: row[planning ? 'path' : 'left'] ?? '',
                      right: row[planning ? 'other' : 'right'] ?? '',
                      source: left!,
                      destination: right!,
                      kind: category(row),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
        if (active != null) ...[
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                children: [
                  if (active?['preview'] != null && total > 200)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Previous page',
                          onPressed: busy || offset == 0
                              ? null
                              : () => page(filter, offset - 200),
                          icon: const Icon(Icons.chevron_left),
                        ),
                        Text('${offset + 1}–${offset + rows.length} of $total'),
                        IconButton(
                          tooltip: 'Next page',
                          onPressed: busy || offset + rows.length >= total
                              ? null
                              : () => page(filter, offset + rows.length),
                          icon: const Icon(Icons.chevron_right),
                        ),
                      ],
                    ),
                  if (planning)
                    Text(
                      copies == 0
                          ? 'Nothing to copy'
                          : '${fileCount(copies)} to copy · ${count("All") - copies} skipped',
                    ),
                  TextButton.icon(
                    onPressed: ready ? () => inspect() : null,
                    icon: Icon(planning ? Icons.arrow_back : Icons.refresh),
                    label: Text(planning ? 'Compare folders' : 'Compare again'),
                  ),
                  if (planning)
                    FilledButton(
                      onPressed: busy || copies == 0 ? null : merge,
                      child: const Text('Review and confirm merge'),
                    )
                  else
                    preview,
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.icon, this.title, this.message);
  final IconData icon;
  final String title, message;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, color: comparisonAccent(context)),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            Text(message),
          ],
        ),
      ),
    ],
  );
}

class _Filters extends StatelessWidget {
  const _Filters({
    required this.counts,
    required this.selected,
    required this.onTap,
  });
  final Map<String, int> counts;
  final String selected;
  final ValueChanged<String>? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final accent = comparisonAccent(context);
    Widget tile(String kind) {
      final current = selected == kind;
      final n = counts[kind]!;
      return Semantics(
        selected: current,
        button: true,
        child: Material(
          color: current ? accent.withValues(alpha: .09) : c.surface,
          child: InkWell(
            onTap: onTap == null ? null : () => onTap!(kind),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: current ? accent : c.outlineVariant,
                    width: 2,
                  ),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$n',
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: current ? accent : c.onSurface,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    kind,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: current ? accent : c.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth <
            counts.length * MediaQuery.textScalerOf(context).scale(128)) {
          return Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final entry in counts.entries)
                ChoiceChip(
                  showCheckmark: false,
                  label: Text('${entry.key} (${entry.value})'),
                  selected: entry.key == selected,
                  onSelected: onTap == null ? null : (_) => onTap!(entry.key),
                ),
            ],
          );
        }
        return Row(
          children: [
            for (final kind in counts.keys) Expanded(child: tile(kind)),
          ],
        );
      },
    );
  }
}

class _ComparisonRow extends StatelessWidget {
  static final _separators = p.style == p.Style.windows
      ? RegExp(r'^[\\/]+|[\\/]+$')
      : RegExp(r'^/+|/+$');
  const _ComparisonRow({
    required this.left,
    required this.right,
    required this.kind,
    required this.source,
    required this.destination,
  });
  final String left, right, kind, source, destination;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final (icon, color) = switch (kind) {
      'Copy' => (Icons.arrow_forward, comparisonAccent(context)),
      'Keep both' => (
        Icons.drive_file_rename_outline,
        comparisonAccent(context),
      ),
      'Skip conflict' => (Icons.block, c.error),
      'Skip identical' => (Icons.check_circle_outline, c.onSurfaceVariant),
      'Source only' => (Icons.west, comparisonAccent(context)),
      'Destination only' => (Icons.east, comparisonAccent(context)),
      _ => (Icons.link, c.primary),
    };
    Widget cell(String file, String root) {
      if (file.isEmpty) {
        return Expanded(
          child: Text(
            'No match',
            style: theme.textTheme.bodySmall?.copyWith(
              color: c.onSurfaceVariant,
            ),
          ),
        );
      }
      final name = itemName(file);
      final parent = file.substring(0, file.length - name.length);
      final relative = parent.startsWith(root)
          ? parent.substring(root.length)
          : parent;
      final folder = relative.replaceAll(_separators, '');
      final icon = switch (name.split('.').last.toLowerCase()) {
        'jpg' || 'jpeg' || 'png' || 'heic' || 'webp' => Icons.image_outlined,
        'mp4' || 'mov' || 'mkv' => Icons.movie_outlined,
        'mp3' || 'wav' || 'flac' => Icons.music_note,
        'pdf' => Icons.picture_as_pdf_outlined,
        _ => Icons.description_outlined,
      };
      return Expanded(
        child: Tooltip(
          message: file,
          child: Row(
            children: [
              Icon(icon, size: 19, color: c.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(name, style: theme.textTheme.bodyMedium),
                    if (folder.isNotEmpty)
                      Text(
                        folder,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Copy full path',
                icon: const Icon(Icons.content_copy, size: 15),
                onPressed: () async {
                  try {
                    await Clipboard.setData(ClipboardData(text: file));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Path copied.')),
                      );
                    }
                  } on PlatformException {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Could not copy path.')),
                      );
                    }
                  }
                },
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.outlineVariant)),
      ),
      child: Row(
        children: [
          cell(left, source),
          SizedBox(
            width: 118,
            child: Column(
              children: [
                Icon(icon, size: 17, color: color),
                Text(
                  kind,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelMedium?.copyWith(color: color),
                ),
              ],
            ),
          ),
          cell(right, destination),
        ],
      ),
    );
  }
}
