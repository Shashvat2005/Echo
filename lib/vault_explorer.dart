import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'engine.dart';
import 'review.dart' show space, when;

/// A read-only project inventory. Selection and actions are owned by the caller.
class VaultExplorer extends StatefulWidget {
  const VaultExplorer({
    super.key,
    required this.projects,
    required this.selected,
    required this.onSelection,
    required this.onPreview,
    required this.onReveal,
  });
  final List<Data> projects;
  final Set<String> selected;
  final ValueChanged<Set<String>> onSelection;
  final ValueChanged<Data> onPreview;
  final ValueChanged<String> onReveal;
  @override
  State<VaultExplorer> createState() => _VaultExplorerState();
}

class _VaultExplorerState extends State<VaultExplorer> {
  String query = '',
      sort = 'Savings',
      framework = 'All frameworks',
      drive = 'All drives';
  final Set<String> expanded = {};
  int focus = 0;
  String filter = 'All projects';
  String primary(Data p) {
    final all = strings(p['technologies']);
    return [
      'Flutter',
      'Next.js',
      'React',
      'Spring Boot',
      'Android',
      'Python',
      'Rust',
      'Go',
      'Unity',
      'Swift',
      'CMake',
      'Node.js',
    ].firstWhere(all.contains, orElse: () => all.firstOrNull ?? 'Unknown');
  }

  IconData symbol(Data p) => switch (primary(p)) {
    'Flutter' => Icons.flutter_dash,
    'Python' => Icons.data_object,
    'Unity' => Icons.view_in_ar_outlined,
    'Android' => Icons.android,
    'Rust' || 'CMake' => Icons.memory,
    'Go' || 'Spring Boot' => Icons.dns_outlined,
    'Next.js' || 'React' => Icons.web_outlined,
    _ => Icons.code,
  };
  bool inactiveProject(Data p) =>
      number(p, 'modified') > 0 &&
      DateTime.now()
              .difference(
                DateTime.fromMillisecondsSinceEpoch(number(p, 'modified')),
              )
              .inDays >=
          180;
  bool matches(Data p) => switch (filter) {
    'Inactive 180+ days' => inactiveProject(p),
    'Over 100 MiB' => number(p, 'size') >= 104857600,
    'Over 1 GiB' => number(p, 'size') >= 1073741824,
    'With exclusions' => number(p, 'excluded') > 0,
    _ => true,
  };
  String shortPath(String path) {
    if (path.length < 41) return path;
    return '…${path.substring(path.length - 37)}';
  }

