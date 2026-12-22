import 'dart:io';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'design.dart';
import 'engine.dart';
import 'review.dart' show bin, space;
import 'vault_explorer.dart';
import 'vault_library.dart';

class ProjectVault extends StatefulWidget {
  const ProjectVault({
    super.key,
    this.pickFolder,
    required this.engine,
    required this.run,
    required this.notify,
  });
  final Future<String?> Function()? pickFolder;
  final Engine engine;
  final Future<Data> Function(Data) run;
  final ValueChanged<String> notify;
  @override
  State<ProjectVault> createState() => _VaultState();
}

enum _Step { discover, projects, options, preview, results, library }

class _VaultState extends State<ProjectVault> {
  var step = _Step.discover;
  final roots = <String>{};
  Set<String> selected = {}, keep = {};
  final omitPackages = <String>{};
  List<String> recent = [];
  List<Data> projects = [], archives = [], results = [], rows = [];
  Data? plan;
  bool deep = true,
      hints = true,
      dragging = false,
      sourceOnly = false,
      copyLinks = false,
      loading = false;
  int compression = 6, offset = 0, rowCount = 0, skipped = 0;
  String mode = 'archive', filter = 'All';
  String? destination, error;
  final Map<String, String> labels = {
    'archive': 'Archive project',
    'free': 'Archive and free space',
    'clean': 'Clean project',
  };
  static const channel = MethodChannel('echo/files');
  List<Data> list(dynamic v) => (v as List? ?? []).cast<Data>();
  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> guard(Future<void> Function() op) async {
    if (loading || !mounted) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      await op();
    } catch (e) {
      if (mounted) {
        setState(() => error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> refresh() async {
    try {
      final data = await widget.engine.call({'cmd': 'vaultLibrary'});
      if (mounted) {
        setState(() {
          archives = list(data['archives']);
          recent = List<String>.from(data['recent'] ?? []);
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  void go(_Step next) {
    if (!mounted) return;
    setState(() {
      step = next;
      error = null;
    });
    if (next == _Step.library) refresh();
  }

  Future<void> shell(String action, String path) async {
    try {
      if (action == 'code' && Platform.isWindows) {
        for (final base in [
          Platform.environment['LOCALAPPDATA'],
          Platform.environment['ProgramFiles'],
        ]) {
          if (base == null) continue;
          for (final name in [
            p.join(base, 'Programs', 'Microsoft VS Code', 'Code.exe'),
            p.join(base, 'Microsoft VS Code', 'Code.exe'),
          ]) {
            if (await File(name).exists()) {
              await Process.start(name, [
                '--new-window',
                path,
              ], mode: ProcessStartMode.detached);
              return;
            }
          }
        }
        throw StateError('Visual Studio Code is unavailable.');
      }
      await channel.invokeMethod<void>(action, path);
    } catch (e) {
      if (mounted) {
        widget.notify(
          'Could not open the location. Check access and the installed application.',
        );
      }
    }
  }

  void reveal(String path) => shell('reveal', path);
  Future<bool> confirm(
    String title,
    String body,
    String action, {
    bool destructive = false,
  }) async {
    final c = Theme.of(context).colorScheme;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(title),
            content: SizedBox(
              width: 500,
              child: SingleChildScrollView(child: SelectableText(body)),
            ),
            actions: [
              TextButton(
                autofocus: true,
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: destructive
                    ? FilledButton.styleFrom(
                        backgroundColor: c.error,
                        foregroundColor: c.onError,
                      )
                    : null,
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }

  void discover() => guard(() async {
    final data = await widget.run({
      'cmd': 'vaultDiscover',
      'roots': roots.toList(),
      'recursive': deep,
      'hints': hints,
    });
    if (!mounted) return;
    projects = list(data['projects']);
    selected = {};
    skipped = data['skipped'] ?? 0;
    recent = roots.toList();
    go(_Step.projects);
  });
  void options([Data? item]) {
    if (item != null) selected = {item['path'] as String};
    mode = 'archive';
    sourceOnly = false;
    copyLinks = false;
    keep = {};
    omitPackages.clear();
    plan = null;
    go(_Step.options);
  }

  Future<void> loadPage() async {
    final value = await widget.engine.call({
      'cmd': 'vaultPage',
      'token': plan!['token'],
      'offset': offset,
      'filter': filter,
    });
    if (mounted) {
      setState(() {
        rows = list(value['rows']);
        rowCount = value['count'];
      });
    }
  }

  void preview() => guard(() async {
    final data = await widget.run({
      'cmd': 'vaultPlan',
      'mode': mode,
      'projects': selected.toList(),
      'sourceOnly': sourceOnly,
      'copyLinks': copyLinks,
      'keep': keep.toList(),
      'omitPackages': omitPackages.toList(),
      'compression': compression,
      'destination': destination,
    });
    if (!mounted) return;
    plan = data;
    rows = [];
    filter = mode == 'clean' ? 'Excluded' : 'All';
    offset = 0;
    await loadPage();
    go(_Step.preview);
  });
  void execute() => guard(() async {
    final current = plan!;
    if (mode == 'clean' &&
        !await confirm(
          'Recycle ${current['excludedFiles']} generated files?',
          'Move only the files marked Excluded in this preview to $bin. Source files stay in place. Recovery depends on $bin availability.',
          'Move to $bin',
          destructive: true,
        )) {
      return;
    }
    if (!mounted) return;
    final data = await widget.run({
      'cmd': 'vaultRun',
      'token': current['token'],
      'confirmed': true,
    });
    if (!mounted) return;
    results = list(data['results']);
    plan = null;
    go(_Step.results);
    if (data['cancelled'] == true) {
      setState(
        () => error =
            'Queue stopped. Completed projects are listed below. Check History before retrying.',
      );
    }
    await refresh();
  });
  void recycle(Data item) => guard(() async {
    final size = item['original'] as int, bytes = item['size'] as int;
    if (!await confirm(
      'Move the original project to $bin?',
      '${item['project']}\n\nOriginal   ${space(size)}\nExcluded   ${space(item['excluded'])}\nVerified ZIP   ${space(bytes)}\nEstimated net reduction   ${space((size - bytes).clamp(0, size))}\n\n${item['path']}\n\nUse Archive library → Restore to extract the retained files. Reinstall omitted dependencies separately. Space stays in use while the original is in $bin.\n\n${(item['warnings'] as List).join('\n')}',
      'Move original to $bin',
      destructive: true,
    )) {
      return;
    }
    if (!mounted) return;
    final token = item.remove('recycleToken');
    await widget.run({
      'cmd': 'vaultRecycle',
      'token': token,
      'confirmed': true,
    });
    if (mounted) setState(() => item['recycled'] = true);
  });
  void verify(Data? item) => guard(() async {
    final path =
        item?['path'] ??
        (await openFile(
          acceptedTypeGroups: [
            const XTypeGroup(label: 'Echo ZIP', extensions: ['zip']),
          ],
        ))?.path;
    if (path == null || !mounted) return;
    try {
      final a = await widget.run({'cmd': 'vaultVerify', 'path': path});
      if (mounted) {
        widget.notify("Verified ${a['files']} files in ${a['name']}.");
      }
    } finally {
      await refresh();
    }
  });
  void restore(Data item) => guard(() async {
    final folder =
        await (widget.pickFolder?.call() ??
            getDirectoryPath(confirmButtonText: 'Restore here'));
    if (folder == null || !mounted) return;
    if (!await confirm(
      'Restore ${item['name']}?',
      'Echo will verify the ZIP again and create a new folder in\n$folder\n\nExisting files will stay untouched. Only open code and configuration from sources you trust.',
      'Verify and restore',
    )) {
      return;
    }
    if (!mounted) return;
    final restored = await widget.run({
      'cmd': 'vaultRestore',
      'path': item['path'],
      'destination': folder,
    });
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Source restored'),
        content: SizedBox(
          width: 560,
          height: 350,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(restored['path']),
              const SizedBox(height: 8),
              const Text(
                'Dependencies and SDKs still need review. No commands were run.',
              ),
              const Divider(height: 24),
              Expanded(child: VaultGuide(archive: restored)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => reveal(restored['path']),
            child: Text(
              Platform.isMacOS ? 'Show in Finder' : 'Show in Explorer',
            ),
          ),
          TextButton(
            onPressed: () => shell('code', restored['path']),
            child: const Text('Open in VS Code'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  });
  void forget(Data item) => guard(() async {
    if (!await confirm(
      'Remove from the library?',
      'The ZIP stays on disk. You can import it again.',
      'Remove reference',
    )) {
      return;
    }
    await widget.engine.call({'cmd': 'vaultForget', 'path': item['path']});
    await refresh();
  });
  Widget footer(Widget leading, Widget trailing) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(
        top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: Row(
        children: [
          Expanded(child: leading),
          const SizedBox(width: 12),
          trailing,
        ],
      ),
    ),
  );
  Widget locations() {
    final t = Theme.of(context), c = t.colorScheme;
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 12),
      children: [
        Text('Find development projects', style: t.textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(
          'Compare source, dependencies and build output across folders and drives.',
          style: t.textTheme.bodyLarge,
        ),
        const SizedBox(height: 20),
        DropTarget(
          onDragEntered: (_) => setState(() => dragging = true),
          onDragExited: (_) => setState(() => dragging = false),
          onDragDone: (d) async {
            final paths = <String>[];
            for (final f in d.files) {
              if (await FileSystemEntity.isDirectory(f.path)) paths.add(f.path);
            }
            if (mounted) {
              setState(() {
                dragging = false;
                roots.addAll(paths);
                error = paths.length == d.files.length
                    ? null
                    : 'Only folders and drives can be added.';
              });
            }
          },
          child: AnimatedContainer(
            duration: EchoDesign.motion(context),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: dragging ? c.primaryContainer : c.surfaceContainerLow,
              border: Border.all(
                color: dragging ? c.primary : c.outlineVariant,
              ),
              borderRadius: EchoDesign.radius,
            ),
            child: Row(
              children: [
                Icon(Icons.folder_copy_outlined, size: 40, color: c.primary),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        dragging
                            ? 'Release to add locations'
                            : 'Drop folders or drives here',
                        style: t.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Discovery reads project metadata and file sizes.',
                        style: t.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.icon(
                  onPressed: () async {
                    final path =
                        await (widget.pickFolder?.call() ?? getDirectoryPath());
                    if (path != null && mounted) {
                      setState(() => roots.add(path));
                    }
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Add folder'),
                ),
              ],
            ),
          ),
        ),
        for (final r in roots)
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(p.basename(r)),
            subtitle: Text(r),
            trailing: IconButton(
              tooltip: 'Remove location',
              onPressed: () => setState(() => roots.remove(r)),
              icon: const Icon(Icons.close),
            ),
          ),
        const SizedBox(height: 12),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          leading: const Icon(Icons.tune),
          title: const Text('Discovery settings'),
          subtitle: Text(
            "${deep ? 'Include subfolders' : 'Selected folders only'} · ${hints ? 'Show tentative matches' : 'Require a manifest'}",
          ),
          children: [
            CheckboxListTile(
              value: deep,
              onChanged: (v) => setState(() => deep = v!),
              title: const Text('Include subfolders'),
            ),
            CheckboxListTile(
              value: hints,
              onChanged: (v) => setState(() => hints = v!),
              title: const Text(
                'Show folders with only dependency or Git hints',
              ),
            ),
          ],
        ),
        const Divider(height: 26),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: roots.isEmpty ? null : discover,
            icon: const Icon(Icons.search),
            label: const Text('Discover projects'),
          ),
        ),
        if (recent.any((r) => !roots.contains(r))) ...[
          const SizedBox(height: 24),
          Text('Recent locations', style: t.textTheme.titleMedium),
          for (final r in recent.where((r) => !roots.contains(r)).take(6))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.history),
              title: Text(r),
              onTap: () => setState(() => roots.add(r)),
              trailing: const Icon(Icons.add),
            ),
        ],
      ],
    );
  }

  Widget settings() {
    final t = Theme.of(context);
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                '${selected.length} selected · Choose an operation',
                style: t.textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              RadioGroup<String>(
                groupValue: mode,
                onChanged: (s) => setState(() {
                  mode = s!;
                  sourceOnly = false;
                  copyLinks = false;
                  keep.clear();
                  omitPackages.clear();
                }),
                child: Column(
                  children: [
                    for (final e in labels.entries)
                      RadioListTile<String>(
                        contentPadding: EdgeInsets.zero,
                        value: e.key,
                        title: Text(e.value),
                        subtitle: Text(switch (e.key) {
                          'archive' =>
                            'Create and verify a ZIP. Leave the original untouched.',
                          'free' =>
                            'Verify a ZIP first. Ask separately before recycling an eligible original.',
                          _ =>
                            'Move approved generated files to $bin. Keep the project uncompressed.',
                        }),
                      ),
                  ],
                ),
              ),
              const Divider(height: 24),
              if (mode != 'clean') ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.drive_folder_upload_outlined),
                  title: const Text('Archive destination'),
                  subtitle: Text(
                    destination ??
                        'Choose a location outside the selected projects.',
                  ),
                  trailing: OutlinedButton(
                    onPressed: () async {
                      final d =
                          await (widget.pickFolder?.call() ??
                              getDirectoryPath());
                      if (mounted && d != null) setState(() => destination = d);
                    },
                    child: const Text('Choose folder'),
                  ),
                ),
                Row(
                  children: [
                    Text('Compression · $compression of 9'),
                    Expanded(
                      child: Slider(
                        value: compression.toDouble(),
                        divisions: 9,
                        min: 0,
                        max: 9,
                        onChanged: (v) =>
                            setState(() => compression = v.round()),
                      ),
                    ),
                    Text(
                      compression == 0
                          ? 'Store only'
                          : compression > 6
                          ? 'Smaller ZIP'
                          : 'Balanced',
                    ),
                  ],
                ),
                if (Platform.isMacOS &&
                    mode == 'archive' &&
                    projects.any(
                      (item) =>
                          selected.contains(item['path']) &&
                          (item['warnings'] as List? ?? []).any(
                            (w) => w.toString().startsWith('Contains links.'),
                          ),
                    ))
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: copyLinks,
                    onChanged: (v) => setState(() {
                      copyLinks = v!;
                      omitPackages.clear();
                    }),
                    title: const Text(
                      'Copy internal file links as regular files',
                    ),
                    subtitle: const Text(
                      'Copies lose their link relationship. Links to other folders, external files or other links block archiving. Keep the original.',
                    ),
                  ),
                if (mode == 'archive')
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: sourceOnly,
                    onChanged: (v) => setState(() => sourceOnly = v!),
                    title: const Text('Source only · omit Git history'),
                    subtitle: const Text(
                      'Local branches, stashes and Git LFS objects will be absent. Keep the original.',
                    ),
                  ),
                const SizedBox(height: 10),
                const Text(
                  'ZIP files are not encrypted. Credentials and keys are retained by default.',
                ),
              ],
              const Divider(height: 28),
              for (final s in selected) SelectableText(s),
            ],
          ),
        ),
        footer(
          TextButton.icon(
            onPressed: () => go(_Step.projects),
            icon: const Icon(Icons.arrow_back),
            label: const Text('Projects'),
          ),
          FilledButton(
            onPressed: mode == 'clean' || destination != null ? preview : null,
            child: const Text('Prepare preview'),
          ),
        ),
      ],
    );
  }

  Widget review() {
    final t = Theme.of(context), v = plan!, clean = mode == 'clean';
    final items = list(v['projects']);
    final dirty = items.any(
      (a) =>
          list(
            a['artifacts'],
          ).any((b) => b['kept'] != keep.contains(b['key'])) ||
          list(
            a['review'],
          ).any((b) => b['approved'] != omitPackages.contains(b['key'])),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Wrap(
            spacing: 18,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                clean ? 'Cleanup preview' : 'Archive preview',
                style: t.textTheme.titleLarge,
              ),
              Text("${v['protected']} kept · ${space(v['included'])}"),
              Text("${v['excludedFiles']} excluded · ${space(v['excluded'])}"),
              if (!clean) Text("Compression ${v['compression']}"),
            ],
          ),
        ),
        if (v['sensitive'] > 0)
          Text(
            "Potentially sensitive files · ${v['sensitive']} found. ZIP files are not encrypted.",
            style: TextStyle(color: t.colorScheme.error),
          ),
        const Divider(height: 18),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 5,
                child: ListView(
                  padding: const EdgeInsets.only(left: 8, right: 14),
                  children: [
                    if (!clean)
                      Text(
                        "Estimated space needed · ${space(v['space'])}",
                        style: t.textTheme.titleSmall,
                      ),
                    for (final a in items) ...[
                      const SizedBox(height: 12),
                      Text(
                        p.basename(a['project']),
                        style: t.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        a['project'],
                        style: t.textTheme.bodySmall,
                      ),
                      if (!clean) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Archive destination',
                          style: t.textTheme.titleSmall,
                        ),
                        SelectableText(a['path']),
                      ],
                      if (!clean && mode == 'free' && !a['canRecycle'])
                        const Text('Original must stay in place.'),
                      for (final b in list(a['artifacts']))
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: keep.contains(b['key']),
                          onChanged: (val) => setState(() {
                            if (val == true) {
                              keep.add(b['key']);
                            } else {
                              keep.remove(b['key']);
                            }
                          }),
                          title: Text(
                            "Keep ${p.basename(b['key'])} · ${space(b['size'])}",
                          ),
                          subtitle: Text(
                            "${p.relative(b['key'], from: a['project'])} · ${b['reason']}",
                          ),
                        ),
                      if (list(a['review']).isNotEmpty) ...[
                        Text(
                          'Optional npm exclusions',
                          style: t.textTheme.titleSmall,
                        ),
                        const Text(
                          'Versions match both lockfiles. Local edits cannot be verified. Omit a package only after checking its files. Keep the original.',
                        ),
                        for (final b in list(a['review']))
                          CheckboxListTile(
                            controlAffinity: ListTileControlAffinity.leading,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              "Omit ${p.basename(b['key'])} · ${space(b['size'])}",
                            ),
                            subtitle: Text(
                              p.relative(b['key'], from: a['project']),
                            ),
                            value: omitPackages.contains(b['key']),
                            onChanged: (value) => setState(() {
                              if (value == true) {
                                omitPackages.add(b['key']);
                              } else {
                                omitPackages.remove(b['key']);
                              }
                            }),
                          ),
                      ],
                      if ((a['commands'] as List).isNotEmpty)
                        Text('After extraction', style: t.textTheme.titleSmall),
                      for (final c in a['commands'])
                        SelectableText(c, style: t.textTheme.bodySmall),
                    ],
                    const Divider(height: 24),
                    Text('Recovery notes', style: t.textTheme.titleSmall),
                    for (final w in v['warnings'])
                      if (!w.toString().contains('ZIP files are not encrypted'))
                        Padding(
                          padding: const EdgeInsets.only(top: 7),
                          child: Text(w),
                        ),
                  ],
                ),
              ),
              const VerticalDivider(),
              Expanded(
                flex: 6,
                child: Column(
                  children: [
                    Row(
                      children: [
                        const SizedBox(width: 14),
                        DropdownButton<String>(
                          value: filter,
                          items: [
                            for (final f in [
                              'All',
                              'Kept',
                              'Excluded',
                              'Sensitive',
                            ])
                              DropdownMenuItem(value: f, child: Text(f)),
                          ],
                          onChanged: (v) => guard(() async {
                            filter = v!;
                            offset = 0;
                            await loadPage();
                          }),
                        ),
                        const Spacer(),
                        Text('$rowCount files'),
                        IconButton(
                          tooltip: 'Previous files',
                          onPressed: offset == 0
                              ? null
                              : () => guard(() async {
                                  offset -= 150;
                                  await loadPage();
                                }),
                          icon: const Icon(Icons.chevron_left),
                        ),
                        IconButton(
                          tooltip: 'Next files',
                          onPressed: offset + 150 >= rowCount
                              ? null
                              : () => guard(() async {
                                  offset += 150;
                                  await loadPage();
                                }),
                          icon: const Icon(Icons.chevron_right),
                        ),
                      ],
                    ),
                    Expanded(
                      child: rows.isEmpty
                          ? const Center(child: Text('No matching files'))
                          : ListView.builder(
                              key: ValueKey((offset, filter)),
                              itemCount: rows.length,
                              itemBuilder: (_, i) {
                                final r = rows[i];
                                return ListTile(
                                  dense: true,
                                  title: SelectableText(r['path']),
                                  subtitle: Text(
                                    "${items.length > 1 ? '${p.basename(r['project'])} · ' : ''}${r['reason'] ?? r['category']} · ${space(r['size'])}",
                                  ),
                                  trailing: Text(
                                    r['reason'] == null
                                        ? 'Keep'
                                        : clean
                                        ? bin
                                        : 'Exclude',
                                    style: TextStyle(
                                      color: r['reason'] == null
                                          ? t.colorScheme.primary
                                          : t.colorScheme.error,
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        footer(
          TextButton(
            onPressed: () => go(_Step.options),
            child: const Text('Back to options'),
          ),
          FilledButton(
            onPressed: dirty
                ? preview
                : clean && v['excludedFiles'] == 0
                ? null
                : execute,
            child: Text(
              dirty
                  ? 'Update preview'
                  : clean
                  ? 'Review cleanup…'
                  : 'Create and verify ZIP',
            ),
          ),
        ),
      ],
    );
  }

  Widget outcome() => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Text('Operation results', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 12),
      for (final item in results) ...[
        SelectableText(
          item['project'],
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (item['error'] != null)
          SelectableText("Check History · ${item['error']}")
        else if (item['cleaned'] != null)
          Text("${item['cleaned']} files moved to $bin")
        else ...[
          const SizedBox(height: 6),
          SelectableText(
            "Verified ${item['files']} files · ZIP ${space(item['size'])} · ${space(item['excluded'])} excluded\n${item['path']}",
          ),
          if (mode == 'free')
            Text(
              item['recycled'] == true
                  ? 'Original moved to $bin'
                  : item['recycleToken'] == null
                  ? 'Original retained. Full preservation could not be confirmed.'
                  : 'Original retained until you confirm recycling.',
            ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: () => reveal(item['path']),
                child: const Text('Show ZIP'),
              ),
              TextButton(
                onPressed: () => restore(item),
                child: const Text('Restore…'),
              ),
              if (item['recycleToken'] != null)
                OutlinedButton(
                  onPressed: () => recycle(item),
                  child: const Text('Review original…'),
                ),
            ],
          ),
        ],
        const Divider(height: 28),
      ],
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton(
          onPressed: () => go(_Step.library),
          child: const Text('Archive library'),
        ),
      ),
    ],
  );
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowSpacing: 2,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text('Project Vault', style: t.textTheme.headlineMedium),
              ),
              Wrap(
                alignment: WrapAlignment.end,
                children: [
                  if (step != _Step.discover)
                    TextButton.icon(
                      onPressed: () => go(_Step.discover),
                      icon: const Icon(Icons.add),
                      label: const Text('Locations'),
                    ),
                  if (step != _Step.projects && projects.isNotEmpty)
                    TextButton(
                      onPressed: () => go(_Step.projects),
                      child: const Text('Projects'),
                    ),
                  if (step != _Step.library)
                    TextButton.icon(
                      onPressed: () => go(_Step.library),
                      icon: const Icon(Icons.inventory_2_outlined),
                      label: const Text('Archive library'),
                    ),
                ],
              ),
            ],
          ),
          const Divider(height: 16),
          if (error != null)
            ColoredBox(
              color: t.colorScheme.errorContainer,
              child: Row(
                children: [
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      error!,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: t.colorScheme.onErrorContainer),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Dismiss',
                    onPressed: () => setState(() => error = null),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          Expanded(
            child: AbsorbPointer(
              absorbing: loading,
              child: switch (step) {
                _Step.discover => locations(),
                _Step.options => settings(),
                _Step.preview => review(),
                _Step.results => outcome(),
                _Step.library => VaultLibrary(
                  archives: archives,
                  onImport: () => verify(null),
                  onVerify: verify,
                  onRestore: restore,
                  onForget: forget,
                  onReveal: reveal,
                ),
                _Step.projects =>
                  projects.isEmpty
                      ? Center(
                          child: Text(
                            'No supported projects found. $skipped folders skipped.',
                          ),
                        )
                      : Column(
                          children: [
                            Expanded(
                              child: VaultExplorer(
                                projects: projects,
                                selected: selected,
                                onSelection: (s) =>
                                    setState(() => selected = s),
                                onPreview: options,
                                onReveal: reveal,
                              ),
                            ),
                            footer(
                              Text(
                                "${selected.length} selected${skipped > 0 ? ' · $skipped skipped' : ''}",
                              ),
                              FilledButton(
                                onPressed: selected.isEmpty
                                    ? null
                                    : () => options(),
                                child: const Text('Review options'),
                              ),
                            ),
                          ],
                        ),
              },
            ),
          ),
        ],
      ),
    );
  }
}

class VaultProgress extends StatelessWidget {
  const VaultProgress({super.key, required this.status, required this.cancel});
  final Data status;
  final VoidCallback cancel;
  @override
  Widget build(BuildContext context) {
    final total = status['total'] ?? 0,
        done = status['done'] ?? 0,
        queue = status['queue_total'] ?? 0;
    return SizedBox(
      width: 540,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            status['phase'] ?? 'Preparing',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 16),
          if (queue > 0) Text("Project ${status['queue_index']} of $queue"),
          Text(
            status['project'] ?? '',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: total > 0 ? (done / total as double).clamp(0.0, 1.0) : null,
          ),
          const SizedBox(height: 12),
          Text(
            status['path'] ?? '',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 14),
          Text(
            "${total > 0 ? '$done of $total' : '${status['files'] ?? 0} inspected'}   ·   ${space(status['read_per_second'] ?? 0)}/s   ·   ZIP ${space(status['archive_bytes'] ?? 0)}",
          ),
          const SizedBox(height: 22),
          OutlinedButton(onPressed: cancel, child: const Text('Cancel')),
        ],
      ),
    );
  }
}
