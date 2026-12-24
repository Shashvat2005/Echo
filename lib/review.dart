import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'engine.dart';
import 'design.dart';
import 'reports.dart';
import 'scan_diagnostics.dart';
import 'selection.dart';

String when(int ms) => DateTime.fromMillisecondsSinceEpoch(
  ms,
).toLocal().toString().substring(0, 16);
String space(num n) {
  var size = n.toDouble();
  int i = 0;
  while (size >= 1024 && i < 5) {
    size /= 1024;
    i++;
  }
  return '${size.toStringAsFixed(i == 0 ? 0 : 1)} ${['B', 'KiB', 'MiB', 'GiB', 'TiB', 'PiB'][i]}';
}

String get bin => Platform.isWindows ? 'Recycle Bin' : 'Trash';
List<Data> files(Data group) => (group['files'] as List).cast<Data>();

class Review extends StatefulWidget {
  const Review({
    super.key,
    required this.summary,
    required this.engine,
    required this.run,
    required this.notify,
    required this.onFinished,
    required this.compareFolders,
    required this.protected,
    required this.presets,
    required this.savePresets,
  });
  final Data summary;
  final Engine engine;
  final Future<Data> Function(Data) run;
  final ValueChanged<String> notify;
  final VoidCallback onFinished;
  final ValueChanged<Data> compareFolders;
  final List<String> protected;
  final Data presets;
  final ValueChanged<Data> savePresets;
  @override
  State<Review> createState() => _ReviewState();
}

class _ReviewState extends State<Review> {
  String category = '', sort = 'Redundant', term = '', mode = 'Files';
  int offset = 0, requestId = 0;
  String folderMode = 'Quick suggestions';
  List<Data> groups = [];
  final picked = <int, Data>{};
  final reasons = <int, String>{};
  Data? focus;
  Timer? search;
  bool loading = true, exporting = false;
  double panel = 288;
  String? failure;
  final fileKeys = <int, GlobalKey>{};
  final listFocus = FocusNode(debugLabel: 'Duplicate rows');
  final searchFocus = FocusNode();
  final searchBox = TextEditingController();
  final scroll = ScrollController();
  int get id => widget.summary['id'];
  @override
  void initState() {
    super.initState();
    fetch();
  }