  Widget choice(
    String current,
    List<String> values,
    ValueChanged<String> change,
  ) => PopupMenuButton<String>(
    tooltip: current,
    onSelected: change,
    initialValue: current,
    itemBuilder: (_) => [
      for (final v in values)
        CheckedPopupMenuItem(value: v, checked: v == current, child: Text(v)),
    ],
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(current, style: Theme.of(context).textTheme.labelLarge),
          const Icon(Icons.arrow_drop_down, size: 17),
        ],
      ),
    ),
  );

  final ScrollController scroll = ScrollController();

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  String path(Data p) => p['path'] as String? ?? '';
  int number(Data p, String key) => (p[key] as num?)?.toInt() ?? 0;
  List<String> strings(dynamic value) =>
      value is List ? value.map((e) => e.toString()).toList() : [];
  String tech(Data p) => strings(p['technologies']).join(', ');
  bool related(String a, String b) {
    final separator = a.contains('\\') ? '\\' : '/';
    return a == b || b.startsWith(a.endsWith(separator) ? a : '$a$separator');
  }

  void toggle(Data p, bool value) {
    final next = Set<String>.of(widget.selected);
    final target = path(p);
    if (value) {
      next.removeWhere(
        (other) => related(target, other) || related(other, target),
      );
      next.add(target);
    } else {
      next.remove(target);
    }
    widget.onSelection(next);
  }

  void inspect(Data p) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(p['name']?.toString() ?? path(p)),
      content: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SelectableText(path(p)),
              const SizedBox(height: 8),
              Text(
                [
                  tech(p),
                  ...strings(p['versions']),
                  if (p['git']?.isNotEmpty == true) p['git'],
                  if (p['confidence'] != null)
                    "${p['confidence']} detection confidence",
                ].join(' · '),
              ),
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  minHeight: 8,
                  value: number(p, 'size') == 0
                      ? 0
                      : (number(p, 'size') - number(p, 'excluded')) /
                            number(p, 'size'),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                '${space(number(p, 'size'))} total · ${space(number(p, 'excluded'))} estimated artifacts',
              ),
              const SizedBox(height: 12),
              Text('Breakdown', style: Theme.of(context).textTheme.titleSmall),
              ...((p['breakdown'] is Map)
                  ? (p['breakdown'] as Map).entries.map(
                      (e) => Text('${e.key}: ${space((e.value as num?) ?? 0)}'),
                    )
                  : <Widget>[]),
              if (strings(p['warnings']).isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('Warnings', style: Theme.of(context).textTheme.titleSmall),
                ...strings(p['warnings']).map((e) => Text('• $e')),
              ],
              if (p['artifacts'] is List &&
                  (p['artifacts'] as List).isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Classified artifacts',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                ...(p['artifacts'] as List).whereType<Map>().map(
                  (a) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text('${a['path']}'),
                    subtitle: Text('${a['reason']} · ${a['confidence']}'),
                    trailing: Text(space((a['size'] as num?) ?? 0)),
                  ),
                ),
              ],
              if (strings(p['commands']).isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('Commands', style: Theme.of(context).textTheme.titleSmall),
                ...strings(p['commands']).map(
                  (c) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: SelectableText(c),
                    trailing: IconButton(
                      tooltip: 'Copy command',
                      icon: const Icon(Icons.copy),
                      onPressed: () =>
                          Clipboard.setData(ClipboardData(text: c)),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        TextButton(
          onPressed: () {
            Navigator.pop(context);
            widget.onReveal(path(p));
          },
          child: const Text('Reveal'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.pop(context);
            widget.onPreview(p);
          },
          child: const Text('Preview'),
        ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final themes = <String>{
      for (final p in widget.projects) ...strings(p['technologies']),
    }.toList()..sort();
    final drives = <String>{
      for (final p in widget.projects)
        if (p['drive'] != null) p['drive'].toString(),
    }.toList()..sort();
    final filtered = widget.projects
        .where(
          (p) =>
              matches(p) &&
              ('${p['name']} ${path(p)} ${tech(p)} ${p['drive']}'
                  .toLowerCase()
                  .contains(query.toLowerCase())) &&
              (framework == 'All frameworks' ||
                  strings(p['technologies']).contains(framework)) &&
              (drive == 'All drives' || p['drive'] == drive),
        )
        .toList();
    filtered.sort((a, b) {
      switch (sort) {
        case 'Savings':
          final saving = number(b, 'excluded').compareTo(number(a, 'excluded'));
          return saving != 0
              ? saving
              : number(b, 'size').compareTo(number(a, 'size'));
        case 'Name':
          return (a['name'] ?? '').toString().compareTo(
            (b['name'] ?? '').toString(),
          );
        case 'Modified':
          return number(b, 'modified').compareTo(number(a, 'modified'));
        case 'Drive':
          return (a['drive'] ?? '').toString().compareTo(
            (b['drive'] ?? '').toString(),
          );
        default:
          return number(b, 'size').compareTo(number(a, 'size'));
      }
    });
    final byPath = {for (final p in filtered) path(p): p};
    final children = <String, List<Data>>{};
    final roots = <Data>[];
    for (final p in filtered) {
      final parent = p['parent']?.toString();
      if (parent != null && byPath.containsKey(parent) && parent != path(p)) {
        (children[parent] ??= []).add(p);
      } else {
        roots.add(p);
      }
    }
    final rows = <(Data, int)>[];
    void add(Data p, int depth, Set<String> seen) {
      if (!seen.add(path(p))) return;
      rows.add((p, depth));
      if (expanded.contains(path(p))) {
        for (final child in children[path(p)] ?? <Data>[]) {
          add(child, depth + 1, Set.of(seen));
        }
      }
    }

    for (final p in roots) {
      add(p, 0, {});
    }
    final top = widget.projects.where((p) => p['parent'] == null).toList();
    final total = top.fold<int>(0, (n, p) => n + number(p, 'size'));
    final estimate = top.fold<int>(0, (n, p) => n + number(p, 'excluded'));
    final inactive = widget.projects.where(inactiveProject).length;
    final dist = <String, int>{};
    for (final p in widget.projects) {
      dist.update(primary(p), (n) => n + 1, ifAbsent: () => 1);
    }
    final t = Theme.of(context);
    final c = t.colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 1070;
    final allSelected =
        rows.isNotEmpty &&
        rows.every((r) => widget.selected.any((s) => related(s, path(r.$1))));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 20,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${widget.projects.length} projects',
                    style: t.textTheme.titleLarge,
                  ),
                  Text('${space(total)} total', style: t.textTheme.titleSmall),
                  Text(
                    '${space(estimate)} estimated exclusions',
                    style: t.textTheme.titleSmall?.copyWith(color: c.primary),
                  ),
                  Text(
                    '$inactive inactive 180+ days',
                    style: t.textTheme.bodySmall,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                dist.entries
                    .map((e) => '${e.key}  ${e.value}')
                    .join('     ·     '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.bodySmall,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 0, 12),
          child: Wrap(
            spacing: 5,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: wide ? 210 : 174,
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search projects',
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => query = v),
                ),
              ),
              choice(framework, [
                'All frameworks',
                ...themes,
              ], (v) => setState(() => framework = v)),
              choice(drive, [
                'All drives',
                ...drives,
              ], (v) => setState(() => drive = v)),
              choice(filter, [
                'All projects',
                'Inactive 180+ days',
                'Over 100 MiB',
                'Over 1 GiB',
                'With exclusions',
              ], (v) => setState(() => filter = v)),
              choice(sort, [
                'Size',
                'Savings',
                'Name',
                'Modified',
                'Drive',
              ], (v) => setState(() => sort = v)),
            ],
          ),
        ),
        ColoredBox(
          color: c.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.only(left: 8, right: 56),
            child: DefaultTextStyle.merge(
              style: t.textTheme.labelMedium,
              child: Row(
                children: [
                  Tooltip(
                    message: 'Select visible projects',
                    child: Checkbox(
                      value: allSelected,
                      onChanged: rows.isEmpty
                          ? null
                          : (v) {
                              final next = Set<String>.of(widget.selected);
                              for (final row in rows) {
                                final p = path(row.$1);
                                if (v == true) {
                                  if (!next.any(
                                    (s) => related(s, p) || related(p, s),
                                  )) {
                                    next.add(p);
                                  }
                                } else {
                                  next.removeWhere((s) => related(p, s));
                                }
                              }
                              widget.onSelection(next);
                            },
                    ),
                  ),
                  const SizedBox(width: 32),
                  const Expanded(flex: 4, child: Text('Project')),
                  const Expanded(flex: 2, child: Text('Framework')),
                  const SizedBox(width: 86, child: Text('Size')),
                  const SizedBox(
                    width: 88,
                    child: Tooltip(
                      message:
                          'Estimated space from high-confidence exclusions, before ZIP compression',
                      child: Text('Excludable'),
                    ),
                  ),
                  if (wide) const SizedBox(width: 100, child: Text('Modified')),
                ],
              ),
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: rows.isEmpty
              ? const Center(child: Text('No projects match these filters.'))
              : Focus(
                  autofocus: true,
                  onKeyEvent: (node, event) {
                    if (event is! KeyDownEvent) return KeyEventResult.ignored;
                    if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
                        event.logicalKey == LogicalKeyboardKey.arrowUp) {
                      setState(
                        () => focus =
                            (focus +
                                    (event.logicalKey ==
                                            LogicalKeyboardKey.arrowDown
                                        ? 1
                                        : -1))
                                .clamp(0, rows.length - 1),
                      );
                      if (scroll.hasClients) {
                        final top = focus * 56.0;
                        final bottom = top + 56.0;
                        final position = scroll.position;
                        if (top < position.pixels) {
                          scroll.jumpTo(top);
                        } else if (bottom >
                            position.pixels + position.viewportDimension) {
                          scroll.jumpTo(
                            (bottom - position.viewportDimension).clamp(
                              0.0,
                              position.maxScrollExtent,
                            ),
                          );
                        }
                      }
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.space) {
                      final p = rows[focus.clamp(0, rows.length - 1)].$1;
                      toggle(p, !widget.selected.contains(path(p)));
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.enter) {
                      inspect(rows[focus.clamp(0, rows.length - 1)].$1);
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: ListView.builder(
                    controller: scroll,
                    itemExtent: 56,
                    itemCount: rows.length,
                    itemBuilder: (context, i) {
                      final (p, depth) = rows[i];
                      final selected = widget.selected.contains(path(p));
                      return Material(
                        color: selected
                            ? c.primaryContainer
                            : i == focus
                            ? Theme.of(
                                context,
                              ).colorScheme.surfaceContainerHighest
                            : Colors.transparent,
                        child: InkWell(
                          onTap: () {
                            setState(() => focus = i);
                            inspect(p);
                          },
                          child: Padding(
                            padding: EdgeInsets.only(left: 8.0, right: 8),
                            child: Row(
                              children: [
                                Semantics(
                                  label: 'Select ${p['name'] ?? path(p)}',
                                  child: Checkbox(
                                    value: selected,
                                    onChanged: (v) => toggle(p, v ?? false),
                                  ),
                                ),
                                SizedBox(
                                  width: 32,
                                  child: children.containsKey(path(p))
                                      ? IconButton(
                                          tooltip: expanded.contains(path(p))
                                              ? 'Collapse'
                                              : 'Expand',
                                          icon: Icon(
                                            expanded.contains(path(p))
                                                ? Icons.expand_more
                                                : Icons.chevron_right,
                                          ),
                                          onPressed: () => setState(() {
                                            if (!expanded.add(path(p))) {
                                              expanded.remove(path(p));
                                            }
                                          }),
                                        )
                                      : Icon(
                                          symbol(p),
                                          color: c.primary,
                                          size: 19,
                                        ),
                                ),
                                Expanded(
                                  flex: 4,
                                  child: Padding(
                                    padding: EdgeInsets.only(
                                      left: (depth * 10.0).clamp(0, 34),
                                      right: 10,
                                    ),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${p['name'] ?? path(p)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: t.textTheme.titleSmall,
                                        ),
                                        Tooltip(
                                          message: path(p),
                                          child: Text(
                                            shortPath(path(p)),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: t.textTheme.bodySmall,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Tooltip(
                                    message: tech(p),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          primary(p),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        Text(
                                          [
                                            if (p['git']?.isNotEmpty == true)
                                              p['git'],
                                            p['confidence'] ?? 'Review',
                                          ].join(' · '),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: t.textTheme.bodySmall,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 86,
                                  child: Text(
                                    space(number(p, 'size')),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                SizedBox(
                                  width: 88,
                                  child: Tooltip(
                                    message:
                                        'Estimated before compression · ${space(number(p, 'size') - number(p, 'excluded'))}',
                                    child: Text(
                                      number(p, 'excluded') == 0
                                          ? '—'
                                          : space(number(p, 'excluded')),
                                      style: t.textTheme.bodyMedium?.copyWith(
                                        color: c.primary,
                                      ),
                                    ),
                                  ),
                                ),
                                if (wide)
                                  SizedBox(
                                    width: 100,
                                    child: Text(
                                      number(p, 'modified') > 0
                                          ? when(
                                              number(p, 'modified'),
                                            ).split(' ').first
                                          : 'Unknown',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                PopupMenuButton<String>(
                                  tooltip:
                                      'Actions for ${p['name'] ?? path(p)}',
                                  onSelected: (v) {
                                    if (v == 'inspect') inspect(p);
                                    if (v == 'preview') widget.onPreview(p);
                                    if (v == 'reveal') widget.onReveal(path(p));
                                  },
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(
                                      value: 'inspect',
                                      child: Text('Inspect'),
                                    ),
                                    PopupMenuItem(
                                      value: 'preview',
                                      child: Text('Preview'),
                                    ),
                                    PopupMenuItem(
                                      value: 'reveal',
                                      child: Text('Reveal'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}
