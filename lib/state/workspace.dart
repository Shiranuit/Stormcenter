import 'dart:async';

import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/widgets.dart';

import '../agent/agent_service.dart';

enum SidebarTab { tree, questions, parked, tags, templates }

enum PanelTab {
  links,
  comments,
  claude,

  /// The view settings of a Kanban, a whiteboard or a document, shown
  /// only on those.
  view,

  /// The field picked on a template's page, shown while that page is.
  field,
}

/// A request to bring a block into view. [serial] changes on every request,
/// so asking for the same block twice still scrolls.
class FocusRequest {
  const FocusRequest(this.artifact, this.anchor, this.serial);
  final String artifact;
  final String anchor;
  final int serial;
}

/// UI state around an open [Project]: selection, history, tree expansion,
/// and live reload when the folder changes on disk (e.g. an agent edited it).
///
/// Every mutation goes through [mutate], which reports [ProjectException]s
/// via [onError] instead of throwing into widget code.
class Workspace extends ChangeNotifier {
  Workspace(this.project, {required this.onError}) : agent = AgentService(project) {
    _watch = project.watch().listen((_) => _reloadFromDisk());
    agent.onRecorded = _changed;
  }

  final Project project;
  final AgentService agent;
  final void Function(String message) onError;
  late final StreamSubscription<void> _watch;

  String? _selected;
  String? get selected => _selected;

  final _back = <String>[];
  final _forward = <String>[];
  bool get canGoBack => _back.isNotEmpty;
  bool get canGoForward => _forward.isNotEmpty;

  FocusRequest? _focus;
  FocusRequest? get focus => _focus;
  int _focusSerial = 0;

  SidebarTab _tab = SidebarTab.tree;
  SidebarTab get tab => _tab;
  set tab(SidebarTab value) {
    _tab = value;
    notifyListeners();
  }

  /// The tag the Tags tab lists artifacts for.
  String? selectedTag;

  /// Shows everything tagged [tag] in the sidebar.
  void showTag(String tag) {
    selectedTag = tag;
    _tab = SidebarTab.tags;
    notifyListeners();
  }

  final expanded = <String>{};

  /// The templates unfolded in the Templates tab: `template:<key>`.
  final schemaOpen = <String>{};

  /// The last part of a whiteboard copied (as [BoardClip] text): pasted
  /// when the system clipboard can't be read.
  String? boardClip;

  /// Whether whiteboards show the properties of the selection in full
  /// (else as a small button that opens them).
  bool _inspectorOpen = true;
  bool get inspectorOpen => _inspectorOpen;
  set inspectorOpen(bool value) {
    _inspectorOpen = value;
    notifyListeners();
  }

  /// Whether whiteboards dim what the selected cards aren't connected to.
  bool _spotlight = false;
  bool get spotlight => _spotlight;
  set spotlight(bool value) {
    _spotlight = value;
    notifyListeners();
  }

  PanelTab _panelTab = PanelTab.links;

  /// Links picked on a Kanban or a whiteboard: those then open on them,
  /// not on their view settings, until the view settings are picked again.
  bool _linksOnKanban = false;

  /// View settings picked on a document: documents then open on them, not
  /// on their links, until the links are picked again.
  bool _viewOnDocument = false;

  /// Whether the artifact shown has view settings: a Kanban, a whiteboard
  /// or a document.
  bool get hasViewSettings => switch (current?.kind) {
    ArtifactKind.kanban || ArtifactKind.board || ArtifactKind.document => true,
    _ => false,
  };

  /// Whether the artifact shown opens on its view settings rather than its
  /// links: a Kanban or a whiteboard (unless the links were picked on one),
  /// a document once its view settings were picked.
  bool get _opensOnView => current?.kind == ArtifactKind.document ? _viewOnDocument : !_linksOnKanban;

  /// The tab shown: the view settings and the links share a place, which
  /// shows one or the other by what is shown ([_opensOnView]).
  PanelTab get panelTab {
    // A template's or a rule's page: its field, or the Claude chat.
    if (_template != null || _rule != null) return _panelTab == PanelTab.claude ? PanelTab.claude : PanelTab.field;
    if (_panelTab != PanelTab.links) return _panelTab;
    return hasViewSettings && _opensOnView ? PanelTab.view : PanelTab.links;
  }

  set panelTab(PanelTab value) {
    if (value == PanelTab.field) {
      _panelTab = PanelTab.links;
      notifyListeners();
      return;
    }
    if (hasViewSettings && (value == PanelTab.links || value == PanelTab.view)) {
      final view = value == PanelTab.view;
      if (current?.kind == ArtifactKind.document) {
        _viewOnDocument = view;
      } else {
        _linksOnKanban = !view;
      }
    }
    // The view settings and the links share one place.
    _panelTab = value == PanelTab.view ? PanelTab.links : value;
    notifyListeners();
  }

