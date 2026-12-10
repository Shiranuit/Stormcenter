import 'package:material_ui/material_ui.dart';

import '../state/workspace.dart';
import 'agent_panel.dart';
import 'comments_panel.dart';
import 'relations_panel.dart';

/// Right-hand panel: links, comments and the Claude chat.
class SidePanel extends StatelessWidget {
  const SidePanel({super.key});

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final a = ws.current;
    final openThreads = a == null ? 0 : ws.project.threadsFor(a.id).length;

    Widget tab(PanelTab t, IconData icon, String label, {int count = 0, bool busy = false}) {
      final selected = ws.panelTab == t;
      return Expanded(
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
                  const SizedBox(width: 5),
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
              builder: (context, _) => Row(
                children: [
                  tab(PanelTab.links, Icons.link_rounded, 'Links'),
                  tab(PanelTab.comments, Icons.mode_comment_outlined, 'Comments', count: openThreads),
                  tab(
                    PanelTab.claude,
                    Icons.auto_awesome_outlined,
                    'Claude',
                    busy: ws.agent.chatRunning || ws.agent.threadRuns.isNotEmpty,
                  ),
                ],
              ),
            ),
          ),
          const Divider(),
          Expanded(
            child: switch (ws.panelTab) {
              PanelTab.links => const RelationsPanel(),
              PanelTab.comments => const CommentsPanel(),
              PanelTab.claude => const AgentPanel(),
            },
          ),
        ],
      ),
    );
  }
}
