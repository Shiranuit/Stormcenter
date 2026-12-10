import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../agent/agent_service.dart';
import '../app/theme.dart';
import '../state/workspace.dart';
import 'document/markdown_view.dart';

/// Chat with the local Claude Code agent about the project.
class AgentPanel extends StatefulWidget {
  const AgentPanel({super.key});

  @override
  State<AgentPanel> createState() => _AgentPanelState();
}

class _AgentPanelState extends State<AgentPanel> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  bool _withContext = true;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _send() {
    final ws = WorkspaceScope.read(context);
    final text = _input.text.trim();
    if (text.isEmpty || ws.agent.chatRunning) return;
    _input.clear();
    ws.agent.send(text, viewing: _withContext ? ws.current : null);
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final agent = ws.agent;

    return ListenableBuilder(
      listenable: agent,
      builder: (context, _) {
        final entries = agent.chat.reversed.toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 4, 0),
              child: Row(
                children: [
                  Text(
                    'Claude Code, on this project',
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'New conversation',
                    iconSize: 17,
                    visualDensity: VisualDensity.compact,
                    onPressed: agent.chatRunning || agent.chat.isEmpty ? null : agent.newConversation,
                    icon: const Icon(Icons.add_comment_outlined),
                  ),
                ],
              ),
            ),
            Expanded(
              child: entries.isEmpty
                  ? _EmptyChat(onPick: (s) => setState(() => _input.text = s))
                  : ListView.builder(
                      controller: _scroll,
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      itemCount: entries.length,
                      itemBuilder: (context, i) => _EntryView(entry: entries[i]),
                    ),
            ),
            if (agent.chatRunning)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 8, 4),
                child: Row(
                  children: [
                    const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(agent.status ?? 'Starting…', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                    ),
                    TextButton(onPressed: agent.stop, child: const Text('Stop')),
                  ],
                ),
              ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (ws.current != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilterChip(
                        selected: _withContext,
                        onSelected: (v) => setState(() => _withContext = v),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        label: Text(
                          'About: ${ws.current!.title}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  const SizedBox(height: 6),
                  CallbackShortcuts(
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.enter): _send,
                    },
                    child: TextField(
                      controller: _input,
                      minLines: 2,
                      maxLines: 8,
                      style: const TextStyle(fontSize: 13.5),
                      decoration: InputDecoration(
                        hintText: 'Ask Claude… (Enter to send, Shift+Enter for a new line)',
                        filled: true,
                        fillColor: scheme.surfaceContainerLowest,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        suffixIcon: IconButton(
                          tooltip: 'Send',
                          onPressed: agent.chatRunning ? null : _send,
                          icon: const Icon(Icons.arrow_upward_rounded),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _EntryView extends StatefulWidget {
  const _EntryView({required this.entry});
  final ChatEntry entry;

  @override
  State<_EntryView> createState() => _EntryViewState();
}

class _EntryViewState extends State<_EntryView> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.read(context);
    final scheme = Theme.of(context).colorScheme;
    final e = widget.entry;
    switch (e.role) {
      case ChatRole.user:
        return Align(
          alignment: Alignment.centerRight,
          child: Container(
            margin: const EdgeInsets.only(top: 10, bottom: 4, left: 30),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: SelectionArea(
              child: Text(e.text, style: TextStyle(fontSize: 13.5, color: scheme.onPrimaryContainer)),
            ),
          ),
        );
      case ChatRole.assistant:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: DefaultTextStyle.merge(
            style: const TextStyle(fontSize: 13.5),
            child: SelectionArea(
              child: MarkdownView(
                source: e.text,
                titleOf: (id) => ws.project.artifact(id)?.title,
                onWikiLink: (id, anchor) => ws.open(id, anchor: anchor),
              ),
            ),
          ),
        );
      case ChatRole.tool:
        return InkWell(
          onTap: e.detail == null ? null : () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.bolt_rounded, size: 14, color: scheme.outline),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        e.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
                if (_open && e.detail != null)
                  Container(
                    margin: const EdgeInsets.only(top: 4, left: 18),
                    padding: const EdgeInsets.all(8),
                    color: scheme.surfaceContainer,
                    child: Text(e.detail!, style: TextStyle(fontFamily: monoFont, fontSize: 11, color: scheme.onSurfaceVariant)),
                  ),
              ],
            ),
          ),
        );
      case ChatRole.error:
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: scheme.errorContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(e.text, style: TextStyle(fontSize: 12.5, color: scheme.onErrorContainer)),
        );
      case ChatRole.info:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(e.text, style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: scheme.outline)),
        );
    }
  }
}

class _EmptyChat extends StatelessWidget {
  const _EmptyChat({required this.onPick});
  final void Function(String text) onPick;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const ideas = [
      'What open questions does this raise? Add them as questions under it.',
      'Find ideas elsewhere in the project that relate to this, and link them.',
      'Put the key ideas of this page on a new whiteboard, connected.',
      'Which parked ideas are worth picking back up?',
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Icon(Icons.auto_awesome, color: scheme.outlineVariant, size: 30),
        const SizedBox(height: 8),
        Text(
          'Claude works on this project with the same tools you have: it can read, create, link, '
          'promote, comment and lay things out on boards. Changes appear live.',
          style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        for (final idea in ideas)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              ),
              onPressed: () => onPick(idea),
              child: Text(idea, style: const TextStyle(fontSize: 12.5)),
            ),
          ),
      ],
    );
  }
}
