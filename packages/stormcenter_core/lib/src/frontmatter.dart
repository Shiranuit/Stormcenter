import 'dart:convert';

import 'package:yaml/yaml.dart';

import 'model.dart';
import 'schema.dart';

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
  final fields = yaml['fields'];
  final own = yaml['ownFields'];
  return Artifact(
    id: id,
    title: yaml['title']?.toString() ?? 'Untitled',
    kind: ArtifactKind.parse(yaml['kind']),
    parent: yaml['parent']?.toString(),
    order: (yaml['order'] as num?)?.toDouble() ?? 0,
    tags: tags is List ? [for (final t in tags) t.toString()] : [],
    type: _text(yaml['type']),
    status: _text(yaml['status']),
    fields: fields is Map ? {for (final e in fields.entries) '${e.key}': _plain(e.value)} : {},
    ownFields: own is Map
        ? [
            for (final e in own.entries)
              if (e.value is Map) FieldDef.fromJson('${e.key}', (_plain(e.value) as Map).cast()).bare,
          ]
        : [],
    file: yaml['file']?.toString(),
    url: _text(yaml['url']),
    created: yaml['created']?.toString() ?? '',
    updated: yaml['updated']?.toString() ?? '',
    body: text.substring(match.end),
  );
}

String? _text(Object? v) => v == null || '$v'.isEmpty ? null : '$v';

/// A YAML value as plain Dart: lists and maps copied, scalars as they are.
Object? _plain(Object? v) => switch (v) {
  YamlList() || List() => [for (final x in v as List) _plain(x)],
  YamlMap() || Map() => {for (final e in (v as Map).entries) '${e.key}': _plain(e.value)},
  _ => v,
};

/// Strings are written JSON-encoded: every JSON string is a valid YAML
/// double-quoted scalar, which avoids YAML's quoting edge cases in titles.
String serializeArtifact(Artifact a) {
  final b = StringBuffer('---\n')
    ..writeln('id: ${jsonEncode(a.id)}')
    ..writeln('title: ${jsonEncode(a.title)}')
    ..writeln('kind: ${a.kind.name}')
    ..writeln('parent: ${a.parent == null ? 'null' : jsonEncode(a.parent)}')
    ..writeln('order: ${a.order}')
    ..writeln('tags: ${jsonEncode(a.tags)}');
  if (a.type != null) b.writeln('type: ${jsonEncode(a.type)}');
  if (a.status != null) b.writeln('status: ${jsonEncode(a.status)}');
  if (a.fields.isNotEmpty) b.writeln('fields: ${jsonEncode(a.fields)}');
  if (a.ownFields.isNotEmpty) b.writeln('ownFields: ${jsonEncode({for (final f in a.ownFields) f.key: f.bare.toJson()})}');
  if (a.file != null) b.writeln('file: ${jsonEncode(a.file)}');
  if (a.url != null) b.writeln('url: ${jsonEncode(a.url)}');
  b
    ..writeln('created: ${jsonEncode(a.created)}')
    ..writeln('updated: ${jsonEncode(a.updated)}')
    ..writeln('---');
  b.write(a.body);
  if (a.body.isNotEmpty && !a.body.endsWith('\n')) b.writeln();
  return b.toString();
}
