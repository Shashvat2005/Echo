import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'engine.dart';
import 'review.dart' show space;

List<String> _strings(dynamic value) =>
    value is List ? value.map((e) => e.toString()).toList() : <String>[];
int _number(Data data, String key) => (data[key] as num?)?.toInt() ?? 0;
List<Map> _components(Data archive) => archive['components'] is List
    ? (archive['components'] as List).whereType<Map>().toList()
    : <Map>[];

/// Information about archive contents and project-supplied restore commands.
class VaultGuide extends StatefulWidget {
  const VaultGuide({super.key, required this.archive});
  final Data archive;

  @override
  State<VaultGuide> createState() => _VaultGuideState();
}

class _VaultGuideState extends State<VaultGuide> {
  final controller = ScrollController();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final archive = widget.archive;
    final components = _components(archive);
    final warnings = _strings(archive['warnings']);
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: Scrollbar(
        controller: controller,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: controller,
          padding: const EdgeInsets.only(right: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Restore information',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              const Text(
                'Commands come from the project and may be untrusted. Review them before running them.',
              ),
              if (warnings.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('Warnings', style: Theme.of(context).textTheme.titleSmall),
                for (final warning in warnings) Text('• $warning'),
              ],
              const SizedBox(height: 16),
              Text('Components', style: Theme.of(context).textTheme.titleSmall),
              if (components.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('No component information available.'),
                ),
              for (final component in components) ...[
                const SizedBox(height: 12),
                SelectableText(
                  component['path']?.toString().isNotEmpty == true
                      ? component['path'].toString()
                      : 'Project root',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                if (_strings(component['technologies']).isNotEmpty)
                  Text(_strings(component['technologies']).join(' · ')),
                if (_strings(component['versions']).isNotEmpty)
                  Text(
                    'Versions: ${_strings(component['versions']).join(' · ')}',
                  ),
                for (final command in _strings(component['commands']))
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: SelectableText(command)),
                      IconButton(
                        tooltip: 'Copy command',
                        onPressed: () =>
                            Clipboard.setData(ClipboardData(text: command)),
                        icon: const Icon(Icons.copy, size: 18),
                      ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Archive inventory. All archive operations are supplied by the caller.
class VaultLibrary extends StatelessWidget {
  const VaultLibrary({
    super.key,
    required this.archives,
    required this.onImport,
    required this.onVerify,
    required this.onRestore,
    required this.onForget,
    required this.onReveal,
  });
  final List<Data> archives;
  final VoidCallback onImport;
  final ValueChanged<Data> onVerify;
  final ValueChanged<Data> onRestore;
  final ValueChanged<Data> onForget;
  final ValueChanged<String> onReveal;

  void _details(BuildContext context, Data archive) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(archive['name']?.toString() ?? 'Archive'),
        content: SizedBox(
          width: 560,
          height: 350,
          child: VaultGuide(archive: archive),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Archive library',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              FilledButton.icon(
                onPressed: onImport,
                icon: const Icon(Icons.add),
                label: const Text('Import ZIP'),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: archives.isEmpty
              ? const Center(
                  child: Text('No archives yet. Import a ZIP to add one.'),
                )
              : ListView.separated(
                  itemCount: archives.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final archive = archives[index];
                    final name = archive['name']?.toString() ?? 'Archive';
                    final path = archive['path']?.toString() ?? '';
                    final original = _number(archive, 'original');
                    final size = _number(archive, 'size');
                    final delta = original - size;
                    final technologies = <String>{
                      for (final component in _components(archive))
                        ..._strings(component['technologies']),
                    };
                    final verified = archive['verified'] == true;
                    return InkWell(
                      onTap: () => _details(context, archive),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              verified
                                  ? Icons.verified_outlined
                                  : Icons.inventory_2_outlined,
                              size: 22,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    name,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleSmall,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    path,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 14,
                                    runSpacing: 4,
                                    children: [
                                      Text(
                                        technologies.isEmpty
                                            ? 'Framework unknown'
                                            : technologies.join(' · '),
                                      ),
                                      Text('Original ${space(original)}'),
                                      Text('ZIP ${space(size)}'),
                                      Text(
                                        delta >= 0
                                            ? '${space(delta)} smaller'
                                            : '${space(-delta)} larger',
                                      ),
                                      Text(
                                        archive['date']?.toString() ??
                                            'Date unknown',
                                      ),
                                      Text(
                                        verified
                                            ? 'Verified at last check'
                                            : 'Not verified',
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            PopupMenuButton<String>(
                              tooltip: 'Actions for $name',
                              onSelected: (value) {
                                switch (value) {
                                  case 'details':
                                    _details(context, archive);
                                    break;
                                  case 'verify':
                                    onVerify(archive);
                                    break;
                                  case 'restore':
                                    onRestore(archive);
                                    break;
                                  case 'reveal':
                                    onReveal(path);
                                    break;
                                  case 'forget':
                                    onForget(archive);
                                    break;
                                }
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                  value: 'details',
                                  child: Text('Details'),
                                ),
                                PopupMenuItem(
                                  value: 'verify',
                                  child: Text('Verify'),
                                ),
                                PopupMenuItem(
                                  value: 'restore',
                                  child: Text('Restore'),
                                ),
                                PopupMenuItem(
                                  value: 'reveal',
                                  child: Text('Reveal'),
                                ),
                                PopupMenuItem(
                                  value: 'forget',
                                  child: Text('Forget'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
