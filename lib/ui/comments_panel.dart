import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../agent/agent_service.dart';
import '../state/workspace.dart';
import 'document/markdown_view.dart';

/// Comment threads on the open artifact. A comment that mentions `@claude`
/// asks the agent to act on the thread and reply in it.
class CommentsPanel extends StatefulWidget {
  const CommentsPanel({super.key});

  @override
  State<CommentsPanel> createState() => _CommentsPanelState();
}

class _CommentsPanelState extends State<CommentsPanel> {
  bool _showResolved = false;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final a = ws.current;
    if (a == null) {
      return Center(child: Text('Open something to see its comments.', style: TextStyle(color: scheme.onSurfaceVariant)));
    }
    final open = ws.project.threadsFor(a.id);
    final resolved = ws.project.threadsFor(a.id, resolved: true).where((t) => t.resolved).toList();

    return ListenableBuilder(
      listenable: ws.agent,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
        children: [
          _Composer(
            key: ValueKey('composer-${a.id}-${ws.commentAnchor}-${ws.commentRequest}'),
            artifact: a,
            anchor: ws.commentAnchor,
            quote: ws.commentQuote,
            pin: ws.commentPin,
          ),
          const SizedBox(height: 14),
          if (open.isEmpty)
            Text(
              a.kind == ArtifactKind.board
                  ? 'No open threads. Comment on the whole board here, or right-click a sticky, a shape '
                        'or an empty spot to pin a comment there. Comments on a card go to its document. '
                        'Write @claude to ask Claude to act on the thread.'
                  : 'No open threads. Comment on the whole page here, on one block from its ⋮⋮ menu, '
                        'or on selected text with the comment button beside it (Ctrl+Alt+M). '
                        'Write @claude to ask Claude to act on the thread.',
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
            ),
          for (final t in open)
            _ThreadCard(
              key: ValueKey('thread-${t.id}'),
              thread: t,
              artifact: a,
              focused: ws.focusedThread == t.id,
            ),
          if (resolved.isNotEmpty)
            TextButton.icon(
              onPressed: () => setState(() => _showResolved = !_showResolved),
              icon: Icon(_showResolved ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18),
              label: Text('${_showResolved ? 'Hide' : 'Show'} ${resolved.length} resolved'),
            ),
          if (_showResolved)
            for (final t in resolved) _ThreadCard(thread: t, artifact: a),
        ],
      ),
    );
  }
}

/// "On the sticky “Hook”", "On a spot on the board", or null.
String? _pinLabel(Project project, Artifact board, BoardPin? pin) {
  if (pin == null) return null;
  if (pin.node == null) return 'On a spot on the board';
  final BoardNode? n;
  try {
    n = project.readBoard(board.id).node(pin.node!);
  } on ProjectException {
    return null;
  }
  if (n == null) return 'On a spot on the board';
  String short(String s) {
    final one = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return one.length > 60 ? '${one.substring(0, 59)}…' : one;
  }

  return switch (n.type) {
    BoardNodeType.sticky => 'On the sticky “${short(n.text ?? '')}”',
    BoardNodeType.shape => 'On the ${n.shape ?? 'shape'} “${short(n.text ?? '')}”',
    BoardNodeType.text => 'On the text “${short(n.text ?? '')}”',
    BoardNodeType.frame => 'On the frame “${short(n.text ?? '')}”',
    BoardNodeType.artifact => 'On the card “${project.artifact(n.artifact ?? '')?.title ?? '?'}”',
  };
}

String? _blockSnippet(Artifact a, String? anchor) {
  if (anchor == null) return null;
  final doc = MarkdownDoc(a.body);
  final b = doc.blockByAnchor(anchor);
  if (b == null) return null;
  return withoutAnchors(doc.blockText(b))
      .replaceAll(RegExp(r'\*\*|__|`|^\s*([-*+]|\d+\.|#+)\s+', multiLine: true), '')
      .replaceAll('\n', ' ')
      .trim();
}

/// How a thread's subject is shown: the quoted words if there are some,
/// otherwise the whole block.
String? _subject(Artifact a, String? anchor, String? quote) {
  final block = _blockSnippet(a, anchor);
  if (block == null) return null;
  return quote == null ? block : '“${quote.replaceAll(RegExp(r'\s+'), ' ')}”';
}

