import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/workspace.dart';
import '../dialogs.dart';
import '../web_page.dart' show askWebAddress;
import 'board_canvas.dart';

/// A top-level whiteboard with its tool palette and zoom controls.
class BoardScreen extends StatefulWidget {
  const BoardScreen({super.key, required this.boardId});
  final String boardId;

  @override
  State<BoardScreen> createState() => _BoardScreenState();
}

class _BoardScreenState extends State<BoardScreen> {
  final _canvas = GlobalKey<BoardCanvasState>();

  BoardCanvasState? get _c => _canvas.currentState;

  Future<void> _addExisting() async {
    final ws = WorkspaceScope.read(context);
    final picked = await showDialog<String>(
      context: context,
      builder: (dialogContext) => WorkspaceScope(
        workspace: ws,
        child: Dialog(
          alignment: const Alignment(0, -0.6),
          child: SizedBox(
            width: 600,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: ArtifactSearch(
                hint: 'Add a document, image or board to this board…',
                exclude: {widget.boardId},
                onPick: (hit) => Navigator.pop(dialogContext, hit.artifact.id),
              ),
            ),
          ),
        ),
      ),
    );
    if (picked != null) _c?.placeArtifact(picked);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tool = _c?.tool ?? BoardTool.select;
    final spotlight = WorkspaceScope.of(context).spotlight;

    Widget toolButton(BoardTool t, IconData icon, String tip) => IconButton(
      tooltip: tip,
      iconSize: 19,
      isSelected: tool == t,
      visualDensity: VisualDensity.compact,
      onPressed: () => _c?.tool = t,
      icon: Icon(icon),
    );

