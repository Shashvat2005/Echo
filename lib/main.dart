import 'dart:async';
import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'compare.dart' show FolderCompare;
import 'engine.dart';
import 'file_compare.dart';
import 'home.dart';
import 'review.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final support = await getApplicationSupportDirectory();
  final engine = Engine(p.join(support.path, 'Echo.sqlite'));
  runApp(
    ProviderScope(
      overrides: [engineProvider.overrideWithValue(engine)],
      child: const Echo(),
    ),
  );
}

class Echo extends StatefulWidget {
  const Echo({super.key});
  @override
  State<Echo> createState() => _EchoState();
}

class _EchoState extends State<Echo> {
  ThemeMode mode = ThemeMode.system;
  ThemeData design(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xff08766b),
      brightness: brightness,
      primary: dark ? const Color(0xff83dccb) : const Color(0xff006b60),
      surface: dark ? const Color(0xff191e20) : const Color(0xfffdfefd),
      surfaceContainerLow: dark
          ? const Color(0xff202829)
          : const Color(0xfff2f7f5),
      outlineVariant: dark ? const Color(0xff374544) : const Color(0xffdae4e1),
    );
    return ThemeData(
      colorScheme: colors,
      visualDensity: VisualDensity.compact,
      splashFactory: NoSplash.splashFactory,
      dividerTheme: DividerThemeData(color: colors.outlineVariant, space: 1),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(80, 45),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(80, 45),
          side: BorderSide(color: colors.outlineVariant),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
      listTileTheme: const ListTileThemeData(
        dense: true,
        minLeadingWidth: 20,
        horizontalTitleGap: 10,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(9)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Echo',
    debugShowCheckedModeBanner: false,
    theme: design(Brightness.light),
    darkTheme: design(Brightness.dark),
    themeMode: mode,
    home: Workspace(mode: mode, change: (v) => setState(() => mode = v)),
  );
}