  /// Bumped to bring the side panel back when it is hidden.
  int panelRequest = 0;

  /// Shows the view settings of the Kanban, whiteboard or document shown
  /// in the side panel.
  void showViewSettings() {
    panelTab = PanelTab.view;
    panelRequest++;
    notifyListeners();
  }

  /// Block the next new comment thread attaches to.
  String? commentAnchor;

  /// Text selected in [commentAnchor]'s block that the next thread is about.
  String? commentQuote;

  /// On a whiteboard: the node or point the next new thread is pinned to.
  BoardPin? commentPin;

  /// Thread to scroll to and highlight in the Comments panel.
  String? focusedThread;

  /// Bumped to ask the panel to show (and reveal) the comments.
  int commentRequest = 0;

  void showComments({String? anchor, String? quote, BoardPin? pin, String? thread}) {
    _panelTab = PanelTab.comments;
    commentAnchor = anchor;
    commentQuote = anchor == null ? null : quote;
    commentPin = pin;
    focusedThread = thread;
    commentRequest++;
    notifyListeners();
  }

  /// Last viewport of each board this session (pan offset and zoom).
  final boardViews = <String, BoardViewport>{};

  /// The view shown of each Kanban this session, by its id.
  final kanbanViews = <String, String>{};

  /// Shows view [viewId] of Kanban [kanbanId] (its page and its settings).
  void showKanbanView(String kanbanId, String viewId) {
    kanbanViews[kanbanId] = viewId;
    notifyListeners();
  }

  /// The sides of the next polygon drawn on a board: the last chosen.
  int polygonSides = BoardNode.defaultSides;

  /// Bumped on every change, so widgets can cheaply tell the data moved.
  int revision = 0;

  /// Links into each artifact from other bodies, rebuilt once per [revision]
  /// instead of scanning every body whenever a panel rebuilds.
  Map<String, List<Backlink>> _backlinks = {};
  int _backlinksRevision = -1;

  List<Backlink> backlinks(String id) {
    if (_backlinksRevision != revision) {
      final index = <String, List<Backlink>>{};
      for (final a in project.artifacts) {
        for (final link in extractLinks(a.body)) {
          if (link.target != a.id) (index[link.target] ??= []).add(Backlink(a, link));
        }
      }
      _backlinks = index;
      _backlinksRevision = revision;
    }
    return _backlinks[id] ?? const [];
  }

  Artifact? get current => _selected == null ? null : project.artifact(_selected!);

  /// The template whose page is open in place of [current], if any.
  String? get openedTemplate => _template;
  String? _template;

  /// Opens template [key]'s page; opening an artifact leaves it.
  void openTemplate(String key) {
    _template = key;
    if (_field?.template != key) _field = null;
    _rule = null;
    notifyListeners();
  }

  /// Leaves the template page for what was open before.
  void closeTemplate() {
    if (_template == null) return;
    _template = null;
    _field = null;
    notifyListeners();
  }

  /// The field shown in the side panel (what it is, its values, its
  /// rules): the one picked on the open template page, or the open rule's.
  ({String template, String field})? get openedField => switch (_rule) {
    final r? => (template: r.template, field: r.field),
    null => _template == null ? null : _field,
  };
  ({String template, String field})? _field;

  /// Opens template [template]'s page with its field [field] in the side
  /// panel (brought back if hidden); opening an artifact leaves it.
  void openField(String template, String field) {
    _field = (template: template, field: field);
    _template = template;
    _rule = null;
    _panelTab = PanelTab.links;
    panelRequest++;
    notifyListeners();
  }

  /// Unpicks the field shown in the side panel.
  void closeField() {
    if (_field == null) return;
    _field = null;
    notifyListeners();
  }

  /// The rule of a template whose page is open in place of [current]: its
  /// kind and the field it is on (one rule of a kind per field).
  ({String template, RuleKind kind, String field})? get openedRule => _rule;
  ({String template, RuleKind kind, String field})? _rule;

  void openRule(String template, RuleKind kind, String field) {
    _rule = (template: template, kind: kind, field: field);
    _template = null;
    _field = null;
    notifyListeners();
  }

  void closeRule() {
    if (_rule == null) return;
    _rule = null;
    notifyListeners();
  }

  /// Set while a document window is open: links followed inside it open
  /// there when it accepts them (it returns true).
  bool Function(String id)? openInWindow;