/// Posts a comment as the user (a reply to [threadId], or a new thread on
/// [artifact]) and, if it mentions `@claude`, asks Claude to act on it.
CommentThread? postComment(
  Workspace ws, {
  String? threadId,
  required Artifact artifact,
  String? anchor,
  String? quote,
  BoardPin? pin,
  required String body,
}) {
  final thread = ws.mutate(label: 'Comment', (p) => p.comment(
      threadId: threadId,
      artifactId: artifact.id,
      anchor: anchor,
      quote: quote,
      pin: threadId == null ? pin : null,
      author: 'user',
      body: body,
    ),
  );
  if (thread != null && AgentService.mentionPattern.hasMatch(body)) {
    ws.agent.replyInThread(thread);
  }
  return thread;
}

/// Asks for a comment in a dialog and posts it as a new thread on
/// [artifact]: commenting on a card from a whiteboard.
Future<CommentThread?> commentDialog(BuildContext context, Artifact artifact) async {
  final ws = WorkspaceScope.read(context);
  final body = await showDialog<String>(
    context: context,
    builder: (_) => _CommentDialog(title: artifact.title),
  );
  if (body == null || body.trim().isEmpty) return null;
  return postComment(ws, artifact: artifact, body: body.trim());
}

class _CommentDialog extends StatefulWidget {
  const _CommentDialog({required this.title});
  final String title;

  @override
  State<_CommentDialog> createState() => _CommentDialogState();
}

class _CommentDialogState extends State<_CommentDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Comment on “${widget.title}”'),
    content: SizedBox(
      width: 520,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true): () => Navigator.pop(context, _text.text),
        },
        child: TextField(
          controller: _text,
          autofocus: true,
          minLines: 3,
          maxLines: 10,
          decoration: const InputDecoration(hintText: 'Your comment (@claude to ask Claude)'),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(context, _text.text), child: const Text('Comment')),
    ],
  );
}

class _Composer extends StatefulWidget {
  const _Composer({super.key, required this.artifact, required this.anchor, this.quote, this.pin});
  final Artifact artifact;
  final String? anchor;
  final String? quote;
  final BoardPin? pin;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  final _text = TextEditingController();
  late String? _anchor = widget.anchor;
  late String? _quote = widget.quote;
  late BoardPin? _pin = widget.pin;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _send() {
    final body = _text.text.trim();
    if (body.isEmpty) return;
    final ws = WorkspaceScope.read(context);
    postComment(ws, artifact: widget.artifact, anchor: _anchor, quote: _quote, pin: _pin, body: body);
    _text.clear();
    setState(() {
      _anchor = _quote = null;
      _pin = null;
    });
    ws.commentAnchor = ws.commentQuote = null;
    ws.commentPin = null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ws = WorkspaceScope.of(context);
    final snippet =
        _subject(widget.artifact, _anchor, _quote) ?? _pinLabel(ws.project, widget.artifact, _pin);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (snippet != null)
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.fromLTRB(8, 4, 2, 4),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: scheme.primary, width: 3)),
              color: scheme.primaryContainer.withValues(alpha: 0.35),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(snippet, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                ),
                IconButton(
                  tooltip: 'Comment on the whole page instead',
                  iconSize: 14,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() {
                    _anchor = _quote = null;
                    _pin = null;
                  }),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
        CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.enter, control: true): _send},
          child: TextField(
            controller: _text,
            autofocus: _anchor != null || _pin != null,
            minLines: 2,
            maxLines: 8,
            style: const TextStyle(fontSize: 13.5),
            decoration: InputDecoration(
              hintText: snippet == null
                  ? 'Comment on this ${widget.artifact.kind == ArtifactKind.board ? 'board' : 'page'}… (@claude to ask Claude)'
                  : _pin != null
                  ? 'Comment here…'
                  : _quote == null
                  ? 'Comment on this block…'
                  : 'Comment on the selected text…',
              filled: true,
              fillColor: scheme.surfaceContainerLowest,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Text('Ctrl+Enter', style: TextStyle(fontSize: 11.5, color: scheme.outline)),
            const Spacer(),
            FilledButton.tonal(onPressed: _send, child: const Text('Comment')),
          ],
        ),
      ],
    );
  }
}

class _ThreadCard extends StatefulWidget {
  const _ThreadCard({super.key, required this.thread, required this.artifact, this.focused = false, this.subject = true});
  final CommentThread thread;
  final Artifact artifact;

