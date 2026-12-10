import 'dart:io';

import 'package:path/path.dart' as p;

import 'markdown.dart';
import 'model.dart';
import 'project.dart';

class ImportReport {
  final created = <Artifact>[];
  final relations = <Relation>[];

  /// Favourite list items whose subject could not be found elsewhere.
  final unmatched = <String>[];
}

/// Imports flat brainstorm markdown files, each into a folder of documents.
///
/// Each file becomes a folder titled by its `#` heading, holding a root
/// document of the same title. Every heading down to [splitDepth] becomes a
/// document of its own in that folder, in reading order, and the document it
/// came from keeps an embed where the section was, so reading the root with
/// embeds expanded gives back the original document.
///
/// Sections whose heading contains "favourites" are lists of picks from the
/// rest of the brainstorm. Each item's bold subject is looked up in the other
/// imported artifacts, and a `highlights` relation links the pick to the
/// block where the subject is discussed.
ImportReport importMarkdownFiles(
  Project project,
  List<String> paths, {
  String? parent,
  int splitDepth = 3,
}) {
  final report = ImportReport();
  for (final path in paths) {
    _importFile(project, path, parent, splitDepth, report);
  }
  _linkFavourites(project, report);
  return report;
}

final _numbering = RegExp(r'^\d+(?:\.\d+)*[.)]?\s+');

void _importFile(
  Project project,
  String path,
  String? parent,
  int splitDepth,
  ImportReport report,
) {
  final doc = MarkdownDoc(File(path).readAsStringSync());
  final headings = doc.blocks
      .where((b) => b.type == BlockType.heading)
      .toList();
  final h1 = headings.where((b) => b.level == 1).firstOrNull;
  final title = h1 != null
      ? doc.headingTitle(h1)
      : p.basenameWithoutExtension(path).replaceFirst(RegExp(r'^\d+-'), '');

  // Lines after the H1 heading; sections are cut out of them recursively.
  final lines = doc.lines.sublist(h1 == null ? 0 : h1.end);
  final folder = project.createArtifact(
    title: title,
    parent: parent,
    kind: ArtifactKind.folder,
  );
  final root = project.createArtifact(title: title, parent: folder.id);
  report.created.addAll([folder, root]);
  _fill(project, folder.id, root, lines, 2, splitDepth, report);
}

/// Sets [owner]'s body to [lines] with every level-[level] section replaced
/// by an embed of a new document in [folder], then recurses into each one.
void _fill(
  Project project,
  String folder,
  Artifact owner,
  List<String> lines,
  int level,
  int splitDepth,
  ImportReport report,
) {
  final doc = MarkdownDoc(lines.join('\n'));
  final sections = level > splitDepth
      ? const <Block>[]
      : doc.blocks
            .where((b) => b.type == BlockType.heading && b.level == level)
            .toList();

  final body = <String>[];
  var cursor = 0;
  for (final heading in sections) {
    body.addAll(doc.lines.sublist(cursor, heading.start));
    final (start, end) = _sectionEnd(doc, heading);
    final title = doc.headingTitle(heading).replaceFirst(_numbering, '');
    final child = project.createArtifact(title: title, parent: folder);
    report.created.add(child);
    body.add(embedLine(child.id, child.title));
    _fill(
      project,
      folder,
      child,
      doc.lines.sublist(start + 1, end),
      level + 1,
      splitDepth,
      report,
    );
    cursor = end;
  }
  body.addAll(doc.lines.sublist(cursor));
  // Headings left in the body (deeper than splitDepth) are re-levelled so the
  // artifact reads as a standalone document: its first sub-level is `##`.
  final text = shiftHeadings(_tidy(body), level, 2).join('\n');
  project.updateArtifact(owner.id, body: text.isEmpty ? '' : '$text\n');
}

/// Like [MarkdownDoc.sectionRange] but keeps trailing blank lines with the
/// section, so the parent's remaining text keeps its spacing.
(int, int) _sectionEnd(MarkdownDoc doc, Block heading) {
  for (final b in doc.blocks) {
    if (b.start > heading.start &&
        b.type == BlockType.heading &&
        b.level <= heading.level) {
      return (heading.start, b.start);
    }
  }
  return (heading.start, doc.lines.length);
}

/// Trims leading/trailing blank lines and keeps exactly one blank line
/// between an embed and its neighbours.
List<String> _tidy(List<String> lines) {
  final out = <String>[];
  for (final line in lines) {
    final blank = line.trim().isEmpty;
    if (blank && (out.isEmpty || out.last.trim().isEmpty)) continue;
    final isEmbed = line.trimLeft().startsWith('![[');
    if (isEmbed && out.isNotEmpty && out.last.trim().isNotEmpty) out.add('');
    if (!blank && out.isNotEmpty && out.last.trimLeft().startsWith('![[')) {
      out.add('');
    }
    out.add(line);
  }
  while (out.isNotEmpty && out.last.trim().isEmpty) {
    out.removeLast();
  }
  return out;
}

