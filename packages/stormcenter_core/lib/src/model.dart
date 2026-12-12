import 'schema.dart';

enum ArtifactKind {
  /// A container for other artifacts. Its body is an optional description.
  folder,

  /// A markdown document.
  document,
  board,
  kanban,

  /// A web page: its [Artifact.url], shown live where the platform can
  /// (WebView2 on Windows), else as a link card. Its body is notes.
  web,
  image,
  pdf,
  video,
  audio,
  file;

  bool get hasFilePayload =>
      this == image ||
      this == pdf ||
      this == video ||
      this == audio ||
      this == file;

  static ArtifactKind parse(Object? value) => ArtifactKind.values.firstWhere(
    (k) => k.name == value,
    orElse: () => ArtifactKind.document,
  );

  static ArtifactKind fromExtension(String ext) => switch (ext.toLowerCase()) {
    '.md' || '.markdown' || '.txt' => document,
    '.png' ||
    '.jpg' ||
    '.jpeg' ||
    '.gif' ||
    '.webp' ||
    '.bmp' ||
    '.svg' => image,
    '.pdf' => pdf,
    '.mp4' || '.webm' || '.mov' || '.mkv' || '.avi' => video,
    '.mp3' || '.wav' || '.ogg' || '.flac' || '.m4a' || '.opus' => audio,
    _ => file,
  };
}

class Artifact {
  Artifact({
    required this.id,
    required this.title,
    this.kind = ArtifactKind.document,
    this.parent,
    this.order = 0,
    List<String>? tags,
    this.type,
    this.status,
    Map<String, Object?>? fields,
    List<FieldDef>? ownFields,
    this.file,
    this.url,
    required this.created,
    required this.updated,
    this.body = '',
  }) : tags = tags ?? [],
       fields = fields ?? {},
       ownFields = ownFields ?? [];

  final String id;
  String title;
  ArtifactKind kind;
  String? parent;
  double order;
  List<String> tags;

  /// What the document is (see [Schema.types]): `idea`, `question`, or a
  /// type of the project's. Null: a plain document.
  String? type;

  /// Where it stands, one of its type's statuses.
  String? status;

  /// Values of its fields (its template's and its own), by key.
  Map<String, Object?> fields;

  /// Fields of its own, beside its template's (a plain document has only
  /// these): defined on the document, without rules. A key its template
  /// also has is the template's.
  List<FieldDef> ownFields;

  /// Payload path relative to the project root (media and boards).
  String? file;

  /// The address of a web page ([ArtifactKind.web]).
  String? url;
  String created;
  String updated;
  String body;

  bool hasTag(String tag) => tags.contains(tag);

  Artifact copy() => Artifact(
    id: id,
    title: title,
    kind: kind,
    parent: parent,
    order: order,
    tags: [...tags],
    type: type,
    status: status,
    fields: {
      for (final e in fields.entries) e.key: e.value is List ? [...e.value as List] : e.value,
    },
    ownFields: [...ownFields],
    file: file,
    url: url,
    created: created,
    updated: updated,
    body: body,
  );

  Map<String, Object?> summaryJson() => {
    'id': id,
    'title': title,
    'kind': kind.name,
    if (parent != null) 'parent': parent,
    'type': ?type,
    'status': ?status,
    if (tags.isNotEmpty) 'tags': tags,
    if (fields.isNotEmpty) 'fields': fields,
    'url': ?url,
  };
}

/// One end of a relation or a comment's target: an artifact, optionally a
/// block inside it.
class Endpoint {
  const Endpoint(this.artifact, [this.anchor]);

  final String artifact;
  final String? anchor;

  factory Endpoint.fromJson(Map<String, Object?> json) =>
      Endpoint(json['artifact'] as String, json['anchor'] as String?);

  Map<String, Object?> toJson() => {
    'artifact': artifact,
    if (anchor != null) 'anchor': anchor,
  };

  @override
  String toString() => anchor == null ? artifact : '$artifact#^$anchor';
}