  @override
  void dispose() {
    search?.cancel();
    listFocus.dispose();
    searchFocus.dispose();
    searchBox.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> fetch({int start = 0}) async {
    final serial = ++requestId;
    setState(() {
      offset = start;
      loading = true;
      failure = null;
    });
    try {
      final dispatch = mode == 'Folders' ? widget.run : widget.engine.call;
      final v = await dispatch({
        'cmd': mode == 'Files'
            ? 'groups'
            : mode == 'Photos'
            ? 'similar'
            : mode == 'Media'
            ? 'media'
            : mode == 'Folders'
            ? 'folderMatches'
            : 'issues',
        'id': id,
        'offset': offset,
        'category': category,
        'sort': sort,
        'term': term,
        if (mode == 'Folders') ...{
          'exhaustive': folderMode != 'Quick suggestions',
          'recursive': folderMode == 'Include subfolders',
        },
      });
      if (!mounted || serial != requestId) return;
      setState(() {
        fileKeys.clear();
        groups = (v[mode == 'Files' ? 'groups' : 'rows'] as List).cast<Data>();
        focus = mode == 'Files' && groups.isNotEmpty
            ? files(groups.first).first
            : null;
      });
      if (scroll.hasClients) scroll.jumpTo(0);
    } catch (e) {
      if (mounted && serial == requestId) {
        setState(() {
          groups = [];
          failure = e.toString();
          focus = null;
        });
      }
    } finally {
      if (mounted && serial == requestId) setState(() => loading = false);
    }
  }

  Future<void> export(String format) async {
    final loc = await getSaveLocation(suggestedName: 'Echo-$id.$format');
    if (!mounted || loc == null) return;
    setState(() => exporting = true);
    try {
      await writeReport(File(loc.path), format, widget.engine.export(id));
      widget.notify('Saved ${loc.path}');
    } catch (e) {
      widget.notify('Could not create report. Choose a new filename. $e');
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  Future<void> auto(String rule) async {
    if (rule == 'custom') {
      final chosen = await customSelection(
        context,
        widget.presets.keys.toList(),
      );
      if (chosen == null || !mounted) return;
      if (chosen.$1.isNotEmpty) {
        widget.savePresets({...widget.presets, chosen.$1: chosen.$2.toJson()});
      }
      apply(chosen.$2);
      return;
    }
    if (rule.startsWith('preset/')) {
      apply(Selection.fromJson(widget.presets[rule.substring(7)]));
      return;
    }
    String preference = '';
    if (rule == 'Preferred folder' || rule == 'Preferred drive') {
      preference = await getDirectoryPath() ?? '';
      if (preference.isEmpty) return;
    }
    if (rule == 'Preferred extension' && mounted) {
      preference =
          await showDialog<String>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Keep this extension'),
              content: TextField(
                autofocus: true,
                decoration: const InputDecoration(hintText: 'jpg'),
                onSubmitted: (v) => Navigator.pop(ctx, v),
              ),
            ),
          ) ??
          '';
      if (preference.trim().isEmpty) return;
    }
    if (mounted) apply(Selection(rule, preference: preference));
  }

  Future<void> apply(Selection choice) async {
    final serial = requestId;
    if (choice.rule == 'Preferred drive') {
      try {
        final disk = await widget.engine.call({
          'cmd': 'volume',
          'path': choice.preference,
        });
        if (!mounted || serial != requestId) return;
        choice = Selection.fromJson({
          ...choice.toJson(),
          'preference': disk['volume'],
        });
      } catch (e) {
        widget.notify(
          'Reconnect the preferred drive and choose a folder again. $e',
        );
        return;
      }
    }
    var skipped = 0;
    setState(() {
      for (final group in groups) {
        final members = files(group);
        if (members.length != group['copies']) {
          skipped++;
          continue;
        }
        final keep = choice.keep(members, widget.protected);
        final why = choice.eligible(keep, widget.protected)
            ? choice.rule
            : 'protected or outside selection';
        for (final f in members) {
          final int key = f['id'];
          picked.remove(key);
          if (!choice.eligible(f, widget.protected)) {
            reasons[key] = locked(f, widget.protected)
                ? 'Protected copy'
                : 'Outside selection';
          } else if (key == keep['id']) {
            reasons[key] = 'Keep · $why';
          } else {
            picked[key] = {...f, 'group': group['id']};
            reasons[key] = "Selected · keep ${p.basename(keep['path'])} ($why)";
          }
        }
      }
    });
    if (skipped > 0) {
      widget.notify(
        'Skipped $skipped groups with more than 100 copies. Review those groups manually.',
      );
    }
  }

  void toggle(Data group, Data f) {
    final int key = f['id'];
    if (locked(f, widget.protected)) {
      widget.notify('Protected copies stay in place.');
      return;
    }
    final count = group['id'] == null
        ? files(group).where((m) => picked.containsKey(m['id'])).length
        : picked.values.where((m) => m['group'] == group['id']).length;
    if (!picked.containsKey(key) && count + 1 >= group['copies']) {
      widget.notify('Keep one file in every group.');
      return;
    }
    setState(() {
      focus = f;
      for (final m in files(group)) {
        reasons.remove(m['id']);
      }
      if (picked.remove(key) == null) {
        picked[key] = {...f, 'group': group['id']};
      }
    });
  }

  Future<void> review() async {
    try {
      final plan = await widget.run({
        'cmd': 'plan',
        'id': id,
        'selected': picked.keys.toList(),
      });
      if (!mounted) return;
      final rows = plan['rows'] as List;
      final estimate = picked.values.fold<int>(
        0,
        (n, f) => n + (f['allocated'] as int),
      );
      final survivors = rows.map((r) => r['other']).toSet().length;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            "Move ${rows.length} ${rows.length == 1 ? 'file' : 'files'} to $bin?",
          ),
          content: SizedBox(
            width: 610,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '$survivors independent ${survivors == 1 ? "copy" : "copies"} to keep   ·   Up to ${space(estimate)} selected',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  'Echo checks both files byte for byte before each move. Changed files stay in place. Space may remain in use while files are in $bin.',
                ),
                const SizedBox(height: 18),
                const Divider(),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const Divider(),
                    itemBuilder: (_, i) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Column(
                        children: [
                          for (final moving in [true, false])
                            Container(
                              padding: const EdgeInsets.symmetric(
                                vertical: 9,
                                horizontal: 10,
                              ),
                              color: moving
                                  ? Theme.of(ctx).colorScheme.errorContainer
                                  : Theme.of(ctx).colorScheme.primaryContainer,
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: SelectableText(
                                      rows[i][moving ? 'path' : 'other'],
                                      style: Theme.of(ctx).textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w500,
                                          ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Destination(
                                    moving ? bin : 'Keep',
                                    moving: moving,
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.onError,
              ),
              child: Text('Move to $bin'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final v = await widget.run({
        'cmd': 'confirm',
        'token': plan['token'],
        'confirmed': true,
      });
      if (!mounted) return;
      if (v['remaining'] > 0) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Some files stayed in place'),
            content: Text(
              "${v['completed']} moved · ${v['remaining']} remaining. Check Cleanup & merges in History for attempted moves. Reconnect missing drives and scan again before retrying.",
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
            ],
          ),
        );
      } else {
        widget.notify(
          "${v['completed']} moved to $bin. Restore from $bin if needed.",
        );
      }
      if (mounted) widget.onFinished();
    } catch (e) {
      widget.notify('$e');
    }
  }

  Future<void> fileAction(String cmd, Data f) async {
    try {
      if (cmd == 'copy') {
        await Clipboard.setData(ClipboardData(text: f['path']));
        widget.notify('Path copied');
        return;
      }
      await const MethodChannel('echo/files').invokeMethod(cmd, f['path']);
    } catch (e) {
      widget.notify('$e');
    }
  }

  List<PopupMenuEntry<String>> actions(Data f) => [
    const PopupMenuItem(value: 'reveal', child: Text('Show in folder')),
    if (Platform.isMacOS)
      const PopupMenuItem(value: 'preview', child: Text('Quick Look')),
    if (['Images', 'Music', 'Documents', 'Videos'].contains(f['category']))
      const PopupMenuItem(value: 'open', child: Text('Open file')),
    const PopupMenuItem(value: 'copy', child: Text('Copy path')),
  ];
  Widget inspector(Data f) {
    final c = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        FilePreview(key: ValueKey(f['id']), engine: widget.engine, file: f),
        const SizedBox(height: 18),
        SelectableText(
          p.basename(f['path']),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        SelectableText(
          f['path'],
          style: TextStyle(color: c.onSurfaceVariant, fontSize: 12),
        ),
        const SizedBox(height: 18),
        const Divider(),
        const SizedBox(height: 12),
        Text("${f['category']}  ·  ${space(f['size'])}"),
        Text("Modified ${when(f['modified'])}"),
        Text("Allocated ${space(f['allocated'])}"),
        if (f['width'] != null) Text("${f['width']} × ${f['height']}"),
        const SizedBox(height: 16),
        Text(
          reasons[f['id']] ??
              (locked(f, widget.protected)
                  ? 'Protected copy'
                  : picked.containsKey(f['id'])
                  ? 'Selected manually'
                  : 'Keep this copy'),
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: picked.containsKey(f['id']) ? c.error : c.primary,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          children: [
            for (final (cmd, icon, tip) in [
              ('reveal', Icons.folder_open, 'Reveal in folder'),
              ('copy', Icons.content_copy, 'Copy path'),
              if (Platform.isMacOS)
                ('preview', Icons.visibility_outlined, 'Quick Look'),
            ])
              IconButton(
                tooltip: tip,
                onPressed: () => fileAction(cmd, f),
                icon: Icon(icon),
              ),
            PopupMenuButton<String>(
              itemBuilder: (_) => actions(f),
              onSelected: (cmd) => fileAction(cmd, f),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> changeMembers(Data group, bool back) async {
    final old = files(group);
    final serial = ++requestId;
    try {
      final result = await widget.engine.call({
        'cmd': 'members',
        'id': id,
        'group': group['id'],
        'anchor': (back ? old.first : old.last)['id'],
        'back': back,
      });
      if (!mounted || serial != requestId) return;
      setState(() {
        group['files'] = result['files'];
        group['memberOffset'] =
            (group['memberOffset'] ?? 0) +
            (back ? -files(group).length : old.length);
        focus = files(group).first;
      });
    } catch (e) {
      widget.notify('$e');
    }
  }

  Widget matches() {
    final c = Theme.of(context).colorScheme;
    final flat = <({Data group, Data? file})>[
      for (final g in groups) ...[
        (group: g, file: null),
        for (final f in files(g)) (group: g, file: f),
      ],
    ];
    return ListView.builder(
      controller: scroll,
      itemCount: flat.length,
      itemBuilder: (context, i) {
        final g = flat[i].group;
        final f = flat[i].file;
        if (f == null) {
          final int start = g['memberOffset'] ?? 0;
          final end = start + files(g).length;
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: c.surfaceContainerLow,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    "${g['copies']} copies   ·   ${space(g['size'])} each",
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
                if (g['copies'] > files(g).length) ...[
                  IconButton(
                    tooltip: 'Previous copies',
                    onPressed: start == 0 ? null : () => changeMembers(g, true),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text('${start + 1}–$end'),
                  IconButton(
                    tooltip: 'More copies',
                    onPressed: end == g['copies']
                        ? null
                        : () => changeMembers(g, false),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ],
            ),
          );
        }
        final selected = picked.containsKey(f['id']);
        final protected = locked(f, widget.protected);
        return GestureDetector(
          onSecondaryTapUp: (d) async {
            final a = await showMenu<String>(
              context: context,
              position: RelativeRect.fromLTRB(
                d.globalPosition.dx,
                d.globalPosition.dy,
                0,
                0,
              ),
              items: actions(f),
            );
            if (a != null) fileAction(a, f);
          },
          key: fileKeys.putIfAbsent(f['id'], GlobalKey.new),
          child: ListTile(
            shape: const RoundedRectangleBorder(),
            textColor: c.onSurface,
            selectedColor: c.onSurface,
            selected: focus?['id'] == f['id'],
            tileColor: selected ? c.errorContainer.withValues(alpha: .4) : null,
            selectedTileColor: selected
                ? c.errorContainer
                : c.secondaryContainer,
            minVerticalPadding: 8,
            leading: Checkbox(
              semanticLabel: 'Move ${f['path']} to $bin',
              activeColor: c.error,
              checkColor: c.onError,
              value: selected,
              onChanged: locked(f, widget.protected)
                  ? null
                  : (_) => toggle(g, f),
            ),
            title: Text(
              p.basename(f['path']),
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            ),
            subtitle: Tooltip(
              message: f['path'],
              child: Text(
                p.dirname(f['path']),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontSize: 13,
                  color: c.onSurfaceVariant,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            trailing: Destination(
              protected
                  ? 'Protected'
                  : selected
                  ? bin
                  : 'Keep',
              moving: selected,
              locked: protected,
            ),
            onTap: () {
              listFocus.requestFocus();
              setState(() => focus = f);
            },
          ),
        );
      },
    );
  }

  void switchMode(String label, {String? type}) {
    search?.cancel();
    ++requestId;
    setState(() {
      mode = label;
      loading = false;
      failure = null;
      if (type != null) {
        category = type;
        term = '';
        searchBox.clear();
      }
    });
    if (label != 'Storage') fetch();
  }

  Widget distribution() {
    final stats = widget.summary['stats'];
    final t = Theme.of(context);
    final total = stats['bytes'] as int;
    final types = (widget.summary['types'] as List).cast<Data>();
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('${space(total)} indexed', style: t.textTheme.headlineSmall),
        const SizedBox(height: 6),
        Text(
          "${stats['hits']} cached hashes reused · ${space(stats['read'])} read for hashing",
          style: t.textTheme.bodySmall,
        ),
        const SizedBox(height: 24),
        if (types.isEmpty)
          const EmptyView(
            Icons.folder_open,
            'No indexed files',
            'Check your scan filters and any skipped locations.',
          ),
        for (final part in types) ...[
          ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 6,
              vertical: 4,
            ),
            leading: Icon(
              categoryIcon(part['category']),
              color: t.colorScheme.primary,
            ),
            title: Row(
              children: [
                Expanded(
                  child: Text(part['category'], style: t.textTheme.titleMedium),
                ),
                Text(space(part['bytes']), style: t.textTheme.labelLarge),
              ],
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: total == 0 ? 0 : part['bytes'] / total,
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(4),
                ),
                const SizedBox(height: 6),
                Text(
                  "${part['count']} files · ${part['copies']} in duplicate groups",
                ),
              ],
            ),
            trailing: part['copies'] == 0
                ? null
                : const Icon(Icons.chevron_right_rounded),
            onTap: part['copies'] == 0
                ? null
                : () => switchMode('Files', type: part['category']),
          ),
          const Divider(),
        ],
      ],
    );
  }

  Widget empty() {
    if (failure != null) {
      return EmptyView(
        Icons.warning_amber_rounded,
        'Could not load this view',
        failure!,
        action: OutlinedButton(
          onPressed: () => fetch(start: offset),
          child: const Text('Try again'),
        ),
      );
    }
    if (offset > 0) {
      return EmptyView(
        Icons.last_page,
        'End of results',
        'Go back to see the previous page.',
        action: TextButton(
          onPressed: () =>
              fetch(start: offset - (mode == 'Skipped' ? 100 : 30)),
          child: const Text('Go back'),
        ),
      );
    }
    if (mode == 'Files' && (term.isNotEmpty || category.isNotEmpty)) {
      return EmptyView(
        Icons.search_off,
        'No matching paths',
        'Try a different file type or name.',
        action: TextButton(
          onPressed: () => switchMode('Files', type: ''),
          child: const Text('Clear filters'),
        ),
      );
    }
    final skipped = widget.summary['stats']['skipped'] ?? 0;
    if (widget.summary['stats']['files'] == 0) {
      return EmptyView(
        Icons.folder_open_outlined,
        'No files indexed',
        skipped > 0
            ? 'Check Skipped for inaccessible paths.'
            : 'The folders may be empty or excluded by your filters.',
      );
    }
    return EmptyView(
      Icons.check_circle_outline,
      switch (mode) {
        'Photos' => 'No similar photographs found',
        'Folders' => 'No matching folders suggested',
        'Media' => 'No similar media found',
        'Skipped' => 'No skipped files',
        _ => 'No exact duplicates found',
      },
      skipped > 0
          ? 'Review Skipped for any files Echo could not read.'
          : mode == 'Folders'
          ? 'Use Compare for a full check of two folder trees.'
          : 'You can start a new scan with different folders or settings.',
    );
  }

  void step(int delta) {
    if (mode != 'Files' || loading || groups.isEmpty || searchFocus.hasFocus) {
      return;
    }
    final all = groups.expand(files).toList();
    final i = (all.indexWhere((f) => f['id'] == focus?['id']) + delta).clamp(
      0,
      all.length - 1,
    );
    final next = all[i];
    setState(() => focus = next);
    final target = fileKeys[next['id']]?.currentContext;
    if (target != null) {
      Scrollable.ensureVisible(
        target,
        alignmentPolicy: delta > 0
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    } else if (scroll.hasClients) {
      scroll.jumpTo(
        (scroll.offset + delta * 84).clamp(
          0.0,
          scroll.position.maxScrollExtent,
        ),
      );
    }
  }

  Widget keyboardList() => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.arrowDown): () => step(1),
      const SingleActivator(LogicalKeyboardKey.arrowUp): () => step(-1),
      const SingleActivator(LogicalKeyboardKey.space): () {
        if (focus == null || loading) return;
        for (final group in groups) {
          if (files(group).any((f) => f['id'] == focus!['id'])) {
            toggle(group, focus!);
            break;
          }
        }
      },
    },
    child: Focus(focusNode: listFocus, autofocus: true, child: matches()),
  );

  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;
    final stats = summary['stats'];
    final limit = mode == 'Skipped' ? 100 : 30;
    final allocated = picked.values.fold<int>(
      0,
      (n, f) => n + (f['allocated'] as int),
    );
    final tabs = [
      'Files',
      'Storage',
      'Folders',
      if (summary['options']['images'] == true) 'Photos',
      if (summary['options']['media'] == true) 'Media',
      if (stats['skipped'] > 0) 'Skipped',
    ];
    final isFiles = mode == 'Files';
    final content = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "${summary['groups']} duplicate ${summary['groups'] == 1 ? 'group' : 'groups'}",
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    Text(
                      "${stats['files']} files   ·   ${space(summary['redundant'])} redundant   ·   ${stats['skipped']} skipped",
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (!isFiles && picked.isNotEmpty)
                TextButton.icon(
                  onPressed: () => switchMode('Files'),
                  icon: const Icon(Icons.checklist),
                  label: Text(
                    '${picked.length} selected · ${space(allocated)}',
                  ),
                ),
              if (stats['diagnostics'] case final Map<String, dynamic> report)
                CopyDiagnostics(report, compact: true),
              PopupMenuButton<String>(
                enabled: !exporting,
                tooltip: 'Export all groups',
                onSelected: export,
                itemBuilder: (_) => [
                  for (final f in ['csv', 'json', 'html'])
                    PopupMenuItem(
                      value: f,
                      child: Text('Export ${f.toUpperCase()}'),
                    ),
                ],
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.ios_share_rounded, size: 16),
                      const SizedBox(width: 6),
                      Text(exporting ? 'Exporting…' : 'Export'),
                      const Icon(Icons.expand_more_rounded, size: 16),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Row(
            children: [
              Flexible(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: [
                      for (final label in tabs)
                        ButtonSegment(value: label, label: Text(label)),
                    ],
                    selected: {mode},
                    onSelectionChanged: (s) => switchMode(s.single),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (mode == 'Folders')
          Container(
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.fromLTRB(18, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  label: 'Folder comparison mode',
                  child: DropdownButton<String>(
                    value: folderMode,
                    onChanged: (value) {
                      if (value == null || value == folderMode) return;
                      setState(() => folderMode = value);
                      fetch();
                    },
                    items: [
                      for (final option in [
                        'Quick suggestions',
                        'All folder pairs',
                        'Include subfolders',
                      ])
                        DropdownMenuItem(value: option, child: Text(option)),
                    ],
                  ),
                ),
                Text(switch (folderMode) {
                  'All folder pairs' =>
                    'Every pair sharing indexed files directly in each folder. Large scans can take longer.',
                  'Include subfolders' =>
                    'Every pair sharing indexed files across both trees. Ancestor and descendant pairs are skipped.',
                  _ =>
                    'Nearby matches among files directly in each folder. Choose All folder pairs for a full list.',
                }),
              ],
            ),
          ),
        if (isFiles)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 16, 12),
            child: Row(
              children: [
                SizedBox(
                  width: 140,
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: category,
                    onChanged: (v) {
                      category = v!;
                      fetch();
                    },
                    items: [
                      for (final name in [
                        '',
                        'Images',
                        'Videos',
                        'Music',
                        'Documents',
                        'Archives',
                        'Other',
                      ])
                        DropdownMenuItem(
                          value: name,
                          child: Text(name.isEmpty ? 'All files' : name),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: TextField(
                    controller: searchBox,
                    focusNode: searchFocus,
                    decoration: const InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search, size: 18),
                      hintText: 'Search paths',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (s) {
                      term = s;
                      search?.cancel();
                      search = Timer(const Duration(milliseconds: 250), () {
                        if (mode == 'Files') fetch();
                      });
                    },
                  ),
                ),
                const SizedBox(width: 16),
                DropdownButton<String>(
                  value: sort,
                  onChanged: (v) {
                    sort = v!;
                    fetch();
                  },
                  items: [
                    for (final name in ['Redundant', 'Size', 'Copies', 'Name'])
                      DropdownMenuItem(value: name, child: Text(name)),
                  ],
                ),
              ],
            ),
          ),
        const Divider(),
        Expanded(
          child: mode == 'Storage'
              ? distribution()
              : loading
              ? const Align(
                  alignment: Alignment.topCenter,
                  child: LinearProgressIndicator(),
                )
              : groups.isEmpty
              ? empty()
              : isFiles
              ? LayoutBuilder(
                  builder: (ctx, size) {
                    final width = panel.clamp(
                      210.0,
                      (size.maxWidth * .47).clamp(210, 460),
                    );
                    return Row(
                      children: [
                        Expanded(child: keyboardList()),
                        MouseRegion(
                          cursor: SystemMouseCursors.resizeColumn,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onHorizontalDragUpdate: (d) => setState(
                              () =>
                                  panel = (width - d.delta.dx).clamp(210, 460),
                            ),
                            child: const VerticalDivider(width: 9),
                          ),
                        ),
                        SizedBox(
                          width: width.toDouble(),
                          child: ColoredBox(
                            color: Theme.of(
                              context,
                            ).colorScheme.surfaceContainerLow,
                            child: focus == null
                                ? const SizedBox()
                                : inspector(focus!),
                          ),
                        ),
                      ],
                    );
                  },
                )
              : ListView.builder(
                  itemCount: groups.length,
                  itemBuilder: (_, i) {
                    final pair = groups[i];
                    if (mode == 'Folders') {
                      return ListTile(
                        leading: const Icon(Icons.folder_copy_outlined),
                        title: Text(
                          "${pair['kind']}   ·   ${pair['percent'].toStringAsFixed(1)}%   ·   ${pair['shared']} shared",
                        ),
                        subtitle: Text("${pair['left']}\n${pair['right']}"),
                        trailing: TextButton(
                          onPressed: () => widget.compareFolders(pair),
                          child: const Text("Compare tree"),
                        ),
                      );
                    }
                    if (mode == 'Media') {
                      return MediaPair(pair: pair, engine: widget.engine);
                    }
                    return mode == 'Skipped'
                        ? ListTile(
                            title: SelectableText(pair['path']),
                            subtitle: Text(pair['message']),
                          )
                        : PhotoPair(
                            key: ValueKey((pair['a']['id'], pair['b']['id'])),
                            pair: pair,
                            engine: widget.engine,
                          );
                  },
                ),
        ),
        if (mode != 'Storage') ...[
          const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Previous page',
                  onPressed: offset == 0 || loading
                      ? null
                      : () => fetch(start: offset - limit),
                  icon: const Icon(Icons.chevron_left),
                ),
                Text('Page ${offset ~/ limit + 1}'),
                IconButton(
                  tooltip: 'Next page',
                  onPressed: groups.length < limit || loading
                      ? null
                      : () => fetch(start: offset + limit),
                  icon: const Icon(Icons.chevron_right),
                ),
                if (isFiles) ...[
                  PopupMenuButton<String>(
                    enabled: !loading && groups.isNotEmpty,
                    onSelected: auto,
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'custom',
                        child: Text('Custom selection…'),
                      ),
                      for (final name in widget.presets.keys)
                        PopupMenuItem(value: 'preset/$name', child: Text(name)),
                      const PopupMenuDivider(),
                      for (final rule in rules)
                        PopupMenuItem(value: rule, child: Text('Keep $rule')),
                    ],
                    child: const Padding(
                      padding: EdgeInsets.all(8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('Select page'),
                          Icon(Icons.expand_more_rounded, size: 16),
                        ],
                      ),
                    ),
                  ),
                  if (picked.isNotEmpty)
                    IconButton(
                      tooltip: 'Clear selection',
                      onPressed: () => setState(() {
                        picked.clear();
                        reasons.clear();
                      }),
                      icon: const Icon(Icons.clear),
                    ),
                  Expanded(
                    child: Tooltip(
                      message:
                          'Allocated bytes are an upper estimate. Shared blocks, clones and Trash can reduce or delay recovery.',
                      child: Text(
                        '${picked.length} selected · ≤ ${space(allocated)}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  FilledButton(
                    onPressed: picked.isEmpty || exporting ? null : review,
                    child: const Text('Review…'),
                  ),
                ] else if (mode == 'Folders')
                  const Expanded(
                    child: Text(
                      'Use Compare for a fresh check before merging.',
                    ),
                  )
                else if (mode == 'Photos' || mode == 'Media')
                  const Expanded(
                    child: Text('Similar media only. No automatic cleanup.'),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
    return CallbackShortcuts(
      bindings: {
        for (final key in [
          const SingleActivator(LogicalKeyboardKey.keyF, meta: true),
          const SingleActivator(LogicalKeyboardKey.keyF, control: true),
        ])
          key: () {
            if (isFiles) searchFocus.requestFocus();
          },
      },
      child: Focus(autofocus: true, child: content),
    );
  }
}

