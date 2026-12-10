import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/workspace.dart';
import '../dialogs.dart';
import '../style.dart';

bool isQuestion(Artifact a) =>
    a.hasTag(BuiltInTag.question) || a.hasTag(BuiltInTag.answered);

/// On a question's page: what it is about, how to answer it, and what
/// answers it.
class QuestionBar extends StatelessWidget {
  const QuestionBar({super.key, required this.question});
  final Artifact question;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final q = question;
    final answered = q.hasTag(BuiltInTag.answered);
    final color = builtInTagColors[answered ? BuiltInTag.answered : BuiltInTag.question]!;
    final about = ws.project.aboutOf(q.id);
    final answers = ws.project.answersTo(q.id);
    final label = TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant);

    return Padding(
      padding: const EdgeInsets.only(left: 28, top: 10, bottom: 4),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(builtInTagIcon(answered ? BuiltInTag.answered : BuiltInTag.question), size: 18, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    answered ? 'Answered' : 'Open question',
                    style: TextStyle(fontWeight: FontWeight.w600, color: color),
                  ),
                ),
                AnswerButton(question: q, label: answered ? 'Add an answer' : 'Answer'),
                if (answered)
                  TextButton(
                    onPressed: () => ws.mutate(label: 'Reopen question', (p) => p.reopen(q.id)),
                    child: const Text('Reopen'),
                  ),
              ],
            ),
            if (about.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('About', style: label),
                  for (final e in about) _ArtifactChip(id: e.artifact, anchor: e.anchor),
                ],
              ),
            ],
            if (answers.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('Answered by', style: label),
                  for (final a in answers) _ArtifactChip(id: a.id),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// "Answer ▾": write it here, answer with a new or existing document, or
/// just mark it answered.
class AnswerButton extends StatelessWidget {
  const AnswerButton({super.key, required this.question, this.label = 'Answer'});
  final Artifact question;
  final String label;

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      builder: (context, controller, _) => FilledButton.tonalIcon(
        onPressed: () => controller.isOpen ? controller.close() : controller.open(),
        icon: const Icon(Icons.reply_rounded, size: 16),
        label: Text(label),
        style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
      ),
      menuChildren: [
        MenuItemButton(
          leadingIcon: const Icon(Icons.edit_note_rounded, size: 18),
          onPressed: () => _writeHere(context),
          child: const Text('Write the answer here…'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.note_add_outlined, size: 18),
          onPressed: () => _newDocument(context),
          child: const Text('Answer with a new document…'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.link_rounded, size: 18),
          onPressed: () => _pickDocument(context),
          child: const Text('A document already answers it…'),
        ),
        if (question.hasTag(BuiltInTag.question))
          MenuItemButton(
            leadingIcon: Icon(builtInTagIcon(BuiltInTag.answered), size: 18),
            onPressed: () => WorkspaceScope.read(context).mutate(
              label: 'Answer',
              (p) => p.answer(question.id),
            ),
            child: const Text('Just mark it answered'),
          ),
      ],
    );
  }

  Future<void> _writeHere(BuildContext context) async {
    final ws = WorkspaceScope.read(context);
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _AnswerDialog(question: question.title),
    );
    if (text == null || text.trim().isEmpty) return;
    ws.mutate(label: 'Answer', (p) => p.answer(question.id, text: text));
  }

  Future<void> _newDocument(BuildContext context) async {
    final ws = WorkspaceScope.read(context);
    final title = await promptText(
      context,
      title: 'Answer with a new document',
      hint: 'Its title',
      action: 'Create',
    );
    if (title == null || title.trim().isEmpty) return;
    final doc = ws.mutate(label: 'Answer', (p) {
      final doc = p.createArtifact(title: title, parent: question.parent);
      p.answer(question.id, by: doc.id);
      return doc;
    });
    if (doc != null) ws.open(doc.id);
  }

  Future<void> _pickDocument(BuildContext context) async {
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
                hint: 'Which document answers it?',
                exclude: {question.id},
                onPick: (hit) => Navigator.pop(dialogContext, hit.artifact.id),
              ),
            ),
          ),
        ),
      ),
    );
    if (picked == null) return;
    ws.mutate(label: 'Answer', (p) => p.answer(question.id, by: picked));
  }
}

class _AnswerDialog extends StatefulWidget {
  const _AnswerDialog({required this.question});
  final String question;

  @override
  State<_AnswerDialog> createState() => _AnswerDialogState();
}

class _AnswerDialogState extends State<_AnswerDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.question),
    content: SizedBox(
      width: 560,
      child: TextField(
        controller: _text,
        autofocus: true,
        minLines: 4,
        maxLines: 14,
        decoration: const InputDecoration(hintText: 'The answer (markdown)'),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(context, _text.text), child: const Text('Answer')),
    ],
  );
}

/// On any other page: the questions asked about it, open ones first.
class QuestionsAbout extends StatelessWidget {
  const QuestionsAbout({super.key, required this.artifact});
  final Artifact artifact;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final all = ws.project.questionsAbout(artifact.id);
    if (all.isEmpty) return const SizedBox.shrink();
    final open = all.where((q) => q.hasTag(BuiltInTag.question)).toList();
    final answered = all.where((q) => !q.hasTag(BuiltInTag.question)).toList();

    Widget row(Artifact q) {
      final isOpen = q.hasTag(BuiltInTag.question);
      return InkWell(
        borderRadius: BorderRadius.circular(5),
        onTap: () => ws.open(q.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
          child: Row(
            children: [
              artifactIcon(q, scheme, size: 16),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  q.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: isOpen ? scheme.onSurface : scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(left: 28, top: 10, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            open.isEmpty
                ? 'QUESTIONS · all answered'
                : 'QUESTIONS · ${open.length} open${answered.isEmpty ? '' : ', ${answered.length} answered'}',
            style: TextStyle(fontSize: 11, letterSpacing: 0.6, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 4),
          for (final q in open) row(q),
          for (final q in answered) row(q),
        ],
      ),
    );
  }
}

class _ArtifactChip extends StatelessWidget {
  const _ArtifactChip({required this.id, this.anchor});
  final String id;
  final String? anchor;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final a = ws.project.artifact(id);
    if (a == null) return const SizedBox.shrink();
    return ActionChip(
      avatar: artifactIcon(a, scheme, size: 14),
      label: Text(anchor == null ? a.title : '${a.title} (a block)', overflow: TextOverflow.ellipsis),
      labelStyle: const TextStyle(fontSize: 12.5),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      onPressed: () => ws.open(id, anchor: anchor),
    );
  }
}
