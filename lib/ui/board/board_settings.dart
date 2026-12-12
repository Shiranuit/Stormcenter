import 'package:material_ui/material_ui.dart';
import 'package:stormcenter_core/stormcenter_core.dart';

import '../../state/workspace.dart';
import '../filter_editor.dart';
import '../menu_panel.dart';

/// A whiteboard's settings in the side panel: which cards it hides, whether
/// answered questions fold into their decisions, how its connectors run,
/// and the spotlight.
class BoardViewPanel extends StatelessWidget {
  const BoardViewPanel({super.key, required this.boardId});
  final String boardId;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final Board board;
    try {
      board = ws.project.readBoard(boardId);
    } on ProjectException catch (e) {
      return Center(child: Text(e.message));
    }
    final hidden = board.hidden.length;
    void style(String s) => ws.mutate(label: 'Connector style', (p) => p.updateBoardEdges(boardId, const [], edgeStyle: s));
    return ListView(
      padding: const EdgeInsets.only(top: 4, bottom: 16),
      children: [
        const PanelSection('Hide cards'),
        const PanelNote(
          'Cards whose document matches leave this board, now and whenever a document comes to match, and their '
          'gaps close. When one no longer matches, its card comes back into its frame. The documents stay in the project.',
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 2, 12, 2),
          child: FilterBar(
            filter: board.hide ?? '',
            onChange: (q) => ws.mutate(label: 'Hide cards', (p) => p.setBoardHide(boardId, q)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 2),
          child: Row(
            children: [
              Icon(
                hidden == 0 ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                size: 15,
                color: hidden == 0 ? scheme.onSurfaceVariant : scheme.primary,
              ),
              const SizedBox(width: 6),
              Text(
                board.hide == null
                    ? 'Every card shows.'
                    : hidden == 0
                    ? 'No card matches yet.'
                    : '$hidden card${hidden == 1 ? '' : 's'} off the board.',
                style: TextStyle(fontSize: 12.5, color: hidden == 0 ? scheme.onSurfaceVariant : scheme.onSurface),
              ),
            ],
          ),
        ),
        if (board.hide != null)
          PanelRow(
            icon: Icons.visibility_outlined,
            label: 'Show every card',
            description: 'Stop hiding: the hidden cards come back into their frames',
            onTap: () => ws.mutate(label: 'Show every card', (p) => p.setBoardHide(boardId, null)),
          ),
        const PanelDivider(),
        const PanelSection('Questions'),
        PanelSwitch(
          icon: Icons.unfold_less_rounded,
          label: 'Fold answered questions',
          description:
              'An answered question that shaped a decided document on this board leaves it: the decision\'s card stands for it.',
          value: board.foldAnswered,
          onChanged: (fold) => ws.mutate(
            label: fold ? 'Fold answered questions' : 'Show answered questions',
            (p) => p.foldAnswered(boardId, fold),
          ),
        ),
        const PanelDivider(),
        const PanelSection('Connectors'),
        PanelRow(
          icon: Icons.gesture_rounded,
          label: 'Curved',
          description: 'Connectors bend smoothly between cards',
          selected: board.edgeStyle == BoardEdge.curved,
          onTap: () => style(BoardEdge.curved),
        ),
        PanelRow(
          icon: Icons.show_chart_rounded,
          label: 'Straight',
          description: 'Connectors run in straight lines',
          selected: board.edgeStyle == BoardEdge.straight,
          onTap: () => style(BoardEdge.straight),
        ),
        const PanelNote('A connector given its own style (select it) keeps it. Drawn lines stay straight unless given one.'),
        PanelSwitch(
          icon: Icons.highlight_outlined,
          label: 'Spotlight',
          description: 'Dims what the selected cards aren\'t connected to',
          value: ws.spotlight,
          onChanged: (on) => ws.spotlight = on,
        ),
        const PanelDivider(),
        const PanelNote(
          'Right-click the board for more: tidy up, arrange by connections, fit or scale every card, '
          'turn rectangles into frames.',
        ),
      ],
    );
  }
}
