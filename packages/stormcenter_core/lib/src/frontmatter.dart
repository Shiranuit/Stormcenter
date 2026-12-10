import 'dart:convert';

import 'package:yaml/yaml.dart';

import 'model.dart';

class ArtifactFormatException implements Exception {
  ArtifactFormatException(this.message);
  final String message;
  @override
  String toString() => message;
}

final _frontmatter = RegExp(r'^---\r?\n([\s\S]*?)\r?\n---[ \t]*(?:\r?\n|$)');

Artifact parseArtifact(String text) {
  final match = _frontmatter.firstMatch(text);
  if (match == null) throw ArtifactFormatException('missing frontmatter');
  final yaml = loadYaml(match.group(1)!);
  if (yaml is! Map) throw ArtifactFormatException('frontmatter is not a map');
  final id = yaml['id']?.toString();
  if (id == null || id.isEmpty) {
    throw ArtifactFormatException('frontmatter has no id');
  }
  final tags = yaml['tags'];
  return Artifact(
    id: id,
    title: yaml['title']?.toString() ?? 'Untitled',
    kind: ArtifactKind.parse(yaml['kind']),
    parent: yaml['parent']?.toString(),
    order: (yaml['order'] as num?)?.toDouble() ?? 0,
    status: ArtifactStatus.parse(yaml['status']),
    tags: tags is List ? [for (final t in tags) t.toString()] : [],
    file: yaml['file']?.toString(),
    created: yaml['created']?.toString() ?? '',
    updated: yaml['updated']?.toString() ?? '',
    body: text.substring(match.end),
  );
}

/// Strings are written JSON-encoded: every JSON string is a valid YAML
/// double-quoted scalar, which avoids YAML's quoting edge cases in titles.
String serializeArtifact(Artifact a) {
  final b = StringBuffer('---\n')
    ..writeln('id: ${jsonEncode(a.id)}')
    ..writeln('title: ${jsonEncode(a.title)}')
    ..writeln('kind: ${a.kind.name}')
    ..writeln('parent: ${a.parent == null ? 'null' : jsonEncode(a.parent)}')
    ..writeln('order: ${a.order}')
    ..writeln('status: ${a.status.name}')
    ..writeln('tags: ${jsonEncode(a.tags)}');
  if (a.file != null) b.writeln('file: ${jsonEncode(a.file)}');
  b
    ..writeln('created: ${jsonEncode(a.created)}')
    ..writeln('updated: ${jsonEncode(a.updated)}')
    ..writeln('---');
  b.write(a.body);
  if (a.body.isNotEmpty && !a.body.endsWith('\n')) b.writeln();
  return b.toString();
}
