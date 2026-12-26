import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';

import 'home.dart' show folderLabel;

Color comparisonAccent(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xffabc4ff)
    : const Color(0xff002fa7);

String itemName(String path) => folderLabel(path);

/// Each side accepts exactly one item. The engine still validates both inputs.
class ComparePair extends StatefulWidget {
  const ComparePair({
    super.key,
    required this.left,
    required this.right,
    required this.pick,
    required this.changed,
    required this.notify,
    required this.busy,
    this.files = false,
    this.leftDetail,
    this.rightDetail,
  });
  final String? left, right, leftDetail, rightDetail;
  final Future<String?> Function() pick;
  final void Function(String?, String?) changed;
  final ValueChanged<String> notify;
  final bool busy, files;

  @override
  State<ComparePair> createState() => _ComparePairState();
}

class _ComparePairState extends State<ComparePair> {
  bool? hovering;
  bool selecting = false;

  Future<void> choose(bool first, [List<String>? dropped]) async {
    if (selecting ||
        widget.busy ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    setState(() {
      selecting = true;
      hovering = null;
    });
    try {
      String? path;
      if (dropped == null) {
        path = await widget.pick();
      } else {
        final type = widget.files
            ? FileSystemEntityType.file
            : FileSystemEntityType.directory;
        if (dropped.length != 1 ||
            await FileSystemEntity.type(dropped.single, followLinks: false) !=
                type) {
          if (mounted) {
            widget.notify(
              widget.files ? 'Drop one file here.' : 'Drop one folder here.',
            );
          }
          return;
        }
        path = dropped.single;
      }
      if (!mounted ||
          widget.busy ||
          path == null ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      widget.changed(first ? path : widget.left, first ? widget.right : path);
    } catch (error) {
      if (mounted) widget.notify(error.toString());
    } finally {
      if (mounted) setState(() => selecting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final accent = comparisonAccent(context);
    final enabled = !selecting && !widget.busy;
    final noun = widget.files ? 'file' : 'folder';
    Widget side(bool first) {
      final path = first ? widget.left : widget.right;
      final role = widget.files
          ? (first ? 'First file' : 'Second file')
          : (first ? 'Source' : 'Destination');
      final detail = first ? widget.leftDetail : widget.rightDetail;
      final over = hovering == first;
      return DropTarget(
        enable: enabled,
        onDragEntered: (_) => setState(() => hovering = first),
        onDragExited: (_) => setState(() => hovering = null),
        onDragDone: (details) =>
            choose(first, [for (final f in details.files) f.path]),
        child: Tooltip(
          message: path == null ? 'Choose $noun' : 'Change $noun\n$path',
          child: OutlinedButton(
            onPressed: enabled ? () => choose(first) : null,
            style: OutlinedButton.styleFrom(
              alignment: Alignment.centerLeft,
              padding: EdgeInsets.symmetric(
                horizontal: 14,
                vertical: path == null ? 24 : 12,
              ),
              foregroundColor: accent,
              backgroundColor: over ? accent.withValues(alpha: .12) : c.surface,
              side: BorderSide(color: over ? accent : c.outlineVariant),
            ),
            child: Row(
              children: [
                Icon(
                  widget.files
                      ? Icons.insert_drive_file_rounded
                      : Icons.folder_rounded,
                  size: path == null ? 42 : 32,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            role,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: accent,
                            ),
                          ),
                          if (detail != null)
                            Flexible(
                              child: Text(
                                '  ·  $detail',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelMedium,
                              ),
                            ),
                        ],
                      ),
                      Text(
                        path == null ? 'Choose $noun' : itemName(path),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(
                        path ?? 'or drop a $noun here',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  path == null ? Icons.add_circle_outline : Icons.unfold_more,
                  size: 18,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, size) {
        final compact = size.maxWidth < 470;
        final swap = IconButton(
          tooltip: widget.files ? 'Swap files' : 'Swap source and destination',
          onPressed: !enabled || widget.left == widget.right
              ? null
              : () => widget.changed(widget.right, widget.left),
          icon: Icon(compact ? Icons.swap_vert : Icons.swap_horiz),
        );
        if (compact) {
          return Column(children: [side(true), swap, side(false)]);
        }
        return Row(
          children: [
            Expanded(child: side(true)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: swap,
            ),
            Expanded(child: side(false)),
          ],
        );
      },
    );
  }
}
