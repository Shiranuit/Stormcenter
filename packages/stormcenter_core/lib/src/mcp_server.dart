import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_mcp/server.dart';
import 'package:path/path.dart' as p;

import 'board.dart';
import 'kanban.dart';
import 'markdown.dart';
import 'model.dart';
import 'project.dart';

const _instructions = '''
Stormcenter project: folders of documents (markdown), whiteboards, Kanbans, images and other media, linked by typed relations, with comment threads.

- Every artifact has an id, a title, a folder (`parent`, null at the top level), tags and a markdown body.
- Only folders hold other items. Documents never contain documents: relate them with links and relations instead.
- Tags say what a thing is and group across folders (list_tags, search tag:x). Built-in tags: question (an open question), answered, parked (deliberately deferred), decided, dropped.
- Blocks inside a body can carry an anchor `^abc123` at the end of their last line. Use anchor_block to get or add one, then point relations or comments at it.
- `[[id]]`, `[[id|label]]` and `[[id#^anchor|label]]` are links. A line holding only `![[id|Title]]` embeds a child artifact.
- Prefer small, precise changes: edit_body (exact-match replace) over rewriting a whole body, and promote to split a section into its own artifact instead of copying text.
- Record unanswered questions with ask_question (a document tagged question, linked to what it is about) and deferred ideas as documents tagged parked, in the folder of the topic they belong to, rather than burying them in prose. When a question gets answered, use answer_question: write the answer in it, or point at the document that answers it.
- Comments you write are attributed to claude.''';