  /// Opens [id] as the page, or in the open document window when it takes
  /// it, unless [page].
  void open(String id, {String? anchor, bool record = true, bool page = false}) {
    if (project.artifact(id) == null) {
      onError('That artifact no longer exists.');
      return;
    }
    if (!page && openInWindow?.call(id) == true) {
      _focus = anchor == null ? null : FocusRequest(id, anchor, ++_focusSerial);
      notifyListeners();
      return;
    }
    _template = null;
    _field = null;
    _rule = null;
    if (record && _selected != null && _selected != id) {
      _back.add(_selected!);
      _forward.clear();
    }
    if (_selected != id) {
      commentAnchor = commentQuote = focusedThread = null;
      commentPin = null;
    }
    _selected = id;
    reveal(id);
    _focus = anchor == null ? null : FocusRequest(id, anchor, ++_focusSerial);
    notifyListeners();
  }

  /// Opens whiteboard [boardId] as the page, centred on the card of
  /// artifact [artifactId] (or the node of that id), selected.
  void showOnBoard(String boardId, String artifactId) => open(boardId, anchor: artifactId, page: true);

  void back() {
    if (_template != null) return closeTemplate();
    if (_rule != null) return closeRule();
    if (_back.isEmpty) return;
    if (_selected != null) _forward.add(_selected!);
    _selected = _back.removeLast();
    _focus = null;
    reveal(_selected!);
    notifyListeners();
  }

  void forward() {
    if (_forward.isEmpty) return;
    if (_selected != null) _back.add(_selected!);
    _selected = _forward.removeLast();
    _focus = null;
    reveal(_selected!);
    notifyListeners();
  }

  /// Expands the tree down to [id].
  void reveal(String id) {
    for (final a in project.ancestors(id)) {
      expanded.add(a.id);
    }
  }

  void toggleExpanded(String id) {
    if (!expanded.remove(id)) expanded.add(id);
    notifyListeners();
  }

  /// Runs [op] on the project and refreshes listeners. Returns null (after
  /// reporting it) if the project rejected the operation.
  T? mutate<T>(T Function(Project project) op, {String label = 'Change'}) {
    try {
      final result = project.transaction(label, () => op(project));
      _changed();
      return result;
    } on ProjectException catch (e) {
      onError(e.message);
      _changed();
      return null;
    }
  }

  String? get undoLabel => project.undoLabel;
  String? get redoLabel => project.redoLabel;

  void undo() => _history(project.undo, 'Undid', 'Nothing to undo');

  void redo() => _history(project.redo, 'Redid', 'Nothing to redo');

  void _history(String? Function() apply, String verb, String empty) {
    try {
      final label = apply();
      onError(label == null ? empty : '$verb: $label');
    } on ProjectException catch (e) {
      onError(e.message);
    }
    _changed();
  }

  /// Moves [id] next to or into [target]. [position] is `before`, `after`
  /// or `inside`.
  void moveRelative(String id, String target, String position) {
    final t = project.artifact(target);
    if (t == null || id == target) return;
    mutate(label: 'Move', (p) {
      switch (position) {
        case 'inside':
          p.moveArtifact(id, parent: target);
          expanded.add(target);
        case 'after':
          p.moveArtifact(id, parent: t.parent, after: target);
        default:
          final siblings = p.children(t.parent).where((s) => s.id != id).toList();
          final index = siblings.indexWhere((s) => s.id == target);
          if (index <= 0) {
            p.moveArtifact(id, parent: t.parent, first: true);
          } else {
            p.moveArtifact(id, parent: t.parent, after: siblings[index - 1].id);
          }
      }
    });
  }

  void _reloadFromDisk() {
    final changes = project.refresh();
    if (changes.isEmpty) return;
    _changed();
  }

  void _changed() {
    revision++;
    if (_selected != null && project.artifact(_selected!) == null) {
      _selected = null;
    }
    _back.removeWhere((id) => project.artifact(id) == null);
    _forward.removeWhere((id) => project.artifact(id) == null);
    notifyListeners();
  }

  @override
  void dispose() {
    agent.dispose();
    _watch.cancel();
    super.dispose();
  }
}

class WorkspaceScope extends InheritedNotifier<Workspace> {
  const WorkspaceScope({
    super.key,
    required Workspace workspace,
    required super.child,
  }) : super(notifier: workspace);

  static Workspace of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<WorkspaceScope>()!
      .notifier!;

  /// For callbacks: reads the workspace without subscribing to changes.
  static Workspace read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WorkspaceScope>()!.notifier!;

  /// Like [read], for widgets that may be built outside a workspace.
  static Workspace? maybeRead(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WorkspaceScope>()?.notifier;
}
