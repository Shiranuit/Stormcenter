import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../state/workspace.dart';
import 'fields.dart';
import 'dialogs.dart';
import 'document/markdown_view.dart';
import 'style.dart';
import 'toast.dart';
import 'clipped_text.dart';

/// Right-hand panel: typed relations, backlinks and details of the open
/// artifact.
class RelationsPanel extends StatelessWidget {
  const RelationsPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final a = ws.current;
    if (a == null) {
      return Center(
        child: Text('Open something to see its links.', style: TextStyle(color: scheme.onSurfaceVariant)),
      );
    }

    final relations = ws.project.relationsOf(a.id)
      ..sort((x, y) => x.type.compareTo(y.type));
    final backlinks = ws
        .backlinks(a.id)
        .where((l) => !(l.link.embed && l.source.id == a.parent))
        .map((l) => l.source)
        .toSet()
        .toList();
    // Where it is placed: a click opens the board on its card.
    final shown = a.kind == ArtifactKind.folder ? const <({Artifact view, String? column})>[] : ws.project.shownOn(a.id);

    return ColoredBox(
      color: scheme.surfaceContainerLow,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
        children: [
          // The document's type, status and fields, when the page layout
          // puts them here rather than at the top of the page.
          if (AppScope.pageLayout(context).panel && FieldsPanel.shows(ws.project.schema, a)) ...[
            _SectionTitle(
              'Properties',
              action: IconButton(
                tooltip: 'Show them at the top of the page',
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.vertical_align_top_rounded),
                onPressed: () => AppScope.read(context).setPageLayout(propertiesInPanel: false),
              ),
            ),
            FieldsPanel(artifact: a),
            const SizedBox(height: 18),
          ],
          _SectionTitle(
            'Relations',
            count: relations.length,
            action: IconButton(
              tooltip: 'Add relation',
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.add_rounded),
              onPressed: () => showLinkDialog(context, from: Endpoint(a.id)),
            ),
          ),
          if (relations.isEmpty)
            _Muted('None yet. Link this to related ideas, questions it raises, or things it depends on.'),
          for (final r in relations) _RelationTile(relation: r, here: a.id),
          const SizedBox(height: 18),
          _SectionTitle('Linked from', count: backlinks.length),
          if (backlinks.isEmpty) _Muted('No other document links here.'),
          for (final source in backlinks)
            _ArtifactLink(artifact: source, onTap: () => ws.open(source.id)),
          if (a.kind != ArtifactKind.folder) ...[
            const SizedBox(height: 18),
            _SectionTitle('On boards', count: shown.length),
            if (shown.isEmpty) _Muted('Not on a whiteboard or Kanban yet.'),
            for (final (:view, :column) in shown)
              _ArtifactLink(
                artifact: view,
                detail: column,
                onTap: () => view.kind == ArtifactKind.board ? ws.showOnBoard(view.id, a.id) : ws.open(view.id),
              ),
          ],
          const SizedBox(height: 18),
          const _SectionTitle('Details'),
          _Detail('Kind', a.kind.name),
          if (a.kind == ArtifactKind.folder) _Detail('Contains', '${ws.project.children(a.id).length}'),
          _Detail('Updated', _date(a.updated)),
          _Detail('Created', _date(a.created)),
          _Detail(
            'Id',
            a.id,
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: '[[${a.id}|${a.title}]]'));
              if (context.mounted) {
                showToast(context, 'Link copied', duration: const Duration(seconds: 2));
              }
            },
          ),
        ],
      ),
    );
  }

  static String _date(String iso) {
    final d = DateTime.tryParse(iso)?.toLocal();
    if (d == null) return '—';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }
}

class _RelationTile extends StatefulWidget {
  const _RelationTile({required this.relation, required this.here});
  final Relation relation;
  final String here;

  @override
  State<_RelationTile> createState() => _RelationTileState();
}

class _RelationTileState extends State<_RelationTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final r = widget.relation;
    final outgoing = r.from.artifact == widget.here;
    final mine = outgoing ? r.from : r.to;
    final other = outgoing ? r.to : r.from;
    final target = ws.project.artifact(other.artifact);

    String? snippet(Endpoint e) {
      if (e.anchor == null) return null;
      final a = ws.project.artifact(e.artifact);
      if (a == null) return null;
      final doc = MarkdownDoc(a.body);
      final b = doc.blockByAnchor(e.anchor!);
      if (b == null) return null;
      final text = withoutAnchors(doc.blockText(b))
          .replaceAll(RegExp(r'\*\*|__|`|^\s*([-*+]|\d+\.)\s+', multiLine: true), '')
          .replaceAll('\n', ' ')
          .trim();
      return text;
    }

    final mySnippet = snippet(mine);
    final otherSnippet = snippet(other);
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: target == null ? null : () => ws.open(other.artifact, anchor: other.anchor),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      outgoing ? Icons.arrow_forward_rounded : Icons.arrow_back_rounded,
                      size: 13,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: scheme.tertiaryContainer,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        r.type,
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: scheme.onTertiaryContainer),
                      ),
                    ),
                    const Spacer(),
                    SizedBox(
                      height: 20,
                      width: 24,
                      child: _hover
                          ? IconButton(
                              tooltip: 'Remove relation',
                              padding: EdgeInsets.zero,
                              iconSize: 15,
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () => ws.mutate(label: 'Remove relation', (p) => p.unlink(r.id)),
                            )
                          : null,
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (target != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: artifactIcon(context, target, size: 14),
                      ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        target?.title ?? 'Missing artifact',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: target == null ? scheme.error : scheme.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
                if (otherSnippet != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3, left: 20),
                    child: Text(otherSnippet, maxLines: 2, overflow: TextOverflow.ellipsis, style: muted),
                  ),
                if (mySnippet != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: InkWell(
                      onTap: () => ws.open(widget.here, anchor: mine.anchor),
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: 'here: ', style: muted.copyWith(fontWeight: FontWeight.w600)),
                            TextSpan(text: mySnippet),
                          ],
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: muted,
                      ),
                    ),
                  ),
                if (r.note != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(r.note!, style: muted.copyWith(fontStyle: FontStyle.italic)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title, {this.count, this.action});
  final String title;
  final int? count;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: SizedBox(
        height: 28,
        child: Row(
          children: [
            Text(
              title.toUpperCase(),
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 0.6,
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (count != null && count! > 0) ...[
              const SizedBox(width: 6),
              Text('$count', style: TextStyle(fontSize: 11, color: scheme.outline)),
            ],
            const Spacer(),
            ?action,
          ],
        ),
      ),
    );
  }
}

class _Muted extends StatelessWidget {
  const _Muted(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Text(
      text,
      style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

class _ArtifactLink extends StatelessWidget {
  const _ArtifactLink({required this.artifact, required this.onTap, this.detail});
  final Artifact artifact;
  final VoidCallback onTap;

  /// Muted text after the title (a Kanban's column).
  final String? detail;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
        child: Row(
          children: [
            artifactIcon(context, artifact, size: 14),
            const SizedBox(width: 8),
            Expanded(
              child: ClippedText(artifact.title, style: const TextStyle(fontSize: 13)),
            ),
            if (detail case final d?)
              Text(d, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail(this.label, this.value, {this.onTap});
  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 76,
            child: Text(label, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          ),
          Expanded(
            child: InkWell(
              onTap: onTap,
              child: Text(
                value,
                style: TextStyle(
                  fontSize: 12,
                  color: onTap == null ? scheme.onSurface : scheme.primary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
