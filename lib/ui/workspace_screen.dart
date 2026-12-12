import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../state/workspace.dart';
import 'dialogs.dart';
import 'document/document_view.dart';
import 'side_panel.dart';
import 'template_page.dart';
import 'trash_dialog.dart';
import 'type_page.dart';
import 'sidebar.dart';
import 'style.dart';

class WorkspaceScreen extends StatefulWidget {
  const WorkspaceScreen({super.key});

  @override
  State<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends State<WorkspaceScreen> {
  double _sidebar = 290;
  double _panel = 340;
  bool _showPanel = true;
  int _commentRequest = 0;
  int _panelRequest = 0;

  /// The node of the screen's own key handler (undo and redo).
  final _keys = FocusNode(debugLabel: 'Workspace keys', skipTraversal: true);

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_keysOutside);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_keysOutside);
    _keys.dispose();
    super.dispose();
  }

  /// Ctrl+Z and Ctrl+Y while the focus sits outside the screen, where its
  /// key handler doesn't hear them: the page as a whole once a menu or a
  /// dialog gave the focus back, or nothing at all. Not while a menu or a
  /// dialog is open, nor in a text field.
  bool _keysOutside(KeyEvent event) {
    if (event is! KeyDownEvent || !HardwareKeyboard.instance.isControlPressed || !mounted) return false;
    final z = event.logicalKey == LogicalKeyboardKey.keyZ, y = event.logicalKey == LogicalKeyboardKey.keyY;
    if (!z && !y) return false;
    final focus = FocusManager.instance.primaryFocus;
    if (focus != null && (focus == _keys || focus.ancestors.contains(_keys))) return false;
    if (focus?.context?.widget is EditableText) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final ws = WorkspaceScope.read(context);
    z && !HardwareKeyboard.instance.isShiftPressed ? ws.undo() : ws.redo();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    // Asking for the comments brings the side panel back.
    if (ws.commentRequest != _commentRequest) {
      _commentRequest = ws.commentRequest;
      _showPanel = true;
    }
    if (ws.panelRequest != _panelRequest) {
      _panelRequest = ws.panelRequest;
      _showPanel = true;
    }
    final width = MediaQuery.sizeOf(context).width;
    final sidebar = _sidebar.clamp(200.0, width * 0.4);
    final panel = _panel.clamp(240.0, width * 0.35);

    return Focus(
      focusNode: _keys,
      // Ctrl+Z inside a text field undoes the typing, not the project.
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent ||
            !HardwareKeyboard.instance.isControlPressed) {
          return KeyEventResult.ignored;
        }
        if (FocusManager.instance.primaryFocus?.context?.widget
            is EditableText) {
          return KeyEventResult.ignored;
        }
        final shift = HardwareKeyboard.instance.isShiftPressed;
        if (event.logicalKey == LogicalKeyboardKey.keyZ) {
          shift ? ws.redo() : ws.undo();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.keyY) {
          ws.redo();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
              showSearchPalette(context),
          const SingleActivator(LogicalKeyboardKey.keyP, control: true): () =>
              showSearchPalette(context),
          const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true):
              ws.back,
          const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true):
              ws.forward,
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            body: Column(
              children: [
                _Toolbar(
                  showPanel: _showPanel,
                  onTogglePanel: () => setState(() => _showPanel = !_showPanel),
                ),
                const Divider(),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(width: sidebar, child: const Sidebar()),
                      _ResizeHandle(
                        onDrag: (dx) => setState(() => _sidebar = sidebar + dx),
                      ),
                      // A template's page, or what is open.
                      Expanded(
                        child: ListenableBuilder(
                          listenable: WorkspaceScope.of(context),
                          builder: (context, _) {
                            final ws = WorkspaceScope.read(context);
                            if (ws.openedTemplate case final key?) return TemplatePage(templateKey: key);
                            if (ws.openedField case final f?) return TemplateFieldPage(templateKey: f.template, fieldKey: f.field);
                            if (ws.openedRule case final r?) return RulePage(templateKey: r.template, kind: r.kind, fieldKey: r.field);
                            return const DocumentView();
                          },
                        ),
                      ),
                      if (_showPanel) ...[
                        _ResizeHandle(
                          onDrag: (dx) => setState(() => _panel = panel - dx),
                        ),
                        SizedBox(width: panel, child: const SidePanel()),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.showPanel, required this.onTogglePanel});

  final bool showPanel;
  final VoidCallback onTogglePanel;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final app = AppScope.of(context);
    final scheme = Theme.of(context).colorScheme;

    return Container(
      height: 46,
      color: scheme.surfaceContainerLow,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          MenuAnchor(
            builder: (context, controller, _) => TextButton(
              onPressed: () =>
                  controller.isOpen ? controller.close() : controller.open(),
              style: TextButton.styleFrom(foregroundColor: scheme.onSurface),
              child: Row(
                children: [
                  Icon(
                    Icons.bubble_chart_rounded,
                    size: 18,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    ws.project.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const Icon(Icons.arrow_drop_down_rounded, size: 18),
                ],
              ),
            ),
            menuChildren: [
              MenuItemButton(
                leadingIcon: const Icon(Icons.folder_open_rounded, size: 18),
                onPressed: () => openProjectFlow(context),
                child: const Text('Open project…'),
              ),
              MenuItemButton(
                leadingIcon: const Icon(Icons.add_rounded, size: 18),
                onPressed: () => newProjectFlow(context),
                child: const Text('New project…'),
              ),
              for (final path
                  in app.settings.recentProjects
                      .where((p) => p != ws.project.root)
                      .take(5))
                MenuItemButton(
                  leadingIcon: const Icon(Icons.history_rounded, size: 18),
                  onPressed: () {
                    final error = app.openProject(path);
                    if (error != null) showMessage(error);
                  },
                  child: Text(path.split('/').last),
                ),
              const Divider(),
              MenuItemButton(
                leadingIcon: const Icon(Icons.tune_rounded, size: 18),
                onPressed: () => WorkspaceScope.read(context).tab = SidebarTab.templates,
                child: const Text('Templates…'),
              ),
              MenuItemButton(
                leadingIcon: const Icon(Icons.delete_outline_rounded, size: 18),
                onPressed: () => showTrashDialog(context),
                child: const Text('Trash…'),
              ),
              MenuItemButton(
                leadingIcon: const Icon(Icons.close_rounded, size: 18),
                onPressed: app.close,
                child: const Text('Close project'),
              ),
            ],
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Back (Alt+←)',
            iconSize: 18,
            onPressed: ws.canGoBack ? ws.back : null,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          IconButton(
            tooltip: 'Forward (Alt+→)',
            iconSize: 18,
            onPressed: ws.canGoForward ? ws.forward : null,
            icon: const Icon(Icons.arrow_forward_rounded),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: ws.undoLabel == null
                ? 'Undo (Ctrl+Z)'
                : 'Undo ${ws.undoLabel} (Ctrl+Z)',
            iconSize: 18,
            onPressed: ws.undoLabel == null ? null : ws.undo,
            icon: const Icon(Icons.undo_rounded),
          ),
          IconButton(
            tooltip: ws.redoLabel == null
                ? 'Redo (Ctrl+Shift+Z)'
                : 'Redo ${ws.redoLabel} (Ctrl+Shift+Z)',
            iconSize: 18,
            onPressed: ws.redoLabel == null ? null : ws.redo,
            icon: const Icon(Icons.redo_rounded),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Align(
              alignment: Alignment.center,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Material(
                  color: scheme.surfaceContainerLowest,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                    side: BorderSide(color: scheme.outlineVariant),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => showSearchPalette(context),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.search_rounded,
                            size: 17,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Search',
                              style: TextStyle(
                                color: scheme.onSurfaceVariant,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          Text(
                            'Ctrl K',
                            style: TextStyle(
                              color: scheme.outline,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          MenuAnchor(
            builder: (context, controller, _) => FilledButton.tonalIcon(
              onPressed: () =>
                  controller.isOpen ? controller.close() : controller.open(),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('New'),
            ),
            // Each asks where to put it, defaulting to the folder you're in.
            menuChildren: [
              for (final (kind, icon) in const [
                (ArtifactKind.folder, Icons.create_new_folder_outlined),
                (ArtifactKind.document, Icons.note_add_outlined),
                (ArtifactKind.board, Icons.dashboard_customize_outlined),
                (ArtifactKind.kanban, Icons.view_kanban_outlined),
                (ArtifactKind.web, Icons.public_rounded),
              ])
                MenuItemButton(
                  leadingIcon: Icon(icon, size: 18),
                  onPressed: () => createFlow(context, kind: kind),
                  child: Text(kindLabel(kind)),
                ),
              MenuItemButton(
                leadingIcon: const Icon(Icons.account_tree_outlined, size: 18),
                onPressed: () => mermaidFlow(context),
                child: const Text('Whiteboard from Mermaid…'),
              ),
              const Divider(height: 8),
              MenuItemButton(
                leadingIcon: const Icon(questionIcon, size: 18, color: questionColor),
                onPressed: () => createFlow(
                  context,
                  idea: ProjectSchema.question,
                  about: ws.current?.kind == ArtifactKind.folder ? null : ws.current?.id,
                ),
                child: Text(
                  ws.current == null || ws.current!.kind == ArtifactKind.folder
                      ? 'Question'
                      : 'Question about "${_short(ws.current!.title)}"',
                ),
              ),
              MenuItemButton(
                leadingIcon: const Icon(parkedIcon, size: 18),
                onPressed: () => createFlow(
                  context,
                  idea: ProjectSchema.parked,
                  about: ws.current?.kind == ArtifactKind.folder ? null : ws.current?.id,
                ),
                child: const Text('Parked idea'),
              ),
            ],
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'Import files…',
            iconSize: 19,
            onPressed: () => importFlow(context),
            icon: const Icon(Icons.file_download_outlined),
          ),
          IconButton(
            tooltip: showPanel ? 'Hide side panel' : 'Show side panel',
            iconSize: 19,
            isSelected: showPanel,
            onPressed: onTogglePanel,
            icon: const Icon(Icons.view_sidebar_outlined),
          ),
        ],
      ),
    );
  }

  static String _short(String s) =>
      s.length > 28 ? '${s.substring(0, 27)}…' : s;
}

class _ResizeHandle extends StatelessWidget {
  const _ResizeHandle({required this.onDrag});
  final void Function(double dx) onDrag;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.resizeColumn,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (d) => onDrag(d.delta.dx),
      child: SizedBox(
        width: 5,
        child: Center(
          child: Container(
            width: 1,
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
    ),
  );
}
