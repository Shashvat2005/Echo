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
  bool busy = false;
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
      });
    }
  }

  Future<void> preview() async {
    final value = await request(args('mergePlan'));
    if (mounted && value != null) {
      setState(() {
        plan = value;
        filter = 'All';
      });
    }
  }

  Future<void> merge() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Merge these folders?'),
        content: const Text(
          'Originals stay in place. Duplicate contents are skipped and name conflicts are renamed.',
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
    final allRows =
        ((plan != null ? plan!['rows'] : result?['rows']) as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
    final categories = plan != null
        ? ['All', 'Copy', 'Keep both', 'Skip identical']
        : ['All', 'Shared', 'Unique'];
    String category(Data row) => plan != null
        ? '${row['action']}'
        : ((row['left'] ?? '').toString().isNotEmpty &&
                  (row['right'] ?? '').toString().isNotEmpty
              ? 'Shared'
              : 'Unique');
    final rows = allRows
        .where((row) => filter == 'All' || category(row) == filter)
        .toList();
    Widget folder(String title, String? path, bool isLeft) => Expanded(
      child: OutlinedButton.icon(
        onPressed: busy ? null : () => choose(isLeft),
        icon: const Icon(Icons.folder_open_outlined),
        label: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title),
              Text(
                path ?? 'Choose folder',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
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
              const SizedBox(height: 8),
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
              if (left != null)
                SelectableText(
                  'Source: $left',
                  style: theme.textTheme.bodySmall,
                ),
              if (right != null)
                SelectableText(
                  'Destination: $right',
                  style: theme.textTheme.bodySmall,
                ),
              const SizedBox(height: 8),
              Wrap(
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
                ],
              ),
              if (plan != null) ...[
                const SizedBox(height: 12),
                Text('Merge preview', style: theme.textTheme.titleLarge),
                const Text(
                  'Originals stay in place. Duplicate contents are skipped and conflicts are renamed.',
                ),
                FilledButton(
                  onPressed: busy ? null : merge,
                  child: const Text('Review and confirm merge'),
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
                  onChanged: (v) => setState(() => filter = v ?? 'All'),
                  items: categories
                      .map(
                        (c) => DropdownMenuItem(
                          value: c,
                          child: Text(
                            '$c (${c == 'All' ? allRows.length : allRows.where((row) => category(row) == c).length})',
                          ),
                        ),
                      )
                      .toList(),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Text('Source', style: theme.textTheme.labelLarge),
                    ),
                    Expanded(
                      child: Text(
                        'Destination',
                        style: theme.textTheme.labelLarge,
                      ),
                    ),
                  ],
                ),
                const Divider(),
              ] else
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 30),
                  child: Center(
                    child: Text('Choose two folders to get started.'),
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
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: SelectableText(
                          '${row[plan != null ? 'path' : 'left'] ?? ''}',
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SelectableText(
                              '${row[plan != null ? 'other' : 'right'] ?? ''}',
                            ),
                            if (plan != null)
                              Text(
                                '${row['action'] ?? ''}',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                          ],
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