  /// Says what it is on (a card on a whiteboard says so itself).
  final bool subject;

  /// Scrolled into view and outlined (from a pin on a whiteboard).
  final bool focused;

  @override
  State<_ThreadCard> createState() => _ThreadCardState();
}

class _ThreadCardState extends State<_ThreadCard> {
  final _reply = TextEditingController();
  int _revealed = -1;

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  void _send() {
    final body = _reply.text.trim();
    if (body.isEmpty) return;
    postComment(WorkspaceScope.read(context), threadId: widget.thread.id, artifact: widget.artifact, body: body);
    _reply.clear();
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final t = widget.thread;
    final snippet = _subject(widget.artifact, t.anchor, t.quote) ?? _pinLabel(ws.project, widget.artifact, t.pin);
    final running = ws.agent.threadRuns.contains(t.id);
    if (widget.focused && _revealed != ws.commentRequest) {
      _revealed = ws.commentRequest;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Scrollable.ensureVisible(context, duration: const Duration(milliseconds: 200));
      });
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: t.resolved ? scheme.surfaceContainer : scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: widget.focused ? scheme.primary : scheme.outlineVariant,
          width: widget.focused ? 1.5 : 1,
        ),
      ),
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: !widget.subject
                    ? const SizedBox()
                    : snippet == null
                    ? Text(widget.artifact.kind == ArtifactKind.board ? 'On the whole board' : 'On the whole page', style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant))
                    : InkWell(
                        onTap: t.pin != null ? null : () => ws.open(widget.artifact.id, anchor: t.anchor),
                        child: Container(
                          padding: const EdgeInsets.only(left: 6),
                          decoration: BoxDecoration(
                            border: Border(left: BorderSide(color: scheme.outlineVariant, width: 3)),
                          ),
                          child: Text(
                            snippet,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ),
              ),
              IconButton(
                tooltip: t.resolved ? 'Reopen' : 'Resolve',
                iconSize: 17,
                visualDensity: VisualDensity.compact,
                onPressed: () => ws.mutate(label: 'Resolve thread', (p) => p.resolveThread(t.id, resolved: !t.resolved)),
                icon: Icon(t.resolved ? Icons.undo_rounded : Icons.check_rounded),
              ),
              IconButton(
                tooltip: 'Delete the thread',
                iconSize: 17,
                visualDensity: VisualDensity.compact,
                onPressed: () => ws.mutate(label: 'Delete comment thread', (p) => p.deleteThread(t.id)),
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
          for (final c in t.comments)
            _CommentView(
              comment: c,
              // The only comment goes with its thread, above.
              onDelete: t.comments.length < 2
                  ? null
                  : () => ws.mutate(label: 'Delete comment', (p) => p.deleteComment(t.id, c.id)),
            ),
          if (running)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 8),
                  Expanded(child: Text('Claude is working on it…', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant))),
                  TextButton(onPressed: () => ws.agent.stopThread(t.id), child: const Text('Stop')),
                ],
              ),
            ),
          if (!t.resolved)
            Padding(
              padding: const EdgeInsets.only(top: 6, right: 4),
              child: CallbackShortcuts(
                bindings: {const SingleActivator(LogicalKeyboardKey.enter, control: true): _send},
                child: TextField(
                  controller: _reply,
                  minLines: 1,
                  maxLines: 6,
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'Reply…',
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    suffixIcon: IconButton(
                      iconSize: 16,
                      onPressed: _send,
                      icon: const Icon(Icons.send_rounded),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CommentView extends StatefulWidget {
  const _CommentView({required this.comment, this.onDelete});
  final Comment comment;

  /// Deletes it; shown while the mouse is over it.
  final VoidCallback? onDelete;

  @override
  State<_CommentView> createState() => _CommentViewState();
}

class _CommentViewState extends State<_CommentView> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.read(context);
    final scheme = Theme.of(context).colorScheme;
    final comment = widget.comment;
    final claude = comment.author == 'claude';
    final content = Padding(
      padding: const EdgeInsets.only(top: 8, right: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 9,
                backgroundColor: claude ? const Color(0xFFD97757) : scheme.secondaryContainer,
                child: claude
                    ? const Icon(Icons.auto_awesome, size: 11, color: Colors.white)
                    : Icon(Icons.person_rounded, size: 12, color: scheme.onSecondaryContainer),
              ),
              const SizedBox(width: 6),
              Text(claude ? 'Claude' : 'You', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              const SizedBox(width: 6),
              Text(_ago(comment.created), style: TextStyle(fontSize: 11.5, color: scheme.outline)),
              const Spacer(),
              if (widget.onDelete != null)
                Opacity(
                  opacity: _hover ? 1 : 0,
                  child: IconButton(
                    tooltip: 'Delete this comment',
                    iconSize: 15,
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                    padding: EdgeInsets.zero,
                    onPressed: widget.onDelete,
                    icon: Icon(Icons.close_rounded, color: scheme.outline),
                  ),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 24, top: 2),
            child: DefaultTextStyle.merge(
              style: const TextStyle(fontSize: 13),
              child: SelectionArea(
                child: MarkdownView(
                  source: comment.body,
                  titleOf: (id) => ws.project.artifact(id)?.title,
                  onWikiLink: (id, anchor) => ws.open(id, anchor: anchor),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    if (widget.onDelete == null) return content;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: content,
    );
  }
}

String _ago(String iso) {
  final t = DateTime.tryParse(iso);
  if (t == null) return '';
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  if (d.inDays < 7) return '${d.inDays} d ago';
  final l = t.toLocal();
  return '${l.year}-${l.month.toString().padLeft(2, '0')}-${l.day.toString().padLeft(2, '0')}';
}

/// A comment on a whiteboard, written and read where it is pinned: a new
/// one at [pin] (no [threadId]), or thread [threadId] with its replies.
/// Esc or × closes it; posting a new one shows its thread.
class BoardCommentCard extends StatefulWidget {
  const BoardCommentCard({super.key, required this.board, this.pin, this.threadId, required this.onClose, required this.onPosted});
  final Artifact board;
  final BoardPin? pin;
  final String? threadId;
  final VoidCallback onClose;

  /// A new thread was posted: its id.
  final void Function(String threadId) onPosted;

  @override
  State<BoardCommentCard> createState() => _BoardCommentCardState();
}

class _BoardCommentCardState extends State<BoardCommentCard> {
  final _text = TextEditingController();
  final _field = FocusNode();

  @override
  void initState() {
    super.initState();
    // The board holds the keyboard, so autofocus would not take it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.threadId == null) _field.requestFocus();
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _field.dispose();
    super.dispose();
  }

  void _post() {
    final body = _text.text.trim();
    if (body.isEmpty) return;
    final t = postComment(WorkspaceScope.read(context), artifact: widget.board, pin: widget.pin, body: body);
    if (t != null) widget.onPosted(t.id);
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final thread = widget.threadId == null
        ? null
        : ws.project.threadsFor(widget.board.id).where((t) => t.id == widget.threadId).firstOrNull;
    final label = _pinLabel(ws.project, widget.board, thread?.pin ?? widget.pin);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): widget.onClose},
      child: Material(
        elevation: 6,
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 4, 0),
                child: Row(
                  children: [
                    Icon(Icons.mode_comment_outlined, size: 15, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        label ?? 'Comment',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                      ),
                    ),
                    if (thread != null)
                      IconButton(
                        tooltip: 'Show in the comments panel',
                        iconSize: 16,
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          ws.showComments(thread: thread.id);
                          widget.onClose();
                        },
                        icon: const Icon(Icons.open_in_new_rounded),
                      ),
                    IconButton(
                      tooltip: 'Close (Esc)',
                      iconSize: 16,
                      visualDensity: VisualDensity.compact,
                      onPressed: widget.onClose,
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              if (thread != null)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 420),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
                    child: _ThreadCard(thread: thread, artifact: widget.board, subject: false),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CallbackShortcuts(
                        bindings: {const SingleActivator(LogicalKeyboardKey.enter, control: true): _post},
                        child: TextField(
                          controller: _text,
                          focusNode: _field,
                          minLines: 2,
                          maxLines: 8,
                          style: const TextStyle(fontSize: 13.5),
                          decoration: InputDecoration(
                            hintText: 'Comment here… (@claude to ask Claude)',
                            filled: true,
                            fillColor: scheme.surfaceContainerLowest,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(onPressed: widget.onClose, child: const Text('Cancel')),
                          const SizedBox(width: 4),
                          Tooltip(
                            message: 'Ctrl+Enter',
                            child: FilledButton.tonal(onPressed: _post, child: const Text('Comment')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
