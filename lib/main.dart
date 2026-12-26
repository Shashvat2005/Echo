import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'compare.dart' show FolderCompare;
import 'engine.dart';
import 'scan_benchmark.dart';
import 'design.dart';
import 'file_compare.dart';
import 'home.dart';
import 'review.dart';
import 'vault.dart';

ScanBenchmark? _benchmark;

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  _benchmark = await ScanBenchmark.fromArguments(arguments);
  final support = _benchmark?.output ?? await getApplicationSupportDirectory();
  final engine = await Engine.inDirectory(support);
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
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Echo',
    debugShowCheckedModeBanner: false,
    theme: EchoDesign.theme(Brightness.light),
    darkTheme: EchoDesign.theme(Brightness.dark),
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
  Data options = {...defaultOptions}, library = {};
  final status = ValueNotifier<Data>({});
  String query = '';
  Data? result;
  String? busy;
  Data? folderPair;
  bool recovering = false;
  Object? startupError;
  Timer? timer, scheduler;
  int generation = 0;
  Engine get engine => ref.read(engineProvider);
  @override
  void initState() {
    super.initState();
    final benchmark = _benchmark;
    if (benchmark != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => measure(benchmark));
      return;
    }
    start();
    scheduler = Timer.periodic(
      const Duration(minutes: 1),
      (_) => runScheduled(),
    );
  }

  @override
  void dispose() {
    scheduler?.cancel();
    timer?.cancel();
    status.dispose();
    super.dispose();
  }

  void notify(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Widget recovery() {
    final corrupt = startupError is CorruptIndex;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(24),
          children: [
            Text(
              'Unable to open the local index',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            SelectableText('${engine.db}\n$startupError'),
            if (corrupt)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'The database is damaged. A new index preserves the previous files on disk. Recreate your protected folders and profiles before using cleanup.',
                ),
              ),
            Wrap(
              spacing: 12,
              children: [
                OutlinedButton(
                  onPressed: recovering ? null : start,
                  child: const Text('Retry'),
                ),
                if (corrupt)
                  FilledButton(
                    onPressed: recovering
                        ? null
                        : () async {
                            setState(() => recovering = true);
                            try {
                              await engine.recover();
                              await start();
                            } catch (e) {
                              notify('$e');
                            } finally {
                              if (mounted) setState(() => recovering = false);
                            }
                          },
                    child: const Text('Start a new index'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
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
      if (mounted) setState(() => startupError = e);
    }
  }

  Future<Data> run(Data args) async {
    if (busy != null) throw StateError('An operation is already in progress');
    setState(() {
      busy = args['cmd'];
      status.value = {};
    });
    timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (mounted) status.value = invoke({'cmd': 'status'});
    });
    try {
      return await engine.call(args);
    } finally {
      timer?.cancel();
      if (mounted) setState(() => busy = null);
    }
  }

  static const desktop = MethodChannel('echo/files');
  Future<void> completed(Data output) async {
    if (library['preferences']?['notifications'] != true) return;
    try {
      await desktop.invokeMethod(
        'notice',
        "${output['stats']['files']} files scanned · ${output['groups']} duplicate groups",
      );
    } catch (e) {
      notify('Unable to show notification. $e');
    }
  }

  Future<void> accessProfile(Data item) async {
    final Data config = item['options'];
    if (!Platform.isMacOS || config['bookmarks'] == null) return;
    await desktop.invokeMethod<void>('accessFolders', {
      'name': item['name'],
      'roots': config['roots'],
      'saved': config['bookmarks'],
    });
  }

  Future<void> useProfile(Data item) async {
    try {
      await accessProfile(item);
      if (mounted) load(item['options']);
    } catch (_) {
      notify('Reconnect the drive or choose the folders again in New scan.');
    }
  }

  Future<void> runScheduled() async {
    if (!mounted || busy != null || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final int? next = library['preferences']?['schedule']?['next'];
    if (next == null || next > DateTime.now().millisecondsSinceEpoch ~/ 1000) {
      return;
    }
    try {
      final name = library['preferences']['schedule']['profile'];
      final profile = (library['profiles'] as List)
          .cast<Data>()
          .where((p) => p['name'] == name)
          .firstOrNull;
      if (profile != null) await accessProfile(profile);
      if (!mounted ||
          busy != null ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final value = await run({'cmd': 'scheduled'});
      if (value['state'] == 'Complete') {
        await completed(value);
        notify('Scheduled scan complete. Results are in History.');
      } else if (value['state'] == 'Cancelled') {
        notify('Scheduled scan stopped.');
      }
    } catch (e) {
      notify('Scheduled scan failed. $e');
    } finally {
      if (mounted) await refresh();
    }
  }

  Future<void> measure(ScanBenchmark test) async {
    final clock = Stopwatch()..start();
    if (test.mode == 'discovery') {
      final report = await engine.call({
        'cmd': 'discover',
        'options': test.options,
      });
      await test.finish(report, clock);
      return;
    }
    await start();
    if (!mounted || startupError != null) exit(2);
    setState(() => options = test.options);
    await scan();
    await WidgetsBinding.instance.endOfFrame;
    if (result == null) exit(3);
    await test.finish(
      result!['stats']['diagnostics'],
      clock,
      groups: result!['groups'],
    );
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
        await completed(value);
      } else {
        notify(
          'Scan stopped. Choose Reuse settings in History to start again.',
        );
      }
      await refresh();
    } catch (e) {
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Scan could not finish'),
            content: Text(
              '$e\n\nReconnect any missing drive, check folder permissions and choose the location again.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Back to folders'),
              ),
            ],
          ),
        );
      }
      if (mounted) await refresh();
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
      options = {...defaultOptions, ...config}..remove('bookmarks');
      generation++;
      page = 'New scan';
    });
  }

  Future<void> save() async {
    var remember = false;
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) {
        String value = '';
        return AlertDialog(
          title: const Text('Save scan profile'),
          content: SizedBox(
            width: 410,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  autofocus: true,
                  decoration: const InputDecoration(hintText: 'Profile name'),
                  onChanged: (s) => value = s,
                  onSubmitted: (s) => Navigator.pop(ctx, s),
                ),
                if (Platform.isMacOS && (options['roots'] as List).isNotEmpty)
                  StatefulBuilder(
                    builder: (context, update) => CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: remember,
                      onChanged: (v) => update(() => remember = v ?? false),
                      title: const Text('Remember read access on this Mac'),
                      subtitle: const Text(
                        'Allow future scans of these folders. File changes may require choosing them again.',
                      ),
                    ),
                  ),
              ],
            ),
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
      final saved = remember
          ? await desktop.invokeMapMethod<String, String>(
              'rememberFolders',
              options['roots'],
            )
          : null;
      if (remember &&
          (saved == null ||
              saved.length != (options['roots'] as List).length)) {
        throw StateError('Select the scan folders again before saving.');
      }
      if (!mounted) return;
      final value = await engine.call({
        'cmd': 'profile',
        'name': name,
        'options': {...options, 'bookmarks': ?saved},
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
    final Data presets =
        library['preferences']?['presets'] ?? <String, dynamic>{};
    final schedule = library['preferences']?['schedule'];
    final schedules = (library['profiles'] as List? ?? []).where(
      (p) => (p['options']['roots'] as List).isNotEmpty,
    );

    final protected = List<String>.from(
      library['preferences']?['protected'] ?? [],
    );

    bool matches(String keywords) =>
        keywords.toLowerCase().contains(query.trim().toLowerCase());
    final sections = <String, List<Widget>>{
      'Appearance theme dark light system': [
        Text('Appearance', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: SegmentedButton<ThemeMode>(
            segments: [
              for (final t in ThemeMode.values)
                ButtonSegment(
                  value: t,
                  label: Text(
                    '${t.name[0].toUpperCase()}${t.name.substring(1)}',
                  ),
                ),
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
      ],
      'Protected folders safety lock prevent removal ${protected.join(' ')}': [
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
      ],
      'Scheduled scan automatic hourly daily weekly': [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Scheduled scan'),
          subtitle: Text(
            schedule == null
                ? 'Off · Runs while Echo is open. Scans never perform cleanup.'
                : "${schedule['profile']} · every ${schedule['hours']} hours · next ${when(schedule['next'] * 1000)} while Echo is open",
          ),
          trailing: PopupMenuButton<Data>(
            tooltip: 'Choose profile and frequency',
            onSelected: (v) => preference('schedule', v.isEmpty ? null : v),
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: <String, dynamic>{},
                child: Text('Off'),
              ),
              if (schedules.isEmpty)
                const PopupMenuItem(
                  enabled: false,
                  child: Text('Save a profile with folders first'),
                ),
              for (final profile in schedules)
                for (final interval in [
                  (1, 'Hourly'),
                  (24, 'Daily'),
                  (168, 'Weekly'),
                ])
                  PopupMenuItem(
                    value: {'profile': profile['name'], 'hours': interval.$1},
                    child: Text("${profile['name']} · ${interval.$2}"),
                  ),
            ],
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Text('Choose schedule ▾'),
            ),
          ),
        ),
      ],
      if (presets.isNotEmpty)
        'Selection presets rules ${presets.keys.join(' ')}': [
          const Text('Selection presets'),
          for (final name in presets.keys)
            ListTile(
              title: Text(name),
              subtitle: Text(
                "${presets[name]['scope']} · Keep ${presets[name]['rule']}",
              ),
              trailing: IconButton(
                tooltip: 'Remove preset',
                icon: const Icon(Icons.close),
                onPressed: () =>
                    preference('presets', {...presets}..remove(name)),
              ),
            ),
        ],
      'Desktop notifications alerts': [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Desktop notifications'),
          subtitle: const Text(
            'Show local scan completion notices without filenames.',
          ),
          value: library['preferences']?['notifications'] == true,
          onChanged: (enabled) async {
            try {
              if (enabled &&
                  await desktop.invokeMethod<bool>('requestNotices', 'Echo') !=
                      true) {
                notify('Desktop notifications are unavailable.');
                return;
              }
              await preference('notifications', enabled);
            } catch (e) {
              notify('Could not change notifications. $e');
            }
          },
        ),
      ],
      'Fingerprint cache clear storage index': [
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
      ],
      'About Echo privacy database location local index storage': [
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Local data and privacy'),
          subtitle: const Text('Echo 0.4.0 (7)  ·  Show index location'),
          children: [
            const Text(
              'Scans stay on this computer. The index includes paths and fingerprints. Managed libraries, links and offline placeholders are excluded.',
            ),
            const SizedBox(height: 12),
            SelectableText(engine.db),
          ],
        ),
      ],
    };
    final visible = sections.entries.where((e) => matches(e.key));
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: Padding(
          padding: const EdgeInsets.all(EchoDesign.gutter),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Preferences',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                  ),
                  SizedBox(
                    width: 252,
                    child: TextField(
                      onChanged: (v) => setState(() => query = v),
                      decoration: const InputDecoration(
                        hintText: 'Search preferences',
                        prefixIcon: Icon(Icons.search_rounded, size: 18),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              Expanded(
                child: visible.isEmpty
                    ? const EmptyView(
                        Icons.search_off,
                        'No matching preferences',
                        'Try “folders”, “theme” or “schedule”.',
                      )
                    : ListView(
                        key: ValueKey(query),
                        children: [
                          for (final section in visible) ...[
                            ...section.value,
                            const SizedBox(height: 12),
                            const Divider(),
                            const SizedBox(height: 12),
                          ],
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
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
          EmptyView(
            Icons.bookmarks_outlined,
            'Save your first scan profile',
            'Choose folders and filters in New scan, then use Save settings.',
            action: OutlinedButton(
              onPressed: () => setState(() => page = 'New scan'),
              child: const Text('Choose folders'),
            ),
          ),
        for (final item in items)
          ListTile(
            leading: Icon(
              Icons.bookmark_outline,
              color: Theme.of(context).colorScheme.primary,
            ),
            shape: const Border(bottom: BorderSide.none),
            title: Text(item['name']),
            subtitle: Text((item['options']['roots'] as List).join('  ·  ')),
            onTap: () => useProfile(item),
            trailing: IconButton(
              tooltip: 'Remove profile',
              icon: const Icon(Icons.close),
              onPressed: () async {
                try {
                  if (await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Remove profile?'),
                              content: Text(
                                "${item['name']} and any attached schedule will be removed. Your files stay in place.",
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('Cancel'),
                                ),
                                FilledButton(
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: const Text('Remove profile'),
                                ),
                              ],
                            ),
                          ) !=
                          true ||
                      !mounted) {
                    return;
                  }
                  final value = await engine.call({
                    'cmd': 'profile',
                    'name': item['name'],
                  });
                  if (mounted) setState(() => library = value);
                  if (Platform.isMacOS &&
                      item['options']['bookmarks'] != null) {
                    await desktop.invokeMethod<void>(
                      'releaseFolders',
                      item['name'],
                    );
                  }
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
    'Project Vault' => ProjectVault(engine: engine, run: run, notify: notify),
    'New scan' => ScanHome(
      key: ValueKey(generation),
      options: options,
      onChanged: (v) => setState(() => options = v),
      onScan: scan,
      onSave: save,
      recent: (library['scans'] as List? ?? []).cast<Data>().take(3).toList(),
      onReuse: load,
    ),
    'Review' => Review(
      key: ValueKey(result!['id']),
      summary: result!,
      engine: engine,
      run: run,
      notify: notify,
      protected: List<String>.from(library['preferences']?['protected'] ?? []),
      presets: library['preferences']?['presets'] ?? <String, dynamic>{},
      savePresets: (v) => preference('presets', v),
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
              Tab(text: 'Folders & merge'),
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
    final compact =
        MediaQuery.sizeOf(context).width < 980 ||
        MediaQuery.textScalerOf(context).scale(14) > 18;
    final entries = [
      ('New scan', Icons.create_new_folder_outlined),
      if (result != null) ('Review', Icons.file_copy_outlined),
      ('Compare', Icons.compare_arrows_rounded),
      ('Project Vault', Icons.inventory_2_outlined),
      ('History', Icons.history),
      ('Profiles', Icons.bookmarks_outlined),
      ('Preferences', Icons.tune_outlined),
    ];
    void go(String label) {
      if (busy == null) {
        setState(() {
          if (label != 'Compare') folderPair = null;
          if (page != label) query = '';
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
              ExcludeFocus(
                excluding: busy != null,
                child: ExcludeSemantics(
                  excluding: busy != null,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      NavigationPanel(
                        compact: compact,
                        entries: entries,
                        page: page,
                        go: go,
                      ),
                      const VerticalDivider(width: 1),
                      Expanded(
                        child: startupError == null ? body() : recovery(),
                      ),
                    ],
                  ),
                ),
              ),
              if (busy != null)
                Positioned.fill(
                  child: Material(
                    color: c.surface,
                    child: Center(
                      child: ValueListenableBuilder<Data>(
                        valueListenable: status,
                        builder: (_, value, _) => busy!.startsWith('vault')
                            ? VaultProgress(
                                status: value,
                                cancel: () => invoke({'cmd': 'cancel'}),
                              )
                            : ScanProgress(
                                operation: busy!,
                                status: value,
                                onPause: () => invoke({'cmd': 'pause'}),
                                onCancel: () => invoke({'cmd': 'cancel'}),
                              ),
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
  bool operations = false, loading = true;
  Future<void> restoreCopy(Data row) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restore a verified copy?'),
        content: SizedBox(
          width: 490,
          child: SingleChildScrollView(
            child: SelectableText(
              "Echo will recheck the retained file and copy its contents to the original path. Existing files are never replaced.\n\nFrom\n${row['other']}\n\nTo\n${row['path']}\n\nThe original stays in $bin. Use $bin to recover its original permissions and metadata.",
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Restore copy'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    setState(() => loading = true);
    try {
      final result = await widget.engine.call({
        'cmd': 'restoreCopy',
        'id': row['id'],
        'path': row['path'],
        'other': row['other'],
        'confirmed': true,
      });
      if (mounted) {
        widget.notify(
          result['completed'] == true
              ? 'Verified copy restored.'
              : 'Copy could not be restored. Check the latest history entry.',
        );
      }
    } catch (e) {
      if (mounted) widget.notify('$e');
    } finally {
      if (mounted) await fetch();
    }
  }

  int request = 0;
  int offset = 0;
  List<Data> rows = [];
  @override
  void initState() {
    super.initState();
    fetch();
  }

  Future<void> fetch() async {
    final flag = operations;
    final serial = ++request;
    setState(() => loading = true);
    try {
      final data = await widget.engine.call({
        'cmd': flag ? 'history' : 'library',
        'offset': offset,
      });
      if (mounted && serial == request) {
        setState(
          () => rows = (data[flag ? 'rows' : 'scans'] as List).cast<Data>(),
        );
      }
    } catch (e) {
      widget.notify('$e');
    } finally {
      if (mounted && serial == request) setState(() => loading = false);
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
            ButtonSegment(value: true, label: Text('File operations')),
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
        if (operations)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Text(
              'To restore a recycled file, find its name in $bin and choose ${bin == 'Trash' ? 'Put Back' : 'Restore'}. Check both paths for interrupted operations.',
            ),
          ),
        Expanded(
          child: loading
              ? const Align(
                  alignment: Alignment.topCenter,
                  child: LinearProgressIndicator(),
                )
              : rows.isEmpty
              ? EmptyView(
                  Icons.history_rounded,
                  offset > 0
                      ? 'End of history'
                      : operations
                      ? 'No file operations yet'
                      : 'No scans yet',
                  offset > 0
                      ? 'Go back to the previous page.'
                      : operations
                      ? 'Confirmed file moves and merge attempts appear here.'
                      : 'Choose folders in New scan to start your first search.',
                )
              : ListView.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const Divider(),
                  itemBuilder: (context, i) {
                    final v = rows[i];
                    final date = when(v['created'] * 1000);
                    if (operations) {
                      return ListTile(
                        title: Text("${v['kind']}  ·  ${v['state']}"),
                        trailing: v['canRestore'] == true
                            ? TextButton.icon(
                                icon: const Icon(Icons.restore),
                                label: const Text('Restore copy…'),
                                onPressed: () => restoreCopy(v),
                              )
                            : null,
                        leading: Icon(
                          v['state'] == 'Complete'
                              ? Icons.check_circle_outline
                              : Icons.warning_amber_rounded,
                        ),
                        subtitle: SelectableText(
                          "$date\n${v['path']}\n${v['kind'] == 'Recycle' ? 'Retained' : 'Destination'}   ${v['other']}",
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
              onPressed: loading || offset == 0
                  ? null
                  : () {
                      offset -= 100;
                      fetch();
                    },
              child: const Text('Previous'),
            ),
            TextButton(
              onPressed: loading || rows.length < 100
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

class NavigationPanel extends StatelessWidget {
  const NavigationPanel({
    super.key,
    required this.compact,
    required this.entries,
    required this.page,
    required this.go,
  });
  final bool compact;
  final List<(String, IconData)> entries;
  final String page;
  final ValueChanged<String> go;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    Widget item((String, IconData) entry) {
      final (name, icon) = entry;
      final selected = name == page;
      final fg = selected ? c.primary : c.onSurface;
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Semantics(
          selected: selected,
          button: true,
          child: Tooltip(
            message: compact ? name : '',
            child: AnimatedContainer(
              duration: EchoDesign.motion(context),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                color: selected ? c.primaryContainer : Colors.transparent,
                borderRadius: EchoDesign.radius,
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => go(name),
                  borderRadius: EchoDesign.radius,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: compact ? 0 : 12,
                      vertical: 10,
                    ),
                    child: Row(
                      mainAxisAlignment: compact
                          ? MainAxisAlignment.center
                          : MainAxisAlignment.start,
                      children: [
                        Icon(
                          icon,
                          size: 19,
                          color: selected ? fg : c.onSurfaceVariant,
                        ),
                        if (!compact) ...[
                          const SizedBox(width: 11),
                          Flexible(
                            child: Text(
                              name,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: fg,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Material(
      color: c.surfaceContainerLow,
      child: SizedBox(
        width: compact ? 64 : 184,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 20, 10, 12),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: compact
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  if (!compact) const SizedBox(width: 8),
                  Image.asset(
                    'assets/mark.png',
                    width: 35,
                    height: 35,
                    excludeFromSemantics: true,
                  ),
                  if (!compact) ...[
                    const SizedBox(width: 9),
                    Text(
                      'Echo',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 25),
              Expanded(
                child: ListView(
                  children: [
                    for (final e in entries.take(entries.length - 1)) ...[
                      if (e.$1 == 'History')
                        const Padding(
                          padding: EdgeInsets.symmetric(
                            vertical: 13,
                            horizontal: 9,
                          ),
                          child: Divider(),
                        ),
                      item(e),
                    ],
                  ],
                ),
              ),
              item(entries.last),
            ],
          ),
        ),
      ),
    );
  }
}