    return Stack(
      children: [
        Positioned.fill(
          child: ColoredBox(
            color: scheme.surfaceContainerLow,
            child: BoardCanvas(
              key: _canvas,
              boardId: widget.boardId,
              onStateChanged: () => setState(() {}),
            ),
          ),
        ),
        Positioned(
          left: 12,
          top: 12,
          child: _Panel(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                toolButton(BoardTool.select, Icons.near_me_outlined, 'Select and move (Esc)'),
                const _Sep(),
                toolButton(BoardTool.note, Icons.note_add_outlined, 'New document on the board'),
                IconButton(
                  tooltip: 'Add an existing artifact',
                  iconSize: 19,
                  visualDensity: VisualDensity.compact,
                  onPressed: _addExisting,
                  icon: const Icon(Icons.library_add_outlined),
                ),
                IconButton(
                  tooltip: 'Picture, video or file from your computer (or drop files here, or paste a screenshot)',
                  iconSize: 19,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _c?.addMediaFromDisk(),
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                ),
                IconButton(
                  tooltip: 'Web page: a site shown live on the board (or paste a link)',
                  iconSize: 19,
                  visualDensity: VisualDensity.compact,
                  onPressed: () async {
                    final url = await askWebAddress(context);
                    if (url != null) _c?.addWebPage(url);
                  },
                  icon: const Icon(Icons.public_rounded),
                ),
                const _Sep(),
                toolButton(BoardTool.frame, Icons.crop_free_rounded, 'Frame: drag around cards to frame them, or click for an empty frame'),
                toolButton(BoardTool.sticky, Icons.sticky_note_2_outlined, 'Sticky note'),
                toolButton(BoardTool.text, Icons.title_rounded, 'Text'),
                toolButton(BoardTool.rect, Icons.crop_square_rounded, 'Rectangle'),
                toolButton(BoardTool.ellipse, Icons.circle_outlined, 'Ellipse'),
                toolButton(BoardTool.polygon, Icons.hexagon_outlined, 'Polygon: pick its number of sides (3, a triangle; 4, a diamond)'),
                if (tool == BoardTool.polygon) _SidesStepper(onChanged: () => setState(() {})),
                const _Sep(),
                toolButton(BoardTool.line, Icons.horizontal_rule_rounded, 'Line: drag from a shape or card to another, or anywhere'),
                toolButton(BoardTool.arrow, Icons.arrow_right_alt_rounded, 'Arrow: drag from a shape or card to another, or anywhere'),
                const _Sep(),
                toolButton(BoardTool.comment, Icons.add_comment_outlined, 'Comment: click something to comment on it, or the empty board to pin one there'),
              ],
            ),
          ),
        ),
        Positioned(
          right: 12,
          bottom: 12,
          child: _Panel(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: spotlight
                      ? "Spotlight on: what the selection isn't connected to is dimmed (L)"
                      : "Spotlight: dim what the selected cards aren't connected to (L)",
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  isSelected: spotlight,
                  onPressed: () => _c?.toggleSpotlight(),
                  icon: const Icon(Icons.highlight_outlined),
                  selectedIcon: const Icon(Icons.highlight),
                ),
                IconButton(
                  tooltip: 'Find a card on this board (Ctrl+F)',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _c?.findCard(),
                  icon: const Icon(Icons.search_rounded),
                ),
                const _Sep(),
                IconButton(
                  tooltip: 'Zoom out',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _c?.zoomBy(1 / 1.25),
                  icon: const Icon(Icons.remove_rounded),
                ),
                SizedBox(
                  width: 48,
                  child: Text(
                    '${((_c?.zoom ?? 1) * 100).round()}%',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
                IconButton(
                  tooltip: 'Zoom in',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _c?.zoomBy(1.25),
                  icon: const Icon(Icons.add_rounded),
                ),
                const _Sep(),
                IconButton(
                  tooltip: 'Fit to content',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _c?.fitToContent(),
                  icon: const Icon(Icons.fit_screen_outlined),
                ),
              ],
            ),
          ),
        ),
        Positioned(
          left: 12,
          bottom: 12,
          child: Text(
            _c?.edgeSelected ?? false
                ? 'F: go to the card it points to · Shift+F: the card it comes from · Delete: remove it'
                : 'Wheel: zoom · Drag: select · Middle-drag or Space+drag: pan · Double-click: edit / enter · Drag the ⊕ handle to connect'
                      ' · L: spotlight the selection · Ctrl+F: find a card',
            style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 2,
      color: scheme.surfaceContainerLowest,
      borderRadius: BorderRadius.circular(10),
      child: Padding(padding: const EdgeInsets.all(3), child: child),
    );
  }
}

class _Sep extends StatelessWidget {
  const _Sep();

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 22,
    margin: const EdgeInsets.symmetric(horizontal: 3),
    color: Theme.of(context).colorScheme.outlineVariant,
  );
}

/// The sides of the next polygon drawn: − n +.
class _SidesStepper extends StatelessWidget {
  const _SidesStepper({required this.onChanged});
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.read(context);
    final n = ws.polygonSides;
    void set(int v) {
      ws.polygonSides = v.clamp(BoardNode.minSides, BoardNode.maxSides);
      onChanged();
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Fewer sides',
          iconSize: 16,
          visualDensity: VisualDensity.compact,
          onPressed: n > BoardNode.minSides ? () => set(n - 1) : null,
          icon: const Icon(Icons.remove_rounded),
        ),
        Tooltip(
          message: 'Sides of the next polygon',
          child: Text('$n', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ),
        IconButton(
          tooltip: 'More sides',
          iconSize: 16,
          visualDensity: VisualDensity.compact,
          onPressed: n < BoardNode.maxSides ? () => set(n + 1) : null,
          icon: const Icon(Icons.add_rounded),
        ),
      ],
    );
  }
}

/// Read-only preview of a board, fitted to its content (used in embeds).
class BoardPreview extends StatelessWidget {
  const BoardPreview({super.key, required this.artifact, required this.ancestors, this.height = 360});
  final Artifact artifact;
  final Set<String> ancestors;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        child: BoardCanvas(
          boardId: artifact.id,
          depth: 1,
          ancestors: ancestors,
          interactive: false,
        ),
      ),
    ),
  );
}