class FilePreview extends StatefulWidget {
  const FilePreview({
    super.key,
    required this.engine,
    required this.file,
    this.controller,
    this.height = 177,
    this.source,
  });
  final Engine engine;
  final Data file;
  final TransformationController? controller;
  final double height;
  final Future<Data>? source;
  @override
  State<FilePreview> createState() => _FilePreviewState();
}

class _FilePreviewState extends State<FilePreview> {
  late final Future<Data> preview =
      widget.source ??
      widget.engine.call({'cmd': 'preview', 'id': widget.file['id']});
  @override
  Widget build(BuildContext context) => FutureBuilder<Data>(
    future: preview,
    builder: (_, snap) {
      final value = snap.data;
      Widget content;
      if (snap.hasError) {
        content = Center(
          child: Text(
            ['Videos', 'Music'].contains(widget.file['category'])
                ? 'Media preview unavailable. Check FFmpeg and the drive.'
                : 'Preview unavailable. Check the drive or rescan changed files.',
            textAlign: TextAlign.center,
          ),
        );
      } else if (value == null) {
        content = const Center(child: CircularProgressIndicator());
      } else if (value['image'] != null) {
        content = InteractiveViewer(
          transformationController: widget.controller,
          child: Image.memory(
            base64Decode(value['image']),
            fit: BoxFit.contain,
            width: double.infinity,
            height: double.infinity,
          ),
        );
      } else if (value['text'] != null) {
        content = SingleChildScrollView(
          child: SelectableText(
            value['text'],
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          ),
        );
      } else {
        content = Icon(
          Icons.insert_drive_file_outlined,
          size: 68,
          color: Theme.of(context).colorScheme.primary,
        );
      }
      final exif = (value?['exif'] as List? ?? []).cast<String>();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (value?['sampleRate'] == null)
            Container(
              height: widget.controller == null && value?['image'] == null
                  ? 110
                  : widget.height,
              padding: value?['text'] != null
                  ? const EdgeInsets.all(12)
                  : EdgeInsets.zero,
              color: value?['text'] != null
                  ? Theme.of(context).colorScheme.surface
                  : null,
              child: content,
            ),
          if (value?['seconds'] != null)
            Text(
              "${(value!['seconds'] as num).toStringAsFixed(1)} s  ·  ${value['width'] == null ? "${value['sampleRate']} Hz" : "${value['width']} × ${value['height']}"}",
              style: Theme.of(context).textTheme.labelLarge,
            ),
          if (widget.controller != null &&
              value?['nearBlack'] is num &&
              value?['nearWhite'] is num)
            Tooltip(
              message:
                  'Share of preview pixels close to black or white. Lighting, borders and intentional edits can affect both.',
              child: Text(
                "Near black ${(value!['nearBlack'] as num).toStringAsFixed(1)}%  ·  Near white ${(value['nearWhite'] as num).toStringAsFixed(1)}%",
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (exif.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: SelectableText(
                exif.join('\n'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      );
    },
  );
}

String photoAdvice(int resolution, int contrast) {
  if (resolution * contrast < 0) {
    return resolution > 0
        ? 'More pixels · softer edges'
        : 'Fewer pixels · stronger edges';
  }
  if (resolution > 0) return 'Inspect first · higher resolution';
  if (resolution < 0) return 'Lower resolution';
  if (contrast > 0) return 'Inspect first · stronger edges';
  if (contrast < 0) return 'Softer edges';
  return 'Comparable detail · check both';
}

class PhotoPair extends StatefulWidget {
  const PhotoPair({super.key, required this.pair, required this.engine});
  final Data pair;
  final Engine engine;
  @override
  State<PhotoPair> createState() => _PhotoPairState();
}

class _PhotoPairState extends State<PhotoPair> {
  final zoom = TransformationController();
  void scale(double delta) {
    final next = (zoom.value.getMaxScaleOnAxis() + delta).clamp(1.0, 2.5);
    zoom.value = Matrix4.diagonal3Values(next, next, 1);
  }

  late final previews = <int, Future<Data>>{
    for (final f in [widget.pair['a'], widget.pair['b']])
      f['id']: widget.engine.call({'cmd': 'preview', 'id': f['id']}),
  };
  late final metrics = Future.wait(previews.values);
  Widget recommendation(Data f) => FutureBuilder<List<Data>>(
    future: metrics,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Text('Check the files before comparing quality.');
      }
      if (!snapshot.hasData) return const Text('Comparing detail…');
      final first = f['id'] == widget.pair['a']['id'];
      final other = widget.pair[first ? 'b' : 'a'] as Data;
      final files = snapshot.data!;
      final num? here = files[first ? 0 : 1]['edges'],
          there = files[first ? 1 : 0]['edges'];
      final pixels = (f['width'] * f['height'] as int).compareTo(
        other['width'] * other['height'] as int,
      );
      final contrast = here == null || there == null
          ? 0
          : here > there * 1.15 + 1
          ? 1
          : there > here * 1.15 + 1
          ? -1
          : 0;
      final label = photoAdvice(pixels, contrast);
      return Tooltip(
        message:
            'Compare at the same zoom. Sharpening and noise can also increase edge contrast. Echo cannot identify the original from pixels alone.',
        child: Text(label, style: Theme.of(context).textTheme.labelLarge),
      );
    },
  );

  @override
  void dispose() {
    zoom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
    child: Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                "${widget.pair['distance']} of 64 fingerprint bits differ",
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ),
            const Text('Linked zoom'),
            IconButton(
              tooltip: 'Zoom both out',
              onPressed: () => scale(-.5),
              icon: const Icon(Icons.remove),
            ),
            IconButton(
              tooltip: 'Zoom both in',
              onPressed: () => scale(.5),
              icon: const Icon(Icons.add),
            ),
            TextButton(
              onPressed: () => zoom.value = Matrix4.identity(),
              child: const Text('Reset'),
            ),
          ],
        ),
        Row(
          children: [
            for (final f in [widget.pair['a'], widget.pair['b']])
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.basename(f['path']),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      FilePreview(
                        engine: widget.engine,
                        file: f,
                        controller: zoom,
                        source: previews[f['id']],
                        height: (MediaQuery.sizeOf(context).height * .43).clamp(
                          210,
                          540,
                        ),
                      ),
                      Text(
                        "${f['width']} × ${f['height']}  ·  ${space(f['size'])}",
                      ),
                      recommendation(f),
                      SelectableText(
                        f['path'],
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const Divider(),
      ],
    ),
  );
}

IconData categoryIcon(String category) => switch (category) {
  'Images' => Icons.image_outlined,
  'Music' => Icons.music_note_outlined,
  'Videos' => Icons.movie_outlined,
  'Archives' => Icons.inventory_2_outlined,
  'Documents' => Icons.description_outlined,
  _ => Icons.insert_drive_file_outlined,
};

class MediaPair extends StatelessWidget {
  const MediaPair({super.key, required this.pair, required this.engine});
  final Data pair;
  final Engine engine;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          "${pair['category']}   ·   ${pair['distance']} of 256 fingerprint bits differ",
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (field, id, duration) in [
              ('a', 'firstId', 'ms1'),
              ('b', 'secondId', 'ms2'),
            ])
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.basename(pair[field]),
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 8),
                      if (pair[id] != null && pair['category'] == 'Videos')
                        FilePreview(
                          key: ValueKey(pair[id]),
                          engine: engine,
                          file: {'id': pair[id], 'category': pair['category']},
                        )
                      else
                        Text('${pair[duration] / 1000} s'),
                      SelectableText(
                        pair[field],
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        const Divider(),
      ],
    ),
  );
}
