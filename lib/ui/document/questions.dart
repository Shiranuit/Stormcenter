import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/workspace.dart';
import '../dialogs.dart';
import '../style.dart';

/// On a question's page: what it is about, how to answer it, and what its
/// answer shaped.
class QuestionBar extends StatelessWidget {
  const QuestionBar({super.key, required this.question});
  final Artifact question;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final q = question;
    final answered = q.status == ProjectSchema.answered;
    final status = statusOf(ws.project.schema, q);
    final color = status == null ? questionColor : statusColor(status, scheme);
    final about = ws.project.aboutOf(q.id);
    final shaped = ws.project.shapedBy(q.id);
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
                Icon(status == null ? questionIcon : statusIcon(status), size: 18, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    answered
                        ? 'Answered'
                        : q.status == ProjectSchema.leaning
                        ? 'Open question · leaning towards an answer'
                        : 'Open question',
                    style: TextStyle(fontWeight: FontWeight.w600, color: color),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _linkShaped(context, q),
                  icon: const Icon(Icons.link_rounded, size: 16),
                  label: const Text('Link what it shaped…'),
                ),
                const SizedBox(width: 4),
                if (answered)
                  TextButton(
                    onPressed: () => ws.mutate(label: 'Reopen question', (p) => p.reopen(q.id)),
                    child: const Text('Reopen'),
                  )
                else
                  FilledButton.tonalIcon(
                    onPressed: () => _markAnswered(context, q),
                    icon: const Icon(Icons.check_rounded, size: 16),
                    label: const Text('Mark answered'),
                    style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                  ),
              ],
            ),
            if (!answered && shaped.isEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'Write the answer under an "## Answer" heading, or mark it answered and type it.',
                style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
              ),
            ],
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
            if (shaped.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    answered
                        ? 'Shaped'
                        : q.status == ProjectSchema.leaning
                        ? 'Leaning towards'
                        : 'Shapes',
                    style: label,
                  ),
                  for (final a in shaped) _ArtifactChip(id: a.id),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Links [question] to a document its answer shaped (the decision it led
/// to, or the idea it changed), picked by search.
Future<void> _linkShaped(BuildContext context, Artifact question) async {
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
              hint: 'Which document did its answer shape?',
              exclude: {question.id},
              onPick: (hit) => Navigator.pop(dialogContext, hit.artifact.id),
            ),
          ),
        ),
      ),
    ),
  );
  if (picked == null) return;
  ws.mutate(
    label: 'Link what it shaped',
    (p) => p.link(Endpoint(question.id), Endpoint(picked), type: Project.shapesRelation),
  );
}

/// Marks [q] answered. A question holding no answer yet asks for it first,
/// and gets it under "## Answer".
Future<void> _markAnswered(BuildContext context, Artifact q) async {
  final ws = WorkspaceScope.read(context);
  String? text;
  if (!ws.project.hasAnswer(q)) {
    text = await promptText(
      context,
      title: 'Answer',
      hint: 'Written under "## Answer" in the question',
      action: 'Mark answered',
    );
    if (text == null || text.trim().isEmpty) return;
  }
  ws.mutate(label: 'Mark answered', (p) => p.answer(q.id, text: text));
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
    final open = all.where((q) => q.isOpenQuestion).toList();
    final answered = all.where((q) => !q.isOpenQuestion).toList();

    Widget row(Artifact q) {
      final isOpen = q.isOpenQuestion;
      return InkWell(
        borderRadius: BorderRadius.circular(5),
        onTap: () => ws.open(q.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
          child: Row(
            children: [
              artifactIcon(context, q, size: 16),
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
    final a = ws.project.artifact(id);
    if (a == null) return const SizedBox.shrink();
    return ActionChip(
      avatar: artifactIcon(context, a, size: 14),
      label: Text(anchor == null ? a.title : '${a.title} (a block)', overflow: TextOverflow.ellipsis),
      labelStyle: const TextStyle(fontSize: 12.5),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      onPressed: () => ws.open(id, anchor: anchor),
    );
  }
}