/// MCP server exposing a [Project] over stdio. Every call first reloads
/// whatever changed on disk, so edits from the app are always visible.
base class StormcenterMcpServer extends MCPServer with ToolsSupport {
  StormcenterMcpServer(super.channel, this.project)
    : super.fromStreamChannel(
        implementation: Implementation(name: 'stormcenter', version: '0.1.0'),
        instructions: _instructions,
      ) {
    for (final (tool, handler) in _tools) {
      registerTool(tool, (request) => _guard(request, handler));
    }
  }

  final Project project;

  late final List<
    (Tool, FutureOr<CallToolResult> Function(Map<String, Object?>))
  >
  _tools = [
    (
      Tool(
        name: 'project_overview',
        description:
            'Project name, counts by kind and built-in tag, the top two levels '
            'of the folder tree, and any unreadable files. Start here.',
        inputSchema: Schema.object(),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _overview,
    ),
    (
      Tool(
        name: 'get_tree',
        description: 'The folder tree below a folder (or the whole project).',
        inputSchema: Schema.object(
          properties: {
            'root': Schema.string(
              description: 'Folder id; omit for the whole project.',
            ),
            'depth': Schema.int(description: 'Levels to show (default 3).'),
          },
        ),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _tree,
    ),
    (
      Tool(
        name: 'search',
        description:
            'Full-text search over titles, bodies and tags (all words must '
            'match). Filter with the kind/tag arguments or inline '
            '`kind:board`, `tag:x`. With no words, lists everything matching '
            'the filters, e.g. every open question with tag:question.',
        inputSchema: Schema.object(
          properties: {
            'query': Schema.string(),
            'kind': Schema.string(description: _kindList),
            'tag': Schema.string(),
            'limit': Schema.int(description: 'Default 20.'),
          },
        ),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _search,
    ),
    (
      Tool(
        name: 'read_artifact',
        description:
            'An artifact with its metadata, place in the tree, relations, '
            'backlinks and open comment count, then its body. Images are '
            'returned as images. Set expand_embeds to inline embedded '
            'documents (reads a promoted or imported document in full).',
        inputSchema: Schema.object(
          properties: {'id': Schema.string(), 'expand_embeds': Schema.bool()},
          required: ['id'],
        ),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _read,
    ),
    (
      Tool(
        name: 'create_artifact',
        description:
            'Creates a document, a folder, a whiteboard or a Kanban board. '
            'For an open question use ask_question instead.',
        inputSchema: Schema.object(
          properties: {
            'title': Schema.string(),
            'kind': Schema.string(
              description:
                  'document (default), folder (the only container), board '
                  '(whiteboard) or kanban (prioritisation columns).',
            ),
            'parent': Schema.string(
              description: 'Folder id; omit for top level.',
            ),
            'after': Schema.string(
              description: 'Sibling id to place it after; default last.',
            ),
            'body': Schema.string(description: 'Markdown.'),
            'tags': Schema.list(items: Schema.string()),
            'template': Schema.string(
              description:
                  'Kanban only: priority (Now/Next/Later, default), questions '
                  '(Open/Answered/Decided tied to the question, answered and '
                  'decided tags, showing this folder) or empty.',
            ),
          },
          required: ['title'],
        ),
      ),
      _create,
    ),
    (
      Tool(
        name: 'update_artifact',
        description:
            'Changes title, tags (the full new list), or replaces the whole '
            'body. For partial body changes use edit_body.',
        inputSchema: Schema.object(
          properties: {
            'id': Schema.string(),
            'title': Schema.string(),
            'tags': Schema.list(items: Schema.string()),
            'body': Schema.string(),
          },
          required: ['id'],
        ),
      ),
      _update,
    ),
    (
      Tool(
        name: 'edit_body',
        description:
            'Replaces old_text with new_text in an artifact body. old_text '
            'must occur exactly once.',
        inputSchema: Schema.object(
          properties: {
            'id': Schema.string(),
            'old_text': Schema.string(),
            'new_text': Schema.string(),
          },
          required: ['id', 'old_text', 'new_text'],
        ),
      ),
      _editBody,
    ),
    (
      Tool(
        name: 'move_artifact',
        description:
            'Moves an artifact into a folder (omit parent for the top level), '
            'after a given sibling, first, or last by default.',
        inputSchema: Schema.object(
          properties: {
            'id': Schema.string(),
            'parent': Schema.string(description: 'Folder id.'),
            'after': Schema.string(),
            'first': Schema.bool(),
          },
          required: ['id'],
        ),
      ),
      _move,
    ),
    (
      Tool(
        name: 'delete_artifact',
        description:
            'Moves an artifact (a folder with its contents when recursive) to the '
            "project's trash, with its relations, comments and board "
            'placements. Ask the user before deleting their content.',
        inputSchema: Schema.object(
          properties: {'id': Schema.string(), 'recursive': Schema.bool()},
          required: ['id'],
        ),
        annotations: ToolAnnotations(destructiveHint: true),
      ),
      _delete,
    ),
    (
      Tool(
        name: 'import_file',
        description:
            'Copies a local file (markdown, image, pdf, video, audio...) into '
            'the project as a new artifact.',
        inputSchema: Schema.object(
          properties: {
            'path': Schema.string(
              description: 'Absolute path on this machine.',
            ),
            'parent': Schema.string(description: 'Folder id.'),
            'title': Schema.string(),
          },
          required: ['path'],
        ),
      ),
      _import,
    ),
    (
      Tool(
        name: 'promote',
        description:
            'Turns a heading section (or a single block) into its own '
            'document in the same folder, leaving an embed in its place '
            '(or a plain link with as_link). '
            'Relations and comments on moved blocks follow. Identify the block '
            'by anchor, heading title, or a text snippet.',
        inputSchema: Schema.object(
          properties: {
            'id': Schema.string(),
            'anchor': Schema.string(),
            'heading': Schema.string(),
            'snippet': Schema.string(),
            'title': Schema.string(
              description: 'Defaults to the heading or the bold subject.',
            ),
            'tags': Schema.list(items: Schema.string()),
            'as_link': Schema.bool(
              description: 'Leave a [[link]] instead of an embed, so the '
                  'text no longer shows in the original.',
            ),
          },
          required: ['id'],
        ),
      ),
      _promote,
    ),
    (
      Tool(
        name: 'anchor_block',
        description:
            'Returns the anchor of a block (found by heading title or text '
            'snippet), adding one if it has none.',
        inputSchema: Schema.object(
          properties: {
            'id': Schema.string(),
            'heading': Schema.string(),
            'snippet': Schema.string(),
          },
          required: ['id'],
        ),
      ),
      _anchor,
    ),
    (
      Tool(
        name: 'link',
        description:
            'Creates a typed relation between two artifacts or blocks. '
            'Suggested types: related, expands, questions, answers, '
            'contradicts, depends-on, alternative-to, example-of, highlights.',
        inputSchema: Schema.object(
          properties: {
            'from': Schema.string(),
            'to': Schema.string(),
            'type': Schema.string(),
            'from_anchor': Schema.string(),
            'to_anchor': Schema.string(),
            'note': Schema.string(),
          },
          required: ['from', 'to', 'type'],
        ),
      ),
      _link,
    ),
    (
      Tool(
        name: 'unlink',
        description: 'Deletes a relation.',
        inputSchema: Schema.object(
          properties: {'relation': Schema.string()},
          required: ['relation'],
        ),
      ),
      _unlink,
    ),
    (
      Tool(
        name: 'update_relation',
        description: 'Changes the type or note of an existing relation.',
        inputSchema: Schema.object(
          properties: {
            'relation': Schema.string(),
            'type': Schema.string(),
            'note': Schema.string(description: 'Empty to remove the note.'),
          },
          required: ['relation'],
        ),
      ),
      _updateRelation,
    ),
    (
      Tool(
        name: 'list_relations',
        description: 'Relations and backlinks of an artifact.',
        inputSchema: Schema.object(
          properties: {'id': Schema.string()},
          required: ['id'],
        ),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _listRelations,
    ),
    (
      Tool(
        name: 'list_threads',
        description: 'Comment threads, for one artifact or the whole project.',
        inputSchema: Schema.object(
          properties: {
            'artifact': Schema.string(),
            'include_resolved': Schema.bool(),
          },
        ),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _listThreads,
    ),
    (
      Tool(
        name: 'ask_question',
        description:
            'Records an open question as its own document tagged question, '
            'linked (type questions) to the document or block it is about. '
            'It goes in that document\'s folder unless parent says otherwise.',
        inputSchema: Schema.object(
          properties: {
            'question': Schema.string(description: 'The question, as its title.'),
            'about': Schema.string(description: 'Artifact id it is about.'),
            'about_anchor': Schema.string(description: 'Block anchor within it.'),
            'details': Schema.string(description: 'Markdown body.'),
            'parent': Schema.string(description: 'Folder id; "" for the top level.'),
          },
          required: ['question'],
        ),
      ),
      _ask,
    ),
    (
      Tool(
        name: 'answer_question',
        description:
            'Marks a question answered (tag question becomes answered). '
            'Write the answer into the question with answer, and/or point at '
            'a document that answers it with answered_by (linked as answers).',
        inputSchema: Schema.object(
          properties: {
            'id': Schema.string(description: 'The question.'),
            'answer': Schema.string(description: 'Markdown, added under "## Answer".'),
            'answered_by': Schema.string(description: 'Id of a document that answers it.'),
          },
          required: ['id'],
        ),
      ),
      _answer,
    ),
    (
      Tool(
        name: 'reopen_question',
        description: 'Opens an answered question again; its answers stay linked.',
        inputSchema: Schema.object(
          properties: {'id': Schema.string()},
          required: ['id'],
        ),
      ),
      _reopen,
    ),
    (
      Tool(
        name: 'list_tags',
        description:
            'Every tag in use, with how many artifacts carry it and its '
            'colour if one was chosen. Find tagged artifacts with search tag:x.',
        inputSchema: Schema.object(properties: {}),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _listTags,
    ),
    (
      Tool(
        name: 'set_tag_color',
        description: 'Sets the colour the app shows a tag in, or resets it.',
        inputSchema: Schema.object(
          properties: {
            'tag': Schema.string(),
            'color': Schema.string(
              description: 'Like #3a7bd5. Omit to go back to the default colour.',
            ),
          },
          required: ['tag'],
        ),
      ),
      _setTagColor,
    ),
    (
      Tool(
        name: 'rename_tag',
        description:
            'Renames a tag on every artifact, with its colour and the Kanban '
            'columns tied to it. Renaming onto a tag already in use merges '
            'the two.',
        inputSchema: Schema.object(
          properties: {'from': Schema.string(), 'to': Schema.string()},
          required: ['from', 'to'],
        ),
      ),
      _renameTag,
    ),
    (
      Tool(
        name: 'comment',
        description:
            'Replies to a thread, or opens a new one on an artifact '
            '(optionally on a block anchor, and on a quoted part of it). On '
            'a whiteboard, a new thread can be pinned to a node (node) or '
            'a point (x, y in board coordinates).',
        inputSchema: Schema.object(
          properties: {
            'thread': Schema.string(),
            'artifact': Schema.string(),
            'anchor': Schema.string(),
            'quote': Schema.string(
              description:
                  'New threads only: the exact words in the anchored block '
                  'that the thread is about (as displayed, without markdown).',
            ),
            'node': Schema.string(description: 'Whiteboard node id to pin to.'),
            'x': Schema.num(),
            'y': Schema.num(),
            'body': Schema.string(),
          },
          required: ['body'],
        ),
      ),
      _comment,
    ),
    (
      Tool(
        name: 'resolve_thread',
        description: 'Marks a comment thread resolved (or reopens it).',
        inputSchema: Schema.object(
          properties: {'thread': Schema.string(), 'reopen': Schema.bool()},
          required: ['thread'],
        ),
      ),
      _resolve,
    ),
    (
      Tool(
        name: 'read_kanban',
        description:
            'Columns of a Kanban board (left to right) with their cards in '
            'order; each card is an artifact. A column tied to a tag (#tag) '
            'shows every document with that tag, within the board\'s scope.',
        inputSchema: Schema.object(
          properties: {'id': Schema.string()},
          required: ['id'],
        ),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _readKanban,
    ),
    (
      Tool(
        name: 'place_on_kanban',
        description:
            'Adds an artifact as a card, or moves its card: into a column '
            '(id or title; default the first) at a position (0 = top; '
            'default the bottom). Order within a column is priority. Into a '
            'tied column, the artifact gains its tag and loses the tags of '
            'the board\'s other tied columns.',
        inputSchema: Schema.object(
          properties: {
            'kanban': Schema.string(),
            'artifact': Schema.string(),
            'column': Schema.string(),
            'position': Schema.int(),
          },
          required: ['kanban', 'artifact'],
        ),
      ),
      _placeOnKanban,
    ),
    (
      Tool(
        name: 'remove_from_kanban',
        description:
            'Removes a card (the artifact itself is kept). A card in a tied '
            'column leaves by losing the board\'s column tags.',
        inputSchema: Schema.object(
          properties: {'kanban': Schema.string(), 'artifact': Schema.string()},
          required: ['kanban', 'artifact'],
        ),
      ),
      _removeFromKanban,
    ),
    (
      Tool(
        name: 'set_kanban_columns',
        description:
            'Sets the columns, left to right, by title (pass existing titles '
            'or ids to keep their cards; cards of dropped plain columns move '
            'to the first plain column). End a title with #tag to tie the '
            'column to that tag, e.g. "Open #question"; tying a plain column '
            'tags its cards.',
        inputSchema: Schema.object(
          properties: {
            'kanban': Schema.string(),
            'columns': Schema.list(items: Schema.string()),
          },
          required: ['kanban', 'columns'],
        ),
      ),
      _setKanbanColumns,
    ),
    (
      Tool(
        name: 'set_kanban_scope',
        description:
            'Limits what a Kanban\'s tied columns show: documents inside a '
            'folder (at any depth) and/or carrying a tag. Omit both to show '
            'the whole project.',
        inputSchema: Schema.object(
          properties: {
            'kanban': Schema.string(),
            'folder': Schema.string(description: 'Folder id.'),
            'tag': Schema.string(),
          },
          required: ['kanban'],
        ),
      ),
      _setKanbanScope,
    ),
    (
      Tool(
        name: 'read_board',
        description: 'Nodes and connectors of a whiteboard, with positions.',
        inputSchema: Schema.object(
          properties: {'id': Schema.string()},
          required: ['id'],
        ),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _readBoard,
    ),
    (
      Tool(
        name: 'place_on_board',
        description:
            'Adds nodes to a whiteboard. A node shows an artifact (give '
            '"artifact"; boards nest), or is text, a shape (rect, ellipse, '
            'diamond) or a sticky note. Without x/y, nodes are laid out to '
            'the right of the existing content.',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(),
            'nodes': Schema.list(
              items: Schema.object(
                properties: {
                  'type': Schema.string(
                    description: 'artifact, text, shape or sticky.',
                  ),
                  'artifact': Schema.string(),
                  'text': Schema.string(),
                  'shape': Schema.string(),
                  'color': Schema.string(),
                  'x': Schema.num(),
                  'y': Schema.num(),
                  'w': Schema.num(),
                  'h': Schema.num(),
                },
              ),
            ),
          },
          required: ['board', 'nodes'],
        ),
      ),
      _place,
    ),
    (
      Tool(
        name: 'connect_on_board',
        description:
            'Draws a connector between two nodes. Between two artifact nodes '
            'it also creates a relation (type "related" unless given), '
            'unless as_relation is false.',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(),
            'from': Schema.string(description: 'Node id.'),
            'to': Schema.string(description: 'Node id.'),
            'label': Schema.string(),
            'relation_type': Schema.string(),
            'as_relation': Schema.bool(),
          },
          required: ['board', 'from', 'to'],
        ),
      ),
      _connect,
    ),
    (
      Tool(
        name: 'update_board_nodes',
        description: 'Moves, resizes or edits existing board nodes.',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(),
            'nodes': Schema.list(
              items: Schema.object(
                properties: {
                  'id': Schema.string(),
                  'x': Schema.num(),
                  'y': Schema.num(),
                  'w': Schema.num(),
                  'h': Schema.num(),
                  'text': Schema.string(),
                  'color': Schema.string(),
                  'shape': Schema.string(),
                },
                required: ['id'],
              ),
            ),
          },
          required: ['board', 'nodes'],
        ),
      ),
      _updateNodes,
    ),
    (
      Tool(
        name: 'remove_from_board',
        description:
            'Removes nodes or connectors from a board (the artifacts '
            'themselves are kept).',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(),
            'ids': Schema.list(items: Schema.string()),
          },
          required: ['board', 'ids'],
        ),
      ),
      _removeFromBoard,
    ),
  ];

  Future<CallToolResult> _guard(
    CallToolRequest request,
    FutureOr<CallToolResult> Function(Map<String, Object?>) handler,
  ) async {
    try {
      project.refresh();
      return await handler(request.arguments ?? const {});
    } on ProjectException catch (e) {
      return _error(e.message);
    } on _ArgumentError catch (e) {
      return _error(e.message);
    }
  }

  // ----------------------------------------------------------- navigation

  CallToolResult _overview(Map<String, Object?> args) {
    final all = project.artifacts.toList();
    String counts<T extends Enum>(T Function(Artifact) key) {
      final map = <String, int>{};
      for (final a in all) {
        map.update(key(a).name, (n) => n + 1, ifAbsent: () => 1);
      }
      return map.entries.map((e) => '${e.key} ${e.value}').join(', ');
    }

    final openThreads = project.threadsFor(null).length;
    final b = StringBuffer()
      ..writeln('# ${project.name}')
      ..writeln('${all.length} artifacts (${counts((a) => a.kind)})')
      ..writeln(
        'tagged: ${[for (final t in BuiltInTag.all) '$t ${all.where((a) => a.hasTag(t)).length}'].join(', ')}',
      )
      ..writeln(
        '${project.relations.length} relations, $openThreads open comment threads',
      )
      ..writeln()
      ..write(_renderTree(null, 2));
    if (project.problems.isNotEmpty) {
      b
        ..writeln()
        ..writeln('Unreadable files:');
      for (final problem in project.problems) {
        b.writeln('- $problem');
      }
    }
    return _text(b.toString());
  }

  CallToolResult _tree(Map<String, Object?> args) {
    final root = _optString(args, 'root');
    if (root != null) project.require(root);
    final depth = _optInt(args, 'depth') ?? 3;
    final tree = _renderTree(root, depth);
    return _text(tree.isEmpty ? '(empty)' : tree);
  }

  CallToolResult _search(Map<String, Object?> args) {
    // Accept `kind:board` and `tag:x` inside the query too.
    final filters = <String, Object?>{...args};
    final words = <String>[];
    for (final word in (_optString(args, 'query') ?? '').split(
      RegExp(r'\s+'),
    )) {
      final m = RegExp(r'^(kind|tag):(\S+)$').firstMatch(word);
      if (m != null) {
        filters[m[1]!] = m[2];
      } else if (word.isNotEmpty) {
        words.add(word);
      }
    }
    final hits = project.search(
      words.join(' '),
      kind: _optKind(filters),
      tag: _optString(filters, 'tag'),
      limit: _optInt(args, 'limit') ?? 20,
    );
    if (hits.isEmpty) return _text('No matches.');
    final b = StringBuffer();
    for (final h in hits) {
      b.writeln(_line(h.artifact));
      if (h.snippet != null) {
        final where = h.anchor == null ? '' : ' (^${h.anchor})';
        b.writeln('    ${h.snippet!.replaceAll('\n', '\n    ')}$where');
      }
    }
    return _text(b.toString());
  }

  CallToolResult _read(Map<String, Object?> args) {
    final a = project.require(_string(args, 'id'));
    final b = StringBuffer()..write(_header(a));
    final content = <Content>[];
    switch (a.kind) {
      case ArtifactKind.folder:
        // Its contents are the children listed above.
        if (project.children(a.id).isEmpty) b.writeln('(empty folder)');
      case ArtifactKind.document || ArtifactKind.board || ArtifactKind.kanban:
        if (a.kind == ArtifactKind.board) {
          b.writeln('(whiteboard: use read_board for its content)');
        }
        if (a.kind == ArtifactKind.kanban) {
          b.writeln('(Kanban: use read_kanban for its columns)');
        }
      case ArtifactKind.image:
        final file = File(p.join(project.root, a.file!));
        final mime = _imageMime(a.file!);
        if (!file.existsSync()) {
          b.writeln('(image file missing: ${a.file})');
        } else if (mime == null) {
          b.writeln('(image format not viewable: ${a.file})');
        } else if (file.lengthSync() > 5 * 1024 * 1024) {
          b.writeln('(image too large to send: ${a.file})');
        } else {
          content.add(
            ImageContent(
              data: base64Encode(file.readAsBytesSync()),
              mimeType: mime,
            ),
          );
        }
      case _:
        b.writeln(
          '(${a.kind.name} file ${a.file}: not readable as text or image)',
        );
    }
    b
      ..writeln('---')
      ..write(
        args['expand_embeds'] == true ? _expand(a.body, {a.id}, 0) : a.body,
      );
    return CallToolResult(
      content: [
        TextContent(text: b.toString()),
        ...content,
      ],
    );
  }

  // -------------------------------------------------------------- editing

  CallToolResult _create(Map<String, Object?> args) {
    final kindName = _optString(args, 'kind') ?? 'document';
    if (!const {'folder', 'document', 'board', 'kanban'}.contains(kindName)) {
      throw _ArgumentError(
        'kind must be folder, document, board or kanban (use import_file for media)',
      );
    }
    final parent = _optString(args, 'parent');
    var a = project.createArtifact(
      title: _string(args, 'title'),
      kind: ArtifactKind.parse(kindName),
      parent: parent,
      body: _optString(args, 'body') ?? '',
      tags: _optStrings(args, 'tags')?.map(Project.normalizeTag).toList(),
      kanbanTemplate: switch (_optString(args, 'template')) {
        null || 'priority' => KanbanTemplate.priority,
        'questions' => KanbanTemplate.questions,
        'empty' => KanbanTemplate.empty,
        final t => throw _ArgumentError('template must be priority, questions or empty, not "$t"'),
      },
    );
    final after = _optString(args, 'after');
    if (after != null) {
      a = project.moveArtifact(a.id, parent: parent, after: after);
    }
    return _text('Created ${_line(a)}');
  }

  CallToolResult _update(Map<String, Object?> args) {
    final a = project.updateArtifact(
      _string(args, 'id'),
      title: _optString(args, 'title'),
      body: _optString(args, 'body'),
      tags: _optStrings(args, 'tags')?.map(Project.normalizeTag).toList(),
    );
    return _text('Updated ${_line(a)}');
  }

  CallToolResult _editBody(Map<String, Object?> args) {
    final a = project.editBody(
      _string(args, 'id'),
      _string(args, 'old_text'),
      args['new_text'] as String? ?? '',
    );
    return _text('Edited ${_line(a)}');
  }

  CallToolResult _move(Map<String, Object?> args) {
    final a = project.moveArtifact(
      _string(args, 'id'),
      parent: _optString(args, 'parent'),
      after: _optString(args, 'after'),
      first: args['first'] == true,
    );
    final path = project.ancestors(a.id).map((x) => x.title).join(' > ');
    return _text(
      'Moved ${_line(a)}\nnow in: ${path.isEmpty ? '(top level)' : path}',
    );
  }

  CallToolResult _delete(Map<String, Object?> args) {
    final result = project.deleteArtifact(
      _string(args, 'id'),
      recursive: args['recursive'] == true,
    );
    final b = StringBuffer(
      'Moved ${result.removed.length} artifact(s) to .stormcenter/trash.',
    );
    if (result.danglingIn.isNotEmpty) {
      b.write('\nStill linked from: ');
      b.write(
        result.danglingIn.map((id) => _line(project.require(id))).join('; '),
      );
    }
    return _text(b.toString());
  }

  CallToolResult _import(Map<String, Object?> args) {
    final a = project.importFile(
      _string(args, 'path'),
      parent: _optString(args, 'parent'),
      title: _optString(args, 'title'),
    );
    return _text('Imported ${_line(a)}');
  }

  CallToolResult _promote(Map<String, Object?> args) {
    final child = project.promote(
      _string(args, 'id'),
      anchor: _optString(args, 'anchor'),
      heading: _optString(args, 'heading'),
      snippet: _optString(args, 'snippet'),
      title: _optString(args, 'title'),
      tags: _optStrings(args, 'tags')?.map(Project.normalizeTag).toList(),
      asLink: args['as_link'] == true,
    );
    return _text('Promoted to ${_line(child)}');
  }

  CallToolResult _anchor(Map<String, Object?> args) {
    final anchor = project.anchorBlock(
      _string(args, 'id'),
      heading: _optString(args, 'heading'),
      snippet: _optString(args, 'snippet'),
    );
    return _text('^$anchor');
  }

  CallToolResult _link(Map<String, Object?> args) {
    final r = project.link(
      Endpoint(_string(args, 'from'), _optAnchor(args, 'from_anchor')),
      Endpoint(_string(args, 'to'), _optAnchor(args, 'to_anchor')),
      type: _string(args, 'type'),
      note: _optString(args, 'note'),
    );
    return _text('Linked ${_relationLine(r, null)}');
  }

  CallToolResult _unlink(Map<String, Object?> args) {
    project.unlink(_string(args, 'relation'));
    return _text('Relation removed.');
  }

  CallToolResult _updateRelation(Map<String, Object?> args) {
    final r = project.updateRelation(
      _string(args, 'relation'),
      type: _optString(args, 'type'),
      note: args['note'] as String?,
    );
    return _text('Relation is now ${_relationLine(r, null)}');
  }

  CallToolResult _listRelations(Map<String, Object?> args) {
    final id = _string(args, 'id');
    project.require(id);
    return _text(_relationsBlock(id).ifEmpty('No relations or backlinks.'));
  }

  // ------------------------------------------------------------- comments

  CallToolResult _listThreads(Map<String, Object?> args) {
    final artifact = _optString(args, 'artifact');
    if (artifact != null) project.require(artifact);
    final threads = project.threadsFor(
      artifact,
      resolved: args['include_resolved'] == true,
    );
    if (threads.isEmpty) return _text('No comment threads.');
    final b = StringBuffer();
    for (final t in threads) {
      final target = project.artifact(t.artifact);
      b.writeln(
        '## thread ${t.id}${t.resolved ? ' (resolved)' : ''} on '
        '"${target?.title ?? t.artifact}" [${t.artifact}]'
        '${t.anchor == null ? '' : ' ^${t.anchor}'}',
      );
      if (t.anchor != null && target != null) {
        final doc = MarkdownDoc(target.body);
        final block = doc.blockByAnchor(t.anchor!);
        if (block != null) {
          b.writeln(
            '> ${stripAnchor(doc.blockText(block)).trim().replaceAll('\n', '\n> ')}',
          );
        }
      }
      if (t.quote != null) {
        b.writeln('About the words: "${t.quote!.replaceAll('\n', ' ')}"');
      }
      if (t.pin != null) b.writeln('Pinned on the board: ${project.describePin(t)}');
      for (final c in t.comments) {
        b.writeln('- ${c.author} (${c.created}): ${c.body}');
      }
      b.writeln();
    }
    return _text(b.toString());
  }

  CallToolResult _ask(Map<String, Object?> args) {
    final aboutId = _optString(args, 'about');
    final about = aboutId == null
        ? null
        : Endpoint(aboutId, _optAnchor(args, 'about_anchor'));
    final parentArg = args['parent'];
    final parent = parentArg is String
        ? (parentArg.isEmpty ? null : parentArg)
        : (aboutId == null ? null : project.require(aboutId).parent);
    final q = project.ask(
      _string(args, 'question'),
      about: about,
      details: _optString(args, 'details') ?? '',
      parent: parent,
    );
    return _text('Asked ${_line(q)}');
  }

  CallToolResult _answer(Map<String, Object?> args) {
    final q = project.answer(
      _string(args, 'id'),
      text: _optString(args, 'answer'),
      by: _optString(args, 'answered_by'),
    );
    return _text('Answered ${_line(q)}');
  }

  CallToolResult _reopen(Map<String, Object?> args) =>
      _text('Reopened ${_line(project.reopen(_string(args, 'id')))}');

  CallToolResult _listTags(Map<String, Object?> args) {
    final counts = project.tagCounts();
    if (counts.isEmpty) return _text('No tags yet.');
    final colors = project.tagColors;
    return _text([
      for (final e in counts.entries)
        '#${e.key}: ${e.value}${colors[e.key] == null ? '' : ' (${colors[e.key]})'}',
    ].join('\n'));
  }

  CallToolResult _setTagColor(Map<String, Object?> args) {
    final tag = Project.normalizeTag(_string(args, 'tag'));
    project.setTagColor(tag, _optString(args, 'color'));
    return _text('#$tag is now ${project.tagColors[tag] ?? 'the default colour'}.');
  }

  CallToolResult _renameTag(Map<String, Object?> args) {
    final from = Project.normalizeTag(_string(args, 'from'));
    final to = Project.normalizeTag(_string(args, 'to'));
    final merging = project.artifacts.any((a) => a.hasTag(to));
    final n = project.renameTag(from, to);
    return _text('#$from ${merging ? 'merged into' : 'renamed to'} #$to on $n artifact(s).');
  }

  CallToolResult _comment(Map<String, Object?> args) {
    final t = project.comment(
      threadId: _optString(args, 'thread'),
      artifactId: _optString(args, 'artifact'),
      anchor: _optAnchor(args, 'anchor'),
      quote: _optString(args, 'quote'),
      pin: switch ((_optString(args, 'node'), args['x'], args['y'])) {
        (final String node, _, _) => BoardPin.node(node),
        (null, final num x, final num y) => BoardPin.at(x.toDouble(), y.toDouble()),
        _ => null,
      },
      author: 'claude',
      body: _string(args, 'body'),
    );
    return _text('Commented in thread ${t.id}.');
  }

  CallToolResult _resolve(Map<String, Object?> args) {
    final t = project.resolveThread(
      _string(args, 'thread'),
      resolved: args['reopen'] != true,
    );
    return _text('Thread ${t.id} ${t.resolved ? 'resolved' : 'reopened'}.');
  }

  // --------------------------------------------------------------- boards

  String _kanbanText(String id, Kanban k) {
    final b = StringBuffer('# ${project.require(id).title} [$id]\n');
    if (!k.scope.isEmpty) {
      final folder = k.scope.folder == null ? null : project.artifact(k.scope.folder!);
      b.writeln([
        'Shows:',
        if (folder != null) 'inside ${folder.title} [${folder.id}]',
        if (k.scope.tag != null) 'tagged #${k.scope.tag}',
      ].join(' '));
    }
    for (final c in k.columns) {
      final tied = c.tag == null ? '' : ' tied to #${c.tag}';
      b.writeln('\n## ${c.title} {${c.id}}$tied (${c.cards.length})');
      for (final card in c.cards) {
        final a = project.artifact(card);
        b.writeln(a == null ? '- missing artifact $card' : '  ${_line(a)}');
      }
    }
    return b.toString();
  }

  CallToolResult _readKanban(Map<String, Object?> args) {
    final id = _string(args, 'id');
    return _text(_kanbanText(id, project.readKanban(id)));
  }

  CallToolResult _placeOnKanban(Map<String, Object?> args) {
    final id = _string(args, 'kanban');
    final k = project.placeOnKanban(
      id,
      _string(args, 'artifact'),
      column: _optString(args, 'column'),
      index: _optInt(args, 'position'),
    );
    return _text(_kanbanText(id, k));
  }

  CallToolResult _removeFromKanban(Map<String, Object?> args) {
    final id = _string(args, 'kanban');
    return _text(
      _kanbanText(id, project.removeFromKanban(id, _string(args, 'artifact'))),
    );
  }

  CallToolResult _setKanbanColumns(Map<String, Object?> args) {
    final id = _string(args, 'kanban');
    final k = project.setKanbanColumns(id, [
      for (final c in _optStrings(args, 'columns') ?? const <String>[])
        if (RegExp(r'^(.*?)\s+#(\S+)\s*$').firstMatch(c) case final m?)
          (id: m[1]!.trim(), title: m[1]!.trim(), tag: m[2])
        else
          (id: c, title: c, tag: null),
    ]);
    return _text(_kanbanText(id, k));
  }

  CallToolResult _setKanbanScope(Map<String, Object?> args) {
    final id = _string(args, 'kanban');
    final k = project.setKanbanScope(
      id,
      folder: _optString(args, 'folder'),
      tag: _optString(args, 'tag'),
    );
    return _text(_kanbanText(id, k));
  }

  CallToolResult _readBoard(Map<String, Object?> args) {
    final id = _string(args, 'id');
    final board = project.readBoard(id);
    final b = StringBuffer('# ${project.require(id).title} [$id]\n');
    if (board.nodes.isEmpty) b.writeln('(empty board)');
    for (final n in board.nodes) {
      final where =
          '@(${n.x.round()}, ${n.y.round()}) ${n.w.round()}x${n.h.round()}';
      final what = switch (n.type) {
        BoardNodeType.artifact => () {
          final a = project.artifact(n.artifact ?? '');
          return a == null
              ? 'missing artifact ${n.artifact}'
              : _line(a).substring(2);
        }(),
        BoardNodeType.shape => '${n.shape ?? 'rect'} "${n.text ?? ''}"',
        _ => '"${n.text ?? ''}"',
      };
      final pins = project
          .threadsFor(id)
          .where((t) => t.pin?.node == n.id)
          .length;
      b.writeln(
        '- ${n.id} ${n.type.name} $where: $what'
        '${n.color == null ? '' : ' colour ${n.color}'}'
        '${pins == 0 ? '' : ' ($pins comment thread${pins == 1 ? '' : 's'})'}',
      );
    }
    final loose = [
      for (final t in project.threadsFor(id))
        if (t.pin case BoardPin(:final x?, :final y?)) 'thread ${t.id} @(${x.round()}, ${y.round()})',
    ];
    if (loose.isNotEmpty) b.writeln('\nComments pinned to points: ${loose.join(', ')}');
    if (board.edges.isNotEmpty) b.writeln('\nConnectors:');
    for (final e in board.edges) {
      b.writeln(
        '- ${e.id}: ${e.from} -> ${e.to}'
        '${e.label == null ? '' : ' "${e.label}"'}'
        '${e.relation == null ? '' : ' (relation ${e.relation})'}',
      );
    }
    return _text(b.toString());
  }

  CallToolResult _place(Map<String, Object?> args) {
    final specs = (args['nodes'] as List? ?? const []).cast<Map>();
    final nodes = [
      for (final s in specs.map((m) => m.cast<String, Object?>()))
        () {
          final type = BoardNodeType.values.firstWhere(
            (t) => t.name == s['type'],
            orElse: () => s['artifact'] != null
                ? BoardNodeType.artifact
                : BoardNodeType.text,
          );
          final (w, h) = switch (type) {
            BoardNodeType.artifact => (320.0, 220.0),
            BoardNodeType.sticky => (180.0, 180.0),
            BoardNodeType.shape => (160.0, 100.0),
            BoardNodeType.text => (240.0, 60.0),
          };
          return BoardNode(
            id: '',
            type: type,
            artifact: s['artifact'] as String?,
            text: s['text'] as String?,
            shape: type == BoardNodeType.shape
                ? (s['shape'] as String? ?? 'rect')
                : null,
            color: s['color'] as String?,
            x: (s['x'] as num?)?.toDouble() ?? double.nan,
            y: (s['y'] as num?)?.toDouble() ?? double.nan,
            w: (s['w'] as num?)?.toDouble() ?? w,
            h: (s['h'] as num?)?.toDouble() ?? h,
          );
        }(),
    ];
    final placed = project.placeOnBoard(_string(args, 'board'), nodes);
    return _text(
      'Placed: ${placed.map((n) => '${n.id} @(${n.x.round()}, ${n.y.round()})').join(', ')}',
    );
  }

  CallToolResult _connect(Map<String, Object?> args) {
    final e = project.connectOnBoard(
      _string(args, 'board'),
      _string(args, 'from'),
      _string(args, 'to'),
      label: _optString(args, 'label'),
      relationType: _optString(args, 'relation_type'),
      asRelation: args['as_relation'] != false,
    );
    return _text(
      'Connector ${e.id}${e.relation == null ? '' : ' (relation ${e.relation})'}',
    );
  }

  CallToolResult _updateNodes(Map<String, Object?> args) {
    final nodes = [
      for (final n in (args['nodes'] as List? ?? const []).cast<Map>())
        n.cast<String, Object?>(),
    ];
    project.updateBoardNodes(_string(args, 'board'), nodes);
    return _text('Updated ${nodes.length} node(s).');
  }

  CallToolResult _removeFromBoard(Map<String, Object?> args) {
    project.removeFromBoard(
      _string(args, 'board'),
      _optStrings(args, 'ids') ?? [],
    );
    return _text('Removed.');
  }

  // ------------------------------------------------------------ rendering

  String _line(Artifact a) {
    final extra = [
      if (a.kind != ArtifactKind.document) a.kind.name,
      if (a.tags.isNotEmpty) a.tags.map((t) => '#$t').join(' '),
    ];
    return '- ${a.title} [${a.id}]${extra.isEmpty ? '' : ' (${extra.join(', ')})'}';
  }

  String _renderTree(String? root, int depth) {
    final b = StringBuffer();
    void walk(String? parent, int level) {
      for (final c in project.children(parent)) {
        final count = project.children(c.id).length;
        b.write('  ' * level);
        b.write(_line(c));
        if (level + 1 >= depth && count > 0) b.write(' +$count inside');
        b.writeln();
        if (level + 1 < depth) walk(c.id, level + 1);
      }
    }

    walk(root, 0);
    return b.toString();
  }

  String _header(Artifact a) {
    final b = StringBuffer()
      ..writeln('# ${a.title}')
      ..writeln(
        'id: ${a.id} | kind: ${a.kind.name}'
        '${a.tags.isEmpty ? '' : ' | tags: ${a.tags.join(', ')}'}',
      );
    final ancestors = project.ancestors(a.id);
    if (ancestors.isNotEmpty) {
      b.writeln(
        'in: ${ancestors.map((x) => '${x.title} [${x.id}]').join(' > ')}',
      );
    }
    final children = project.children(a.id);
    if (children.isNotEmpty) {
      b.writeln('contains:');
      for (final c in children) {
        b.writeln('  ${_line(c)}');
      }
    }
    final rel = _relationsBlock(a.id);
    if (rel.isNotEmpty) b.write(rel);
    final threads = project.threadsFor(a.id);
    if (threads.isNotEmpty) {
      b.writeln('open comment threads: ${threads.length} (list_threads)');
    }
    return b.toString();
  }

  String _relationsBlock(String id) {
    final b = StringBuffer();
    final relations = project.relationsOf(id);
    if (relations.isNotEmpty) {
      b.writeln('relations:');
      for (final r in relations) {
        b.writeln('  ${_relationLine(r, id)}');
      }
    }
    // A parent embedding its child is already visible as the tree.
    final parent = project.artifact(id)?.parent;
    final backlinks = project
        .backlinks(id)
        .where((l) => !(l.link.embed && l.source.id == parent))
        .toList();
    if (backlinks.isNotEmpty) {
      b.writeln('linked from:');
      for (final source in {for (final l in backlinks) l.source}) {
        b.writeln('  ${_line(source)}');
      }
    }
    return b.toString();
  }

  String _relationLine(Relation r, String? perspective) {
    String end(Endpoint e) {
      final a = project.artifact(e.artifact);
      return '"${a?.title ?? '?'}" [${e.artifact}]${e.anchor == null ? '' : '#^${e.anchor}'}';
    }

    final note = r.note == null ? '' : ' — ${r.note}';
    if (perspective == r.to.artifact && perspective != r.from.artifact) {
      return '<- ${r.type} from ${end(r.from)}'
          '${r.to.anchor == null ? '' : ' (at ^${r.to.anchor})'} {${r.id}}$note';
    }
    if (perspective != null) {
      return '-> ${r.type} ${end(r.to)}'
          '${r.from.anchor == null ? '' : ' (from ^${r.from.anchor})'} {${r.id}}$note';
    }
    return '${end(r.from)} -${r.type}-> ${end(r.to)} {${r.id}}$note';
  }

  String _expand(String body, Set<String> seen, int depth) {
    final doc = MarkdownDoc(body);
    final out = <String>[];
    var cursor = 0;
    for (final b in doc.blocks.where((b) => b.type == BlockType.embed)) {
      out.addAll(doc.lines.sublist(cursor, b.start));
      cursor = b.end;
      final link = extractLinks(doc.lines[b.start]).firstOrNull;
      final target = link == null ? null : project.artifact(link.target);
      if (target == null || seen.contains(target.id) || depth >= 4) {
        out.add(doc.lines[b.start]);
        continue;
      }
      out
        ..add('<!-- embed: ${target.title} [${target.id}] -->')
        ..add('${'#' * (depth + 2).clamp(2, 6)} ${target.title}')
        ..add(_expand(target.body, {...seen, target.id}, depth + 1).trimRight())
        ..add('<!-- /embed [${target.id}] -->');
    }
    out.addAll(doc.lines.sublist(cursor));
    return out.join('\n');
  }
}

// --------------------------------------------------------------- arguments

class _ArgumentError implements Exception {
  _ArgumentError(this.message);
  final String message;
}

const _kindList = 'folder, document, board, kanban, image, pdf, video, audio or file.';

String _string(Map<String, Object?> args, String key) {
  final value = args[key];
  if (value is String && value.isNotEmpty) return value;
  throw _ArgumentError('Missing "$key"');
}

String? _optString(Map<String, Object?> args, String key) {
  final value = args[key];
  return value is String && value.isNotEmpty ? value : null;
}

String? _optAnchor(Map<String, Object?> args, String key) =>
    _optString(args, key)?.replaceFirst('^', '');

int? _optInt(Map<String, Object?> args, String key) =>
    (args[key] as num?)?.toInt();

List<String>? _optStrings(Map<String, Object?> args, String key) =>
    (args[key] as List?)?.map((e) => e.toString()).toList();

ArtifactKind? _optKind(Map<String, Object?> args) {
  final value = _optString(args, 'kind');
  if (value == null) return null;
  return ArtifactKind.values.where((k) => k.name == value).firstOrNull ??
      (throw _ArgumentError('Unknown kind "$value": $_kindList'));
}

String? _imageMime(String path) => switch (p.extension(path).toLowerCase()) {
  '.png' => 'image/png',
  '.jpg' || '.jpeg' => 'image/jpeg',
  '.gif' => 'image/gif',
  '.webp' => 'image/webp',
  _ => null,
};

CallToolResult _text(String text) =>
    CallToolResult(content: [TextContent(text: text)]);

CallToolResult _error(String message) =>
    CallToolResult(content: [TextContent(text: message)], isError: true);

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}