class Workspace extends ConsumerStatefulWidget {
  const Workspace({super.key, required this.mode, required this.change});
  final ThemeMode mode;
  final ValueChanged<ThemeMode> change;
  @override
  ConsumerState<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends ConsumerState<Workspace> {
  String page = 'New scan';
  Data options = {...defaultOptions}, library = {}, status = {};
  Data? result;
  String? busy;
  Data? folderPair;
  String? startupError;
  Timer? timer;
  int generation = 0;
  Engine get engine => ref.read(engineProvider);
  @override
  void initState() {
    super.initState();
    start();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  void notify(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> start() async {
    try {
      final value = await engine.call({'cmd': 'init'});
      if (mounted) {
        setState(() {
          library = value;
          final name = value['preferences']?['theme'];
          if (name != null) {
            widget.change(
              ThemeMode.values.firstWhere(
                (m) => m.name == name,
                orElse: () => ThemeMode.system,
              ),
            );
          }
          startupError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => startupError = e.toString());
    }
  }

  Future<Data> run(Data args) async {
    if (busy != null) throw StateError('An operation is already in progress');
    setState(() {
      busy = args['cmd'];
      status = {};
    });
    timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (mounted) setState(() => status = invoke({'cmd': 'status'}));
    });
    try {
      return await engine.call(args);
    } finally {
      timer?.cancel();
      if (mounted) setState(() => busy = null);
    }
  }

  Future<void> scan() async {
    try {
      final value = await run({'cmd': 'scan', 'options': options});
      if (!mounted) return;
      if (value['state'] == 'Complete') {
        setState(() {
          result = value;
          page = 'Review';
        });
      } else {
        notify('Scan cancelled. You can start it again from History.');
      }
      await refresh();
    } catch (e) {
      notify(e.toString());
      await refresh();
    }
  }

  Future<void> refresh() async {
    try {
      final value = await engine.call({'cmd': 'library'});
      if (mounted) setState(() => library = value);
    } catch (e) {
      notify(e.toString());
    }
  }

  void load(Data config) {
    setState(() {
      options = {...defaultOptions, ...config};
      generation++;
      page = 'New scan';
    });
  }

  Future<void> save() async {
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) {
        String value = '';
        return AlertDialog(
          title: const Text('Save scan profile'),
          content: TextField(
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Profile name'),
            onChanged: (s) => value = s,
            onSubmitted: (s) => Navigator.pop(ctx, s),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, value),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
    if (name == null || name.trim().isEmpty) return;
    if ((library['profiles'] as List? ?? []).any(
      (p) => p['name'] == name.trim(),
    )) {
      notify('A profile already has that name. Choose a new name.');
      return;
    }
    try {
      final value = await engine.call({
        'cmd': 'profile',
        'name': name,
        'options': options,
      });
      if (mounted) setState(() => library = value);
      notify('Saved to Profiles');
    } catch (e) {
      notify('$e');
    }
  }

  Future<void> preference(String name, dynamic value) async {
    try {
      final updated = await engine.call({
        'cmd': 'preference',
        'name': name,
        'value': value,
      });
      if (mounted) setState(() => library = updated);
    } catch (e) {
      notify('$e');
    }
  }

  Widget settings() {
    final protected = List<String>.from(
      library['preferences']?['protected'] ?? [],
    );

    return ListView(
      padding: const EdgeInsets.all(28),
      children: [
        Text('Preferences', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 24),
        const Text('Appearance'),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: SegmentedButton<ThemeMode>(
            segments: [
              for (final t in ThemeMode.values)
                ButtonSegment(value: t, label: Text(t.name)),
            ],
            selected: {widget.mode},
            onSelectionChanged: (s) async {
              widget.change(s.first);
              try {
                await engine.call({
                  'cmd': 'preference',
                  'name': 'theme',
                  'value': s.first.name,
                });
              } catch (e) {
                notify('$e');
              }
            },
          ),
        ),
        const SizedBox(height: 28),
        const Divider(),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Protected folders'),
          subtitle: const Text(
            'Scan these locations, but prevent recycling files or merging into them.',
          ),
          trailing: OutlinedButton(
            onPressed: () async {
              final folder = await getDirectoryPath();
              if (folder != null) {
                await preference('protected', [...protected, folder]);
              }
            },
            child: const Text('Protect folder'),
          ),
        ),
        for (final path in protected)
          ListTile(
            leading: const Icon(Icons.lock_outline),
            title: Text(path),
            trailing: IconButton(
              tooltip: 'Remove protection',
              icon: const Icon(Icons.close),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Remove folder protection?'),
                    content: Text(path),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Remove protection'),
                      ),
                    ],
                  ),
                );
                if (ok == true) {
                  await preference(
                    'protected',
                    protected.where((entry) => entry != path).toList(),
                  );
                }
              },
            ),
          ),
        const Divider(),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Fingerprint cache'),
          subtitle: const Text(
            'Clearing cached hashes makes the next scan read candidates again. Scan history stays available.',
          ),
          trailing: OutlinedButton(
            onPressed: () async {
              try {
                await run({'cmd': 'clear'});
                notify('Cache cleared');
              } catch (e) {
                notify('$e');
              }
            },
            child: const Text('Clear cache'),
          ),
        ),
        const Divider(),
        const SizedBox(height: 24),
        const Text(
          'All scans and reports stay on this computer. Links, system folders, managed libraries and offline placeholders are excluded. Review files before moving them to the system bin.',
        ),
        const SizedBox(height: 20),
        SelectableText(engine.db),
        const SizedBox(height: 36),
        const Text('Echo   ·   0.1.0'),
      ],
    );
  }

  Widget profiles() {
    final items = library['profiles'] as List? ?? [];
    return ListView(
      padding: const EdgeInsets.all(28),
      children: [
        Text('Profiles', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 18),
        if (items.isEmpty)
          const Text(
            'Use Save settings on the scan page to reuse folders, filters and resource preferences.',
          ),
        for (final item in items)
          ListTile(
            leading: const Icon(Icons.bookmark_outline),
            title: Text(item['name']),
            subtitle: Text((item['options']['roots'] as List).join('  ·  ')),
            onTap: () => load(item['options']),
            trailing: IconButton(
              tooltip: 'Remove profile',
              icon: const Icon(Icons.close),
              onPressed: () async {
                try {
                  final value = await engine.call({
                    'cmd': 'profile',
                    'name': item['name'],
                  });
                  if (mounted) setState(() => library = value);
                } catch (e) {
                  notify('$e');
                }
              },
            ),
          ),
      ],
    );
  }

  Widget body() => switch (page) {
    'New scan' => ScanHome(
      key: ValueKey(generation),
      options: options,
      onChanged: (v) => setState(() => options = v),
      onScan: scan,
      onSave: save,
    ),
    'Review' => Review(
      key: ValueKey(result!['id']),
      summary: result!,
      engine: engine,
      run: run,
      notify: notify,
      compareFolders: (pair) => setState(() {
        folderPair = pair;
        page = 'Compare';
      }),
      onFinished: () {
        load(result!['options']);
        setState(() => result = null);
        refresh();
      },
    ),
    'Compare' => DefaultTabController(
      length: 2,
      child: Column(
        children: [
          const TabBar(
            tabs: [
              Tab(text: 'Folders'),
              Tab(text: 'Files'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                FolderCompare(
                  run: run,
                  notify: notify,
                  initialLeft: folderPair?['left'],
                  initialRight: folderPair?['right'],
                ),
                FileCompare(run: run, notify: notify),
              ],
            ),
          ),
        ],
      ),
    ),
    'Profiles' => profiles(),
    'Preferences' => settings(),
    _ => History(
      engine: engine,
      load: load,
      notify: notify,
      open: (data) => setState(() {
        result = data;
        page = 'Review';
      }),
    ),
  };
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).width < 1000;
    final entries = [
      ('New scan', Icons.create_new_folder_outlined),
      if (result != null) ('Review', Icons.file_copy_outlined),
      ('Compare', Icons.compare_arrows_rounded),
      ('History', Icons.history),
      ('Profiles', Icons.bookmarks_outlined),
      ('Preferences', Icons.tune_outlined),
    ];
    void go(String label) {
      if (busy == null) {
        setState(() {
          if (label != 'Compare') folderPair = null;
          page = label;
        });
      }
    }

    return Scaffold(
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyN, meta: true): () =>
              go('New scan'),
          const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
              go('New scan'),
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (busy != null) invoke({'cmd': 'cancel'});
          },
        },
        child: Focus(
          autofocus: true,
          child: Stack(
            children: [
              Row(
                children: [
                  Material(
                    color: c.surfaceContainerLow,
                    child: SizedBox(
                      width: compact ? 66 : 179,
                      child: ListView(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 24,
                        ),
                        children: [
                          Row(
                            mainAxisAlignment: compact
                                ? MainAxisAlignment.center
                                : MainAxisAlignment.start,
                            children: [
                              if (!compact) const SizedBox(width: 8),
                              Image.asset(
                                'assets/mark.png',
                                width: 39,
                                height: 39,
                              ),
                              if (!compact) ...[
                                const SizedBox(width: 9),
                                const Flexible(
                                  child: Text(
                                    'Echo',
                                    maxLines: 1,
                                    overflow: TextOverflow.fade,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 23,
                                      letterSpacing: -.7,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 30),
                          for (final (name, icon) in entries) ...[
                            if (name == 'Preferences')
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 14),
                                child: Divider(),
                              ),
                            Padding(
                              padding: const EdgeInsets.only(bottom: 5),
                              child: compact
                                  ? IconButton(
                                      tooltip: name,
                                      isSelected: page == name,
                                      style: IconButton.styleFrom(
                                        backgroundColor: page == name
                                            ? c.primaryContainer
                                            : null,
                                      ),
                                      onPressed: () => go(name),
                                      icon: Icon(icon),
                                    )
                                  : ListTile(
                                      selected: page == name,
                                      selectedTileColor: c.secondaryContainer,
                                      leading: Icon(icon, size: 20),
                                      title: Text(
                                        name,
                                        style: TextStyle(
                                          fontWeight: page == name
                                              ? FontWeight.w600
                                              : FontWeight.w400,
                                          fontSize: 14,
                                        ),
                                      ),
                                      onTap: () => go(name),
                                    ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: startupError == null
                        ? body()
                        : Center(
                            child: SelectableText(
                              'Could not open the local database.\n$startupError',
                            ),
                          ),
                  ),
                ],
              ),
              if (busy != null)
                Positioned.fill(
                  child: Material(
                    color: c.surface,
                    child: Center(
                      child: ScanProgress(
                        operation: busy!,
                        status: status,
                        onPause: () => invoke({'cmd': 'pause'}),
                        onCancel: () => invoke({'cmd': 'cancel'}),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class History extends StatefulWidget {
  const History({
    super.key,
    required this.engine,
    required this.load,
    required this.open,
    required this.notify,
  });
  final Engine engine;
  final ValueChanged<Data> load, open;
  final ValueChanged<String> notify;
  @override
  State<History> createState() => _HistoryState();
}

class _HistoryState extends State<History> {
  bool operations = false;
  int offset = 0;
  List<Data> rows = [];
  @override
  void initState() {
    super.initState();
    fetch();
  }

  Future<void> fetch() async {
    final flag = operations;
    try {
      final data = await widget.engine.call({
        'cmd': flag ? 'history' : 'library',
        'offset': offset,
      });
      if (mounted && flag == operations) {
        setState(
          () => rows = (data[flag ? 'rows' : 'scans'] as List).cast<Data>(),
        );
      }
    } catch (e) {
      widget.notify('$e');
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(28),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('History', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 16),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Scans')),
            ButtonSegment(value: true, label: Text('Cleanup & merges')),
          ],
          selected: {operations},
          onSelectionChanged: (s) {
            setState(() {
              operations = s.first;
              offset = 0;
              rows = [];
            });
            fetch();
          },
        ),
        const SizedBox(height: 16),
        Expanded(
          child: rows.isEmpty
              ? const Center(child: Text('No entries here yet.'))
              : ListView.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const Divider(),
                  itemBuilder: (context, i) {
                    final v = rows[i];
                    final date = when(v['created'] * 1000);
                    if (operations) {
                      return ListTile(
                        title: Text("${v['kind']}  ·  ${v['state']}"),
                        subtitle: SelectableText(
                          "$date\n${v['path']}\n${v['other']}",
                        ),
                      );
                    }
                    return ListTile(
                      title: Text(
                        (v['options']['roots'] as List).join('   ·   '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        "$date   ·   ${v['state']}   ·   ${v['stats']['files'] ?? 0} files",
                      ),
                      trailing: Wrap(
                        children: [
                          if (v['state'] == 'Complete')
                            TextButton(
                              onPressed: () async {
                                try {
                                  widget.open(
                                    await widget.engine.call({
                                      'cmd': 'overview',
                                      'id': v['id'],
                                    }),
                                  );
                                } catch (e) {
                                  widget.notify('$e');
                                }
                              },
                              child: const Text('Review'),
                            ),
                          TextButton(
                            onPressed: () => widget.load(v['options']),
                            child: const Text('Reuse settings'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        Row(
          children: [
            TextButton(
              onPressed: offset == 0
                  ? null
                  : () {
                      offset -= 100;
                      fetch();
                    },
              child: const Text('Previous'),
            ),
            TextButton(
              onPressed: rows.length < 100
                  ? null
                  : () {
                      offset += 100;
                      fetch();
                    },
              child: const Text('Next'),
            ),
          ],
        ),
      ],
    ),
  );
}
