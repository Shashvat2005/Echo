import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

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
  Data? result, plan;
  bool busy = false, skipConflicts = false;
  int offset = 0;
  String filter = 'All';
  Future<void> choose(bool isLeft) async {
    final path = await (widget.selectDirectory?.call() ?? getDirectoryPath());
    if (!mounted || path == null) return;
    setState(() {
      if (isLeft) {
        left = path;
      } else {
        right = path;
      }
      result = null;
      plan = null;
      filter = 'All';
    });
  }

  Future<Data?> request(Data args) async {
    setState(() => busy = true);
    try {
      return await widget.run(args);
    } catch (e) {
      widget.notify(e.toString());
      return null;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Data args(String cmd) => {'cmd': cmd, 'left': left, 'right': right};
  Future<void> compare() async {
    final value = await request(args('compare'));
    if (mounted && value != null) {
      setState(() {
        result = value;
        plan = null;
        filter = 'All';
        offset = 0;
      });
    }
  }

  Future<void> preview() async {
    final value = await request({
      ...args('mergePlan'),
      'skipConflicts': skipConflicts,
    });
    if (mounted && value != null) {
      setState(() {
        result = null;
        plan = value;
        filter = 'All';
        offset = 0;
      });
    }
  }

  Future<void> page(String nextFilter, int nextOffset) async {
    final active = plan ?? result;
    if (active?['preview'] == null) {
      setState(() => filter = nextFilter);
      return;
    }
    final value = await request({
      'cmd': 'folderPage',
      'preview': active!['preview'],
      'offset': nextOffset,
      'filter': nextFilter,
    });
    if (mounted && value != null) {
      setState(() {
        if (plan != null) {
          plan = {...plan!, ...value};
        } else {
          result = {...result!, ...value};
        }
        filter = nextFilter;
        offset = nextOffset;
      });
    }
  }

  Future<void> merge() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Merge these folders?'),
        content: Text(
          skipConflicts
              ? 'Originals stay in place. Duplicate contents and name conflicts are skipped.'
              : 'Originals stay in place. Duplicate contents are skipped and name conflicts are renamed.',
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
    if (confirmed != true || !mounted) return;
    final value = await request({
      'cmd': 'merge',
      'confirmed': true,
      'token': plan!['token'],
    });
    if (mounted && value != null) {
      widget.notify(
        (value['remaining'] as num? ?? 0) > 0
            ? "Merge stopped · ${value['completed']} completed, ${value['remaining']} remaining."
            : "Merge complete · ${value['completed']} completed, 0 remaining.",
      );
      setState(() => plan = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final allRows =
        ((plan != null ? plan!['rows'] : result?['rows']) as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
    final categories = plan != null
        ? ['All', 'Copy', 'Keep both', 'Skip identical', 'Skip conflict']
        : ['All', 'Shared', 'Source only', 'Destination only'];
    String category(Data row) => plan != null
        ? '${row['action']}'
        : ((row['left'] ?? '').toString().isNotEmpty &&
                  (row['right'] ?? '').toString().isNotEmpty
              ? 'Shared'
              : (row['left'] ?? '').toString().isNotEmpty
              ? 'Source only'
              : 'Destination only');
    final rows = allRows
        .where(
          (row) =>
              (plan ?? result)?['preview'] != null ||
              filter == 'All' ||
              category(row) == filter,
        )
        .toList();
    final active = plan ?? result;
    final counts = active?['counts'] as Map?;
    final canMerge =
        plan != null &&
        (counts != null
            ? ((counts['Copy'] as num? ?? 0) +
                      (counts['Keep both'] as num? ?? 0) >
                  0)
            : allRows.any(
                (r) => r['action'] == 'Copy' || r['action'] == 'Keep both',
              ));
    final filteredCount =
        (counts?[filter] ??
                (filter == 'All' ? (active?['count'] ?? rows.length) : 0))
            as int;
    Widget folder(String title, String? path, bool isLeft) => Expanded(
      child: OutlinedButton.icon(
        onPressed: busy ? null : () => choose(isLeft),
        style: OutlinedButton.styleFrom(
          alignment: Alignment.centerLeft,
          backgroundColor: c.surfaceContainerLow,
        ),
        icon: Icon(
          isLeft ? Icons.folder_open_outlined : Icons.drive_file_move_outline,
          size: 22,
        ),
        label: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.labelLarge?.copyWith(color: c.primary),
              ),
              const SizedBox(height: 3),
              Text(
                path ?? 'Choose folder',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ),
        ),
      ),
    );
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
          sliver: SliverList.list(
            children: [
              Text('Compare folders', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 16),
              Row(
                children: [
                  folder('Source', left, true),
                  IconButton(
                    tooltip: 'Swap source and destination',
                    onPressed: busy
                        ? null
                        : () => setState(() {
                            final old = left;
                            left = right;
                            right = old;
                            result = null;
                            plan = null;
                            filter = 'All';
                          }),
                    icon: const Icon(Icons.swap_horiz),
                  ),
                  folder('Destination', right, false),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                children: [
                  FilledButton.icon(
                    onPressed: left == null || right == null || busy
                        ? null
                        : compare,
                    icon: const Icon(Icons.compare_arrows),
                    label: const Text('Compare'),
                  ),
                  OutlinedButton(
                    onPressed: left == null || right == null || busy
                        ? null
                        : preview,
                    child: const Text('Preview merge'),
                  ),
                  SizedBox(
                    width: 210,
                    child: CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text('Skip name conflicts'),
                      value: skipConflicts,
                      onChanged: busy
                          ? null
                          : (v) => setState(() {
                              skipConflicts = v ?? false;
                              plan = null;
                              offset = 0;
                              filter = 'All';
                            }),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Divider(),
              if (plan != null) ...[
                const SizedBox(height: 12),
                Text('Merge preview', style: theme.textTheme.titleLarge),
                Text(
                  skipConflicts
                      ? 'Originals stay in place. Duplicate contents and name conflicts are skipped.'
                      : 'Originals stay in place. Duplicate contents are skipped and conflicts are renamed.',
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton(
                    onPressed: busy || !canMerge ? null : merge,
                    child: const Text('Review and confirm merge'),
                  ),
                ),
              ] else if (result != null) ...[
                const SizedBox(height: 12),
                Text(
                  '${result!['shared']} shared · ${result!['leftCount']} source · ${result!['rightCount']} destination',
                  style: theme.textTheme.titleMedium,
                ),
                Text(
                  '${(result!['percent'] as num).toStringAsFixed(1)}% overlap · ${result!['kind']}',
                ),
              ],
              if (result != null || plan != null) ...[
                const SizedBox(height: 8),
                DropdownButton<String>(
                  value: categories.contains(filter) ? filter : 'All',
                  onChanged: busy ? null : (v) => page(v ?? 'All', 0),
                  items: categories
                      .map(
                        (c) => DropdownMenuItem(
                          value: c,
                          child: Text(
                            '$c (${counts?[c] ?? (c == 'All' ? allRows.length : allRows.where((row) => category(row) == c).length)})',
                          ),
                        ),
                      )
                      .toList(),
                ),
                if (active?['preview'] != null && filteredCount > 200)
                  Row(
                    children: [
                      TextButton(
                        onPressed: busy || offset == 0
                            ? null
                            : () =>
                                  page(filter, (offset - 200).clamp(0, offset)),
                        child: const Text('Previous'),
                      ),
                      Text(
                        'Showing ${offset + (rows.isEmpty ? 0 : 1)}–${offset + rows.length} of ${counts?[filter] ?? active?['count'] ?? rows.length}',
                      ),
                      TextButton(
                        onPressed: busy || offset + rows.length >= filteredCount
                            ? null
                            : () => page(filter, offset + rows.length),
                        child: const Text('Next'),
                      ),
                    ],
                  ),
                Container(
                  color: c.surfaceContainerLow,
                  padding: const EdgeInsets.symmetric(
                    vertical: 9,
                    horizontal: 12,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Source',
                          style: theme.textTheme.labelLarge,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          'Destination',
                          style: theme.textTheme.labelLarge,
                        ),
                      ),
                      SizedBox(
                        width: 128,
                        child: Text(
                          plan == null ? 'Contents' : 'Action',
                          style: theme.textTheme.labelLarge,
                        ),
                      ),
                    ],
                  ),
                ),
                if (rows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      filter != 'All'
                          ? 'No files match this filter.'
                          : plan == null
                          ? 'Both folders are empty.'
                          : 'There are no source files to copy.',
                    ),
                  ),
              ] else
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 30),
                  child: Center(
                    child: Text(
                      left == null || right == null
                          ? 'Choose two folders to get started.'
                          : 'Compare all subfolders or preview a copy from source to destination.',
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (result != null || plan != null)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            sliver: SliverList.builder(
              itemCount: rows.length,
              itemBuilder: (context, i) {
                final row = rows[i];
                final kind = category(row);
                final matched = kind == 'Shared' || kind == 'Skip identical';
                final color = matched
                    ? c.onSurfaceVariant
                    : kind == 'Skip conflict'
                    ? c.error
                    : c.primary;
                Widget path(String key) => Expanded(
                  child: row[key] == null || row[key] == ''
                      ? Text('Absent', style: theme.textTheme.bodySmall)
                      : SelectableText(
                          row[key],
                          style: theme.textTheme.bodyMedium,
                        ),
                );
                return Container(
                  padding: const EdgeInsets.symmetric(
                    vertical: 10,
                    horizontal: 12,
                  ),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: c.outlineVariant)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      path(plan == null ? 'left' : 'path'),
                      const SizedBox(width: 14),
                      path(plan == null ? 'right' : 'other'),
                      SizedBox(
                        width: 128,
                        child: Text(
                          kind,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: color,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}