final _bold = RegExp(r'\*\*(.+?)\*\*');

void _linkFavourites(Project project, ImportReport report) {
  final imported = {for (final a in report.created) a.id};
  final favourites = report.created
      .where((a) => a.title.toLowerCase().contains('favourite'))
      .toList();
  for (final fav in favourites) {
    final doc = MarkdownDoc(fav.body);
    final items = doc.blocks
        .where((b) => b.type == BlockType.listItem)
        .toList();
    for (final item in items) {
      final text = doc.blockText(item);
      final subject = _bold.firstMatch(text)?.group(1);
      if (subject == null) continue;
      final target = _findSubject(project, subject, text, imported, fav.id);
      if (target == null) {
        report.unmatched.add('${fav.title}: $subject');
        continue;
      }
      final fromAnchor = project.anchorBlock(fav.id, snippet: text.trim());
      final toAnchor = project.anchorBlock(target.$1, snippet: target.$2);
      report.relations.add(
        project.link(
          Endpoint(fav.id, fromAnchor),
          Endpoint(target.$1, toAnchor),
          type: 'highlights',
        ),
      );
    }
  }
}

/// Finds the block that introduces [subject]: an exact match (bold first,
/// then plain text), else the block sharing the most significant words with
/// the favourite. Blocks from the favourite's own document win ties.
/// Returns the artifact id and the matched block's text.
(String, String)? _findSubject(
  Project project,
  String subject,
  String itemText,
  Set<String> imported,
  String favourite,
) {
  final home = _rootOf(project, favourite);
  final candidates =
      [
        for (final id in imported)
          if (id != favourite &&
              !project.require(id).title.toLowerCase().contains('favourite'))
            project.require(id),
      ]..sort((a, b) {
        final x = _rootOf(project, a.id) == home ? 0 : 1;
        final y = _rootOf(project, b.id) == home ? 0 : 1;
        return x - y;
      });
  final blocks = [
    for (final a in candidates)
      for (final (doc, b) in () {
        final doc = MarkdownDoc(a.body);
        return [for (final b in doc.blocks) (doc, b)];
      }())
        if (b.type != BlockType.embed && b.type != BlockType.heading)
          (a, doc.blockText(b).trim()),
  ];

  final needle = subject.toLowerCase();
  for (final (a, text) in blocks) {
    if (_bold
        .allMatches(text)
        .any((m) => m.group(1)!.toLowerCase().contains(needle))) {
      return (a.id, text);
    }
  }
  for (final (a, text) in blocks) {
    if (text.toLowerCase().contains(needle)) return (a.id, text);
  }

  final subjectWords = _words(subject);
  final otherWords = _words(itemText).difference(subjectWords);
  if (subjectWords.isEmpty) return null;
  final total = 2 * subjectWords.length + otherWords.length;
  (String, String)? best;
  var bestScore = 0.0;
  for (final (a, text) in blocks) {
    final words = _words(text);
    final shared = subjectWords.intersection(words).length;
    // The bold lead-in is how these notes introduce a subject, so overlap
    // there is the strongest signal.
    final lead = _words(_bold.firstMatch(text)?.group(1) ?? '');
    final leadShared = subjectWords.intersection(lead).length;
    if (shared < 2 && leadShared == 0) continue;
    var score =
        (2 * shared + otherWords.intersection(words).length) / total +
        0.5 * leadShared / subjectWords.length;
    if (_rootOf(project, a.id) == home) score += 0.1;
    if (score > bestScore) {
      bestScore = score;
      best = (a.id, text);
    }
  }
  return bestScore >= 0.4 ? best : null;
}

String _rootOf(Project project, String id) =>
    project.ancestors(id).firstOrNull?.id ?? id;

const _stopwords = {
  'that',
  'this',
  'with',
  'from',
  'into',
  'than',
  'then',
  'they',
  'them',
  'their',
  'there',
  'what',
  'when',
  'where',
  'which',
  'while',
  'your',
  'have',
  'only',
  'over',
  'also',
  'each',
  'every',
  'more',
  'most',
  'some',
  'like',
  'just',
  'after',
  'before',
  'about',
  'other',
  'same',
  'does',
  'make',
  'makes',
};

Set<String> _words(String text) => {
  for (final w in text.toLowerCase().split(RegExp(r'[^a-z0-9]+')))
    if (w.length >= 4 && !_stopwords.contains(w))
      w.endsWith('s') && !w.endsWith('ss') ? w.substring(0, w.length - 1) : w,
};
