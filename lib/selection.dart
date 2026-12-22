import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'engine.dart';

const rules = [
  'Oldest',
  'Newest',
  'Shortest path',
  'Original name',
  'Highest resolution',
  'Preferred folder',
  'Preferred drive',
  'Preferred extension',
];
const scopes = ['Anywhere', 'Inside folder', 'Outside folder'];

String canonical(String value) {
  final s = value.startsWith(r'\\?\UNC\')
      ? r'\\' + value.substring(8)
      : value.startsWith(r'\\?\')
      ? value.substring(4)
      : value;
  final normalized = p.normalize(s);
  return p.style == p.Style.windows ? normalized.toLowerCase() : normalized;
}

bool within(String parent, String file) =>
    p.isWithin(canonical(parent), canonical(file));
bool locked(Data file, List<String> protected) =>
    file['links'] > 1 || protected.any((root) => within(root, file['path']));

class Selection {
  const Selection(
    this.rule, {
    this.preference = '',
    this.scope = 'Anywhere',
    this.folder = '',
    this.tie = 'Shortest path',
  });
  final String rule, preference, scope, folder, tie;
  Data toJson() => {
    'rule': rule,
    'preference': preference,
    'scope': scope,
    'folder': folder,
    'tie': tie,
  };
  factory Selection.fromJson(Data v) => Selection(
    v['rule'],
    preference: v['preference'],
    scope: v['scope'],
    folder: v['folder'],
    tie: v['tie'],
  );
  bool eligible(Data file, List<String> protected) {
    if (locked(file, protected)) return false;
    if (scope == scopes.first) return true;
    if (folder.isEmpty) return false;
    return within(folder, file['path']) == (scope == scopes[1]);
  }

  int score(Data f, String criterion) {
    final String path = f['path'];
    final base = p.basenameWithoutExtension(path);
    return switch (criterion) {
      'Newest' => -(f['modified'] as int),
      'Shortest path' => path.length,
      'Original name' =>
        RegExp(
              r'(\bcopy\b|\(\d+\)$|[-_]\d+$)',
              caseSensitive: false,
            ).hasMatch(base)
            ? 1
            : 0,
      'Highest resolution' => -((f['width'] ?? 0) * (f['height'] ?? 0) as int),
      'Preferred drive' => f['volume'] == preference ? 0 : 1,
      'Preferred folder' => within(preference, path) ? 0 : 1,
      'Preferred extension' =>
        p.extension(path).toLowerCase() ==
                '.${preference.toLowerCase().replaceFirst('.', '')}'
            ? 0
            : 1,
      _ => f['modified'] as int,
    };
  }

  Data keep(List<Data> members, List<String> protected) {
    final sorted = members.toList()
      ..sort((a, b) {
        final x = eligible(a, protected), y = eligible(b, protected);
        if (x != y) return x ? 1 : -1;
        for (final r in [rule, tie]) {
          final c = score(a, r).compareTo(score(b, r));
          if (c != 0) return c;
        }
        return (a['path'] as String).compareTo(b['path']);
      });
    return sorted.first;
  }
}

Future<(String, Selection)?> customSelection(
  BuildContext context,
  List<String> names,
) {
  String rule = rules.first,
      tie = 'Shortest path',
      scope = scopes.first,
      folder = '',
      name = '',
      preference = '';
  return showDialog<(String, Selection)>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final valid =
            (scope == scopes.first || folder.isNotEmpty) &&
            (!rule.startsWith('Preferred') || preference.trim().isNotEmpty) &&
            !names.contains(name.trim());
        Widget choose(String title, String value, ValueChanged<String> save) =>
            OutlinedButton.icon(
              onPressed: () async {
                final selected = await getDirectoryPath();
                if (selected != null && ctx.mounted) {
                  update(() => save(selected));
                }
              },
              icon: const Icon(Icons.folder_open),
              label: Text(
                value.isEmpty ? title : value,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            );
        Widget dropdown(
          String title,
          List<String> values,
          String current,
          ValueChanged<String> save,
        ) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: DropdownButtonFormField<String>(
            initialValue: current,
            decoration: InputDecoration(labelText: title),
            items: [
              for (final v in values)
                DropdownMenuItem(value: v, child: Text(v)),
            ],
            onChanged: (v) {
              if (v != null) update(() => save(v));
            },
          ),
        );
        return AlertDialog(
          title: const Text('Select copies on this page'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  dropdown('Select copies', scopes, scope, (s) => scope = s),
                  if (scope != scopes.first)
                    choose('Choose scope folder', folder, (s) => folder = s),
                  dropdown('Keep', rules, rule, (s) {
                    rule = s;
                    preference = '';
                  }),
                  if (rule == 'Preferred folder' || rule == 'Preferred drive')
                    choose(
                      rule == 'Preferred drive'
                          ? 'Choose a folder on the preferred drive'
                          : 'Choose preferred folder',
                      preference,
                      (s) => preference = s,
                    ),
                  if (rule == 'Preferred extension')
                    TextField(
                      decoration: const InputDecoration(labelText: 'Extension'),
                      onChanged: (v) => update(() => preference = v),
                    ),
                  dropdown(
                    'Break ties by',
                    rules.take(5).toList(),
                    tie,
                    (s) => tie = s,
                  ),
                  TextField(
                    decoration: InputDecoration(
                      labelText: 'Save as preset (optional)',
                      errorText: names.contains(name.trim())
                          ? 'Name already used'
                          : null,
                    ),
                    onChanged: (v) => update(() => name = v),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Unselected locations, protected paths and hard links stay in place. Review the selection before cleanup.',
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: valid
                  ? () => Navigator.pop(ctx, (
                      name.trim(),
                      Selection(
                        rule,
                        preference: preference.trim(),
                        scope: scope,
                        folder: folder,
                        tie: tie,
                      ),
                    ))
                  : null,
              child: const Text('Apply to page'),
            ),
          ],
        );
      },
    ),
  );
}
