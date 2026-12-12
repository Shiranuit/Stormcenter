import 'package:material_ui/material_ui.dart';
import 'package:stormcenter_core/stormcenter_core.dart';

import '../state/workspace.dart';
import 'agent_panel.dart';
import 'comments_panel.dart';
import 'kanban/kanban_screen.dart';
import 'relations_panel.dart';

/// Right-hand panel: a Kanban's view settings, links, comments and the
/// Claude chat.
class SidePanel extends StatelessWidget {
  const SidePanel({super.key});

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final a = ws.current;
    final openThreads = a == null ? 0 : ws.project.threadsFor(a.id).length;

    // Four tabs on a narrow panel: those not picked show only their icon.
    final kanban = a?.kind == ArtifactKind.kanban;
    var narrow = false;
    Widget tab(PanelTab t, IconData icon, String label, {int count = 0, bool busy = false}) {
      final selected = ws.panelTab == t;
      final iconOnly = narrow && !selected;
      final button = Tooltip(
        message: iconOnly ? (count > 0 ? '$label $count' : label) : '',
        child: Material(
          color: selected ? scheme.secondaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => ws.panelTab = t,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  busy
                      ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 1.8))
                      : Icon(icon, size: 15, color: selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant),
                  if (iconOnly && count > 0)
                    Padding(
                      padding: const EdgeInsets.only(left: 3),
                      child: Text('$count', style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
                    ),
                  if (!iconOnly) const SizedBox(width: 5),
                  if (!iconOnly)
                    Flexible(
                      child: Text(
                        count > 0 ? '$label $count' : label,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                          color: selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      return iconOnly ? SizedBox(width: 44, child: button) : Expanded(child: button);
    }

    return ColoredBox(
      color: scheme.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
            child: ListenableBuilder(
              listenable: ws.agent,
              builder: (context, _) => LayoutBuilder(
                builder: (context, constraints) {
                  narrow = kanban && constraints.maxWidth < 420;
                  return Row(
                    children: [
                      if (kanban) tab(PanelTab.view, Icons.tune_rounded, 'View'),
                      tab(PanelTab.links, Icons.link_rounded, 'Links'),
                      tab(PanelTab.comments, Icons.mode_comment_outlined, 'Comments', count: openThreads),
                      tab(
                        PanelTab.claude,
                        Icons.auto_awesome_outlined,
                        'Claude',
                        busy: ws.agent.chatRunning || ws.agent.threadRuns.isNotEmpty,
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
          const Divider(),
          Expanded(
            child: switch (ws.panelTab) {
              PanelTab.view when a != null => KanbanViewPanel(key: ValueKey(a.id), kanbanId: a.id),
              PanelTab.links || PanelTab.view => const RelationsPanel(),
              PanelTab.comments => const CommentsPanel(),
              PanelTab.claude => const AgentPanel(),
            },
          ),
        ],
      ),
    );
  }
}
