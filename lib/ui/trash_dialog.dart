import 'package:material_ui/material_ui.dart';
import 'package:stormcenter_core/stormcenter_core.dart';

import '../state/workspace.dart';
import 'clipped_text.dart';
import 'dialogs.dart';
import 'style.dart';
import 'toast.dart';

/// The project's trash: what was deleted, to restore or to delete for
/// good. Deleting for good is only here: Claude can list and restore, never
/// purge.
Future<void> showTrashDialog(BuildContext context) {
  final ws = WorkspaceScope.read(context);
  return showDialog<void>(
    context: context,
    builder: (_) => WorkspaceScope(workspace: ws, child: const _TrashDialog()),
  );
}

class _TrashDialog extends StatefulWidget {
  const _TrashDialog();

  @override
  State<_TrashDialog> createState() => _TrashDialogState();
}

class _TrashDialogState extends State<_TrashDialog> {
  String? _error;

  static String _when(String iso) {
    final t = DateTime.tryParse(iso)?.toLocal();
    if (t == null) return iso;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  Future<void> _forever(List<TrashEntry> entries, {required bool all}) async {
    final ws = WorkspaceScope.read(context);
    final ok = await confirm(
      context,
      title: all ? 'Empty the trash?' : 'Delete "${entries.single.title}" for good?',
      message: all
          ? 'The ${entries.length} deletion(s) in the trash are erased from disk, files included. This cannot be undone.'
          : 'It is erased from disk${entries.single.count > 1 ? ' with the ${entries.single.count - 1} artifact(s) it held' : ''}, files included. This cannot be undone.',
      action: all ? 'Empty trash' : 'Delete for good',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      if (all) {
        ws.project.emptyTrash();
      } else {
        ws.project.deleteFromTrash(entries.single.name);
      }
      setState(() => _error = null);
    } on Exception catch (e) {
      setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final entries = ws.project.listTrash();
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.delete_outline_rounded, size: 20),
          const SizedBox(width: 8),
          const Text('Trash'),
          const Spacer(),
          if (entries.isNotEmpty)
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: scheme.error),
              onPressed: () => _forever(entries, all: true),
              icon: const Icon(Icons.delete_forever_rounded, size: 18),
              label: const Text('Empty trash'),
            ),
        ],
      ),
      content: SizedBox(
        width: 620,
        height: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Deleted artifacts wait here with their relations, comments and files. '
              'Restoring puts them back where they were, their board and Kanban cards too.',
              style: muted,
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(fontSize: 12, color: scheme.error)),
            ],
            const SizedBox(height: 12),
            Expanded(
              child: entries.isEmpty
                  ? Center(child: Text('The trash is empty.', style: muted))
                  : ListView.separated(
                      itemCount: entries.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, i) {
                        final e = entries[i];
                        return ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                          leading: Icon(kindIcon(e.kind), size: 18, color: kindColor(e.kind) ?? scheme.onSurfaceVariant),
                          title: ClippedText(e.title, maxLines: 1),
                          subtitle: Text(
                            [
                              'Deleted ${_when(e.deleted)}',
                              if (e.count > 1) 'with ${e.count - 1} inside',
                              e.id,
                            ].join(' · '),
                            style: muted,
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton.icon(
                                onPressed: () {
                                  final back = ws.mutate(label: 'Restore', (p) => p.restoreFromTrash(e.name));
                                  if (back != null && context.mounted) {
                                    showToast(context, 'Restored "${e.title}"${back.length > 1 ? ' and ${back.length - 1} inside' : ''}.');
                                  }
                                },
                                icon: const Icon(Icons.restore_rounded, size: 18),
                                label: const Text('Restore'),
                              ),
                              IconButton(
                                tooltip: 'Delete for good',
                                iconSize: 18,
                                color: scheme.error,
                                onPressed: () => _forever([e], all: false),
                                icon: const Icon(Icons.delete_forever_rounded),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    );
  }
}