class Relation {
  Relation({
    required this.id,
    required this.type,
    required this.from,
    required this.to,
    this.note,
    required this.created,
  });

  final String id;
  String type;
  Endpoint from;
  Endpoint to;
  String? note;
  final String created;

  factory Relation.fromJson(Map<String, Object?> json) => Relation(
    id: json['id'] as String,
    type: json['type'] as String? ?? 'related',
    from: Endpoint.fromJson((json['from'] as Map).cast()),
    to: Endpoint.fromJson((json['to'] as Map).cast()),
    note: json['note'] as String?,
    created: json['created'] as String? ?? '',
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type,
    'from': from.toJson(),
    'to': to.toJson(),
    if (note != null) 'note': note,
    'created': created,
  };
}

class Comment {
  Comment({
    required this.id,
    required this.author,
    required this.body,
    required this.created,
  });

  final String id;

  /// `user` or `claude`.
  final String author;
  String body;
  final String created;

  factory Comment.fromJson(Map<String, Object?> json) => Comment(
    id: json['id'] as String,
    author: json['author'] as String? ?? 'user',
    body: json['body'] as String? ?? '',
    created: json['created'] as String? ?? '',
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'author': author,
    'body': body,
    'created': created,
  };
}

/// Where a thread sits on a whiteboard: on a node (it follows the node) or
/// at a point in board coordinates.
class BoardPin {
  const BoardPin.node(String this.node) : x = null, y = null;
  const BoardPin.at(double this.x, double this.y) : node = null;

  final String? node;
  final double? x;
  final double? y;

  static BoardPin? fromJson(Object? json) {
    if (json is! Map) return null;
    final node = json['node'];
    if (node is String && node.isNotEmpty) return BoardPin.node(node);
    final x = json['x'];
    final y = json['y'];
    if (x is num && y is num) return BoardPin.at(x.toDouble(), y.toDouble());
    return null;
  }

  Map<String, Object?> toJson() => node != null ? {'node': node} : {'x': x, 'y': y};

  @override
  String toString() => node != null ? 'node $node' : '(${x!.round()}, ${y!.round()})';
}

class CommentThread {
  CommentThread({
    required this.id,
    required this.artifact,
    this.anchor,
    this.quote,
    this.pin,
    this.resolved = false,
    required this.created,
    List<Comment>? comments,
  }) : comments = comments ?? [];

  final String id;
  String artifact;
  String? anchor;

  /// The text the thread is about, as selected in the rendered block
  /// [anchor] (markdown syntax removed). Null for a whole block or page.
  final String? quote;

  /// On a whiteboard: the node or point the thread is pinned to.
  BoardPin? pin;
  bool resolved;
  final String created;
  final List<Comment> comments;

  factory CommentThread.fromJson(Map<String, Object?> json) => CommentThread(
    id: json['id'] as String,
    artifact: json['artifact'] as String,
    anchor: json['anchor'] as String?,
    quote: json['quote'] as String?,
    pin: BoardPin.fromJson(json['pin']),
    resolved: json['resolved'] as bool? ?? false,
    created: json['created'] as String? ?? '',
    comments: [
      for (final c in (json['comments'] as List? ?? const []))
        Comment.fromJson((c as Map).cast()),
    ],
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'artifact': artifact,
    if (anchor != null) 'anchor': anchor,
    if (quote != null) 'quote': quote,
    if (pin != null) 'pin': pin!.toJson(),
    'resolved': resolved,
    'created': created,
    'comments': [for (final c in comments) c.toJson()],
  };
}

/// [text] as a web address (http or https), or null: `example.com/x`
/// gets `https://`.
String? webAddress(String text) {
  var t = text.trim();
  if (t.isEmpty || t.contains(RegExp(r'\s'))) return null;
  if (!t.contains('://') && RegExp(r'^[\w-]+(\.[\w-]+)+(:\d+)?(/|$)').hasMatch(t)) t = 'https://$t';
  final uri = Uri.tryParse(t);
  if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) return null;
  return t;
}
