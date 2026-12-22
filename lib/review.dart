import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'engine.dart';
import 'reports.dart';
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
  List<Data> groups = [];
  final picked = <int, Data>{};
  final reasons = <int, String>{};
  Data? focus;
  Timer? search;
  bool loading = true, exporting = false;
  double panel = 255;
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
      });
      if (!mounted || serial != requestId) return;
      setState(() {
        groups = (v[mode == 'Files' ? 'groups' : 'rows'] as List).cast<Data>();
        focus = mode == 'Files' && groups.isNotEmpty
            ? files(groups.first).first
            : null;
      });
      if (scroll.hasClients) scroll.jumpTo(0);
    } catch (e) {
      if (mounted) {
        widget.notify('$e');
        setState(() => groups = []);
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
    if (rule == 'Preferred folder') {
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

  void apply(Selection choice) {
    setState(() {
      for (final group in groups) {
        final members = files(group);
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
            picked[key] = f;
            reasons[key] = "Selected · keep ${p.basename(keep['path'])} ($why)";
          }
        }
      }
    });
  }

  void toggle(Data group, Data f) {
    final int key = f['id'];
    if (locked(f, widget.protected)) {
      widget.notify('Protected copies stay in place.');
      return;
    }
    if (!picked.containsKey(key) &&
        files(
          group,
        ).every((m) => m['id'] == key || picked.containsKey(m['id']))) {
      widget.notify('Keep one file in every group.');
      return;
    }
    setState(() {
      focus = f;
      for (final m in files(group)) {
        reasons.remove(m['id']);
      }
      if (picked.remove(key) == null) picked[key] = f;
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
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Move ${rows.length} files to $bin?'),
          content: SizedBox(
            width: 640,
            height: 350,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Echo will recheck both files and skip pairs that changed. Review each path and the copy that will stay.',
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: ListView.separated(
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const Divider(),
                    itemBuilder: (_, i) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: SelectableText(
                        "Move   ${rows[i]['path']}\nKeep    ${rows[i]['other']}",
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
      widget.notify(
        "${v['completed']} moved · ${v['remaining']} remaining. See History for details.",
      );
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
          style: TextStyle(fontWeight: FontWeight.w600, color: c.primary),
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
          child: ListTile(
            selected: focus?['id'] == f['id'],
            selectedTileColor: c.secondaryContainer.withValues(alpha: .55),
            leading: Checkbox(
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
            subtitle: Text(
              p.dirname(f['path']),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: locked(f, widget.protected)
                ? const Icon(Icons.lock_outline)
                : null,
            onTap: () => setState(() => focus = f),
          ),
        );
      },
    );
  }

  Widget distribution() => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      Text(
        "${space(widget.summary['stats']['bytes'])} indexed",
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 8),
      Text(
        "${widget.summary['stats']['hits']} cached hashes reused · ${space(widget.summary['stats']['read'])} read for hashing",
      ),
      const SizedBox(height: 20),
      for (final t in widget.summary['types']) ...[
        Text(
          "${t['category']}   ·   ${space(t['bytes'])}   ·   ${t['count']} files   ·   ${t['copies']} in duplicate groups",
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value:
              t['bytes'] /
              (widget.summary['stats']['bytes'] == 0
                  ? 1
                  : widget.summary['stats']['bytes']),
          borderRadius: BorderRadius.circular(4),
          minHeight: 8,
        ),
        const SizedBox(height: 22),
      ],
    ],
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
                      "${summary['groups']} duplicate groups",
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(
                      "${stats['files']} files   ·   ${space(summary['redundant'])} redundant   ·   ${stats['skipped']} skipped",
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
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
                  child: Text(exporting ? 'Exporting…' : 'Export ▾'),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              for (final label in tabs)
                TextButton(
                  onPressed: () {
                    search?.cancel();
                    ++requestId;
                    setState(() {
                      mode = label;
                      loading = false;
                    });
                    if (label != 'Storage') fetch();
                  },
                  child: Text(
                    label,
                    style: TextStyle(
                      fontWeight: mode == label
                          ? FontWeight.bold
                          : FontWeight.normal,
                      decoration: mode == label
                          ? TextDecoration.underline
                          : null,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (isFiles)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 16, 12),
            child: Row(
              children: [
                SizedBox(
                  width: 145,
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
              ? const Center(child: CircularProgressIndicator())
              : groups.isEmpty
              ? Center(
                  child: Text(
                    mode == 'Photos'
                        ? 'No similar photographs found.'
                        : 'No matches on this page.',
                  ),
                )
              : isFiles
              ? LayoutBuilder(
                  builder: (ctx, size) {
                    final width = panel.clamp(
                      210.0,
                      (size.maxWidth * .47).clamp(210, 460),
                    );
                    return Row(
                      children: [
                        Expanded(child: matches()),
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
                          child: focus == null ? null : inspector(focus!),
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
                      return ListTile(
                        title: Text(
                          "${pair['category']}  ·  ${pair['distance']} of 256 bits differ",
                        ),
                        subtitle: SelectableText(
                          "${pair['ms1'] / 1000} s  ·  ${pair['a']}\n${pair['ms2'] / 1000} s  ·  ${pair['b']}",
                        ),
                      );
                    }
                    return mode == 'Skipped'
                        ? ListTile(
                            title: SelectableText(pair['path']),
                            subtitle: Text(pair['message']),
                          )
                        : PhotoPair(
                            key: ValueKey(pair['b']['id']),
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
                      child: Text('Select page ▾'),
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
                      'Suggestions use direct, indexed files. Compare trees to include subfolders.',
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
          key: () => searchFocus.requestFocus(),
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
  });
  final Engine engine;
  final Data file;
  final TransformationController? controller;
  @override
  State<FilePreview> createState() => _FilePreviewState();
}

class _FilePreviewState extends State<FilePreview> {
  late final Future<Data> preview = widget.engine.call({
    'cmd': 'preview',
    'id': widget.file['id'],
  });
  @override
  Widget build(BuildContext context) => FutureBuilder<Data>(
    future: preview,
    builder: (_, snap) {
      final value = snap.data;
      Widget content;
      if (snap.hasError) {
        content = const Center(child: Text('Preview unavailable'));
      } else if (value == null) {
        content = const Center(child: CircularProgressIndicator());
      } else if (value['image'] != null) {
        content = InteractiveViewer(
          transformationController: widget.controller,
          child: Image.memory(
            base64Decode(value['image']),
            fit: BoxFit.contain,
          ),
        );
      } else if (value['text'] != null) {
        content = SingleChildScrollView(
          child: SelectableText(
            value['text'],
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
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
          SizedBox(height: 177, child: content),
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

class PhotoPair extends StatefulWidget {
  const PhotoPair({super.key, required this.pair, required this.engine});
  final Data pair;
  final Engine engine;
  @override
  State<PhotoPair> createState() => _PhotoPairState();
}

class _PhotoPairState extends State<PhotoPair> {
  final zoom = TransformationController();
  int pixels(Data file) => file['width'] * file['height'];
  String recommendation(Data f) {
    final Data other =
        widget.pair[f['id'] == widget.pair['a']['id'] ? 'b' : 'a'];
    if (pixels(f) > pixels(other)) return 'More pixels · inspect for detail';
    if (pixels(f) < pixels(other)) return 'Lower resolution';
    return 'Equal resolution';
  }

  @override
  void dispose() {
    zoom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      children: [
        Text("${widget.pair['distance']} of 64 fingerprint bits differ"),
        Row(
          children: [
            for (final f in [widget.pair['a'], widget.pair['b']])
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    children: [
                      FilePreview(
                        engine: widget.engine,
                        file: f,
                        controller: zoom,
                      ),
                      Text(
                        "${f['width']} × ${f['height']}  ·  ${space(f['size'])}",
                      ),
                      Text(
                        recommendation(f),
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      SelectableText(f['path']),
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
