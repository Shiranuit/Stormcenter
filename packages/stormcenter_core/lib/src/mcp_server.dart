import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dart_mcp/server.dart';
import 'package:path/path.dart' as p;

import 'board.dart';
import 'board_snapshot.dart';
import 'card_size.dart';
import 'ids.dart' show newId;
import 'kanban.dart';
import 'kanban_view.dart';
import 'kanban_views.dart';
import 'markdown.dart';
import 'mcp_guide.dart';
import 'model.dart';
import 'project.dart';
import 'schema.dart';
import 'template.dart';

const _instructions = '''
Stormcenter is a brainstorming tool: folders of markdown documents, whiteboards and Kanbans, typed relations, types, statuses, fields, tags and comments. Changes show live in the Stormcenter app.

The guide tool is the manual: topic "brainstorming" for how ideas are best structured here, "planning" for tracking work (milestones, priorities, Kanbans), "diagrams" for drawing, plus one topic per structure (guide with no topic lists them). Read the topics you need before changing the project.

How the project works:
1. The project is a graph of ideas. An idea already present is extended or linked to, never written twice: a duplicate splits its relations, questions and comments.
2. One idea per document, with a specific title. Folders are only storage by topic; documents never contain documents.
3. Documents connect through typed relations (expands, depends-on, contradicts, alternative-to, example-of, related) and inline [[id|label]] links.
4. A document's type names its template (list_templates): the kind of document it is, with its fields, the status among them, and rules on them. A question is open, leaning or answered; an idea is a proposal, favoured, decided, parked or dropped. Statuses change by the template's moves (set_fields); other fields hold the rest (priority, milestone...).
5. A question is its own document, made with create_artifact and about set to the document (and block) it came from: that links it, files it beside it and lists it there.
6. A question's answer is written in the question's own document under ## Answer (edit_body), then set_fields moves it to answered; a link of type shapes joins it to the decision or idea the answer shaped.
7. Tags are free labels; anything with a fixed set of values belongs in a field. delete_artifact moves to the project's trash; status dropped keeps a rejected idea visible instead.
8. The app renders [[id|Title]] as links, in replies too. Comments written through these tools are attributed to claude.''';

/// MCP server exposing a [Project] over stdio. Every call first reloads
/// whatever changed on disk, so edits from the app are always visible.
base class StormcenterMcpServer extends MCPServer
    with ToolsSupport, PromptsSupport {
  StormcenterMcpServer(super.channel, this.project)
    : super.fromStreamChannel(
        implementation: Implementation(name: 'stormcenter', version: '0.1.0'),
        instructions: _instructions,
      ) {
    for (final (tool, handler) in _tools) {
      registerTool(tool, (request) => _guard(tool, request, handler));
    }
    for (final (prompt, text) in _prompts) {
      addPrompt(prompt, (request) {
        final args = request.arguments ?? const {};
        String arg(String name) => (args[name] as String?)?.trim() ?? '';
        return GetPromptResult(
          description: prompt.description,
          messages: [
            PromptMessage(role: Role.user, content: TextContent(text: text(arg))),
          ],
        );
      });
    }
  }

  /// Ready-made requests, offered by clients as commands (in Claude Code,
  /// `/mcp__stormcenter__<name>`).
  static final List<(Prompt, String Function(String Function(String)))>
  _prompts = [
    (
      Prompt(
        name: 'review',
        title: 'Review open questions and comments',
        description:
            'Go through the open questions and comment threads and propose '
            'answers.',
        arguments: [
          PromptArgument(
            name: 'scope',
            description: 'A folder or topic to limit the review to (optional).',
          ),
        ],
      ),
      (arg) => '''
Review the Stormcenter project${arg('scope').isEmpty ? '' : ', limited to: ${arg('scope')}'}.

0. Read guide topics questions and comments first, and follow them.
1. List the open questions (search with status:open, then status:leaning) and the open comment threads (list_threads).
2. For each, read what it is about and the documents around it. Propose an answer when the project already contains one or you can reason one out; otherwise say what is missing to decide.
3. Reply in each comment thread you can help with. Do not mark questions answered or resolve threads yet: show me a short summary first (one line per item, as [[id|Title]]), and apply what I approve.''',
    ),
    (
      Prompt(
        name: 'brainstorm',
        title: 'Brainstorm a topic',
        description:
            'Explore a topic into linked documents, open questions and a '
            'whiteboard that lays them out.',
        arguments: [
          PromptArgument(name: 'topic', required: true),
        ],
      ),
      (arg) => '''
Brainstorm in the Stormcenter project about: ${arg('topic')}

0. Read guide topics brainstorming, links, questions and whiteboards first, and follow them closely: quality matters more than quantity.
1. First find what the project already says about it (search, read the closest documents and their relations), so you build on it instead of repeating it.
2. Write a few new ideas, one per document, in the folder where the topic belongs (create a folder if there is none). Link each to what it expands, depends on or contradicts.
3. Record the open questions this raises as questions (create_artifact with about), linked to what they are about.
4. Lay it out on a whiteboard (reuse the topic's board if it has one): the existing documents involved and the new ones, grouped and connected.
5. End with a short summary: what you added, as [[id|Title]], and which questions need me.''',
    ),
    (
      Prompt(
        name: 'triage',
        title: 'Tidy up the project',
        description:
            'Sort loose notes into folders and tags and flag duplicates, '
            'after asking.',
        arguments: [
          PromptArgument(
            name: 'scope',
            description: 'A folder to tidy (optional; default the whole project).',
          ),
        ],
      ),
      (arg) => '''
Tidy up the Stormcenter project${arg('scope').isEmpty ? '' : ', limited to: ${arg('scope')}'}.

Read guide topics model, fields, tags, links and questions first, and follow them.

Look for: documents at the top level or in the wrong folder, documents without a type, documents that overlap or repeat each other, ideas that should be split (promote) or questions and decisions buried in prose.

Do not change anything yet. Propose a plan as a short list (moves, types and fields, tags, merges, splits, new questions), each with the [[id|Title]] it concerns, and apply only what I approve. Never delete: merge by linking, or set the leftover's status to dropped.''',
    ),
    (
      Prompt(
        name: 'from-code',
        title: 'Compare the code with the design',
        description:
            'Compare how a feature is implemented in the current codebase '
            'with its design documents, and record the differences as '
            'questions.',
        arguments: [
          PromptArgument(name: 'feature', required: true),
        ],
      ),
      (arg) => '''
Compare the implementation of "${arg('feature')}" in this codebase with its design in the Stormcenter project.

0. Read guide topics code and questions first, and follow them.
1. Find the design documents about it (search, then read them and their relations) and the code that implements it.
2. List where they differ: behaviour the design describes that the code lacks, behaviour the code has that the design never mentions, and values or rules that disagree.
3. For each difference, record a question (create_artifact with about) about the design document (or the block) concerned, saying what the code does and what the design says. Do not edit the design documents or the code.
4. Summarise what you found, with the questions as [[id|Title]].''',
    ),
  ];

  final Project project;

  late final List<
    (Tool, FutureOr<CallToolResult> Function(Map<String, Object?>))
  >
  _tools = [
    (
      Tool(
        name: 'guide',
        description:
            'How to use Stormcenter well: the brainstorming method and how '
            'each structure works (model, tags, links, questions, '
            'whiteboards, kanbans, comments, code). Read "brainstorming" and '
            'the topics you need before changing the project. No topic lists '
            'them; "all" returns everything.',
        inputSchema: Schema.object(
          properties: {
            'topic': Schema.string(
              description: 'One of: ${guideTopics.keys.join(', ')}, or all.',
            ),
          },
        ),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _guide,
    ),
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
            'Search over titles, bodies and tags: every word must match '
            '(as part of a word). In the query: `"a phrase"` side by side, '
            '`title:word` in the title only, `kind:board`, `tag:x` or `#x`, '
            '`type:question`, `status:open`, a field (`priority:P1`), '
            '`key:none` for a field (or type, status, tag) left empty, '
            '`key:any` for any value, `key:a,b` for any of several, '
            '`key:>3` or `created:>=2026-06-01` to compare, '
            '`in:<folder id or title>` for what a folder holds at any depth, '
            'and a leading - to exclude (`-status:dropped`, `-draft`). '
            '`OR` takes either of the terms beside it (`status:open OR '
            '#urgent`), parentheses group terms (`(type:idea #biomes) OR '
            '(type:question status:open)`), `-(...)` excludes a group. With '
            'only filters, lists everything they match. sort: relevance '
            '(default), updated, created or title. The reply says how many '
            'match in all. For exact lines with line numbers, use grep.',
        inputSchema: Schema.object(
          properties: {
            'query': Schema.string(),
            'kind': Schema.string(description: _kindList),
            'tag': Schema.string(),
            'type': Schema.string(),
            'status': Schema.string(),
            'folder': Schema.string(description: 'Only inside this folder (id or title), at any depth.'),
            'sort': Schema.string(description: 'relevance (default), updated, created or title.'),
            'limit': Schema.int(description: 'Default 20; 0 for every hit.'),
            'preview': Schema.bool(
              description: 'Under each hit without a matching passage, the first line of its text: '
                  'with a filter-only query (status:decided), a digest in one call.',
            ),
          },
        ),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _search,
    ),
    (
      Tool(
        name: 'grep',
        description:
            'Finds the lines of document bodies that contain a text (or match '
            'a regular expression with regex: true), with their line numbers, '
            'across the project, a folder (any depth) or one artifact. Case is '
            'ignored unless case_sensitive. Line numbers are those of '
            'read_artifact with line_numbers, for edit_body start_line/end_line.',
        inputSchema: Schema.object(
          properties: {
            'pattern': Schema.string(),
            'regex': Schema.bool(),
            'case_sensitive': Schema.bool(),
            'folder': Schema.string(description: 'Folder id or title.'),
            'id': Schema.string(description: 'Only this artifact.'),
            'limit': Schema.int(description: 'Lines to show; default 100.'),
            'context': Schema.int(description: 'Lines shown before and after each match (like grep -C); default 0.'),
          },
          required: ['pattern'],
        ),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _grep,
    ),
    (
      Tool(
        name: 'find_problems',
        description:
            'A checkup of the whole project: broken links (a [[link]] or embed '
            'to a missing artifact or anchor), documents alone (no relation, '
            'no link either way), questions about nothing, artifacts sharing a '
            'title, empty documents, documents without a type where most have '
            'one, and on whiteboards connectors whose relation is gone and '
            'cards whose artifact is gone.',
        inputSchema: Schema.object(
          properties: {'limit': Schema.int(description: 'Findings shown per kind; default 30.')},
        ),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _findProblems,
    ),
    (
      Tool(
        name: 'read_artifact',
        description:
            'An artifact with its metadata, place in the tree, relations, '
            'backlinks, the links in its text (broken ones marked), the boards '
            'and Kanbans showing it, its updated stamp and open comment '
            'count, then its body. Images are returned as images. ids reads '
            'several at once. line_numbers numbers the lines (for edit_body '
            'start_line/end_line); offset and limit read a range of lines; '
            'section reads one heading section; outline lists the headings '
            'with their line numbers instead of the body. A body longer than '
            '2000 lines comes in parts unless limit is given: the reply says '
            'the offset that reads on. expand_embeds '
            'inlines embedded documents (reads a promoted or imported '
            'document in full).',
        inputSchema: Schema.object(
          properties: {
            'id': Schema.string(),
            'ids': Schema.list(items: Schema.string(), description: 'Several artifacts, read one after another.'),
            'line_numbers': Schema.bool(),
            'offset': Schema.int(description: 'First line to show, from 1.'),
            'limit': Schema.int(description: 'Lines to show.'),
            'section': Schema.string(description: 'A heading title: only that section.'),
            'outline': Schema.bool(description: 'Only the headings, with their line numbers.'),
            'expand_embeds': Schema.bool(),
            'body_only': Schema.bool(
              description: 'Only the title and the text, without relations, links and the rest of the header.',
            ),
          },
        ),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _read,
    ),
    (
      Tool(
        name: 'create_artifact',
        description:
            'Creates a document, a folder, a whiteboard, a Kanban board or a '
            'web page (kind web with url: shown live in the app on Windows, '
            'as a link card elsewhere; place it on boards and embed it like '
            'any document). '
            'An open question is a document of type question with about set '
            'to the document (about_anchor: the block) it was raised in: it '
            'is linked to it (relation questions) and filed in its folder '
            'unless parent says otherwise (parent "Questions" takes the '
            'Questions folder nearest it). Always set about for a question '
            '(see guide questions). A document can '
            'have a type, the key of a template (list_templates): the '
            'template fills in its starting status, tags, field values and '
            'body where they aren\'t given (blank: true leaves them out).',
        inputSchema: Schema.object(
          properties: {
            'title': Schema.string(),
            'kind': Schema.string(
              description:
                  'document (default), folder (the only container), board '
                  '(whiteboard), kanban (prioritisation columns) or web (a web '
                  'page; needs url).',
            ),
            'url': Schema.string(description: 'For kind web: the page address (http or https).'),
            'parent': Schema.string(
              description: 'Folder id, title or path of titles (World/Questions); omit for top level.',
            ),
            'after': Schema.string(
              description: 'Sibling id to place it after; default last.',
            ),
            'body': Schema.string(description: 'Markdown.'),
            'tags': Schema.list(items: Schema.string()),
            'type': Schema.string(description: 'A template key (list_templates): idea, question...'),
            'status': Schema.string(description: 'One of its template\'s statuses; default where the template starts.'),
            'blank': Schema.bool(description: 'A document of a template without its body, tags and starting values.'),
            'fields': Schema.object(description: 'Field values by key, e.g. {"priority": "P1"}.'),
            'own_fields': Schema.object(
              description:
                  'Fields of the document itself, beside those of its template (a plain document has only these), by key: '
                  '{kind: text|number|date|choice|choices|checkbox|link, label, description, options: [{value, label, description, color}], open, on_cards}, '
                  'No rules: rules belong to templates. A key a template or another document has '
                  'comes with the kind and options it has there (the same field).',
            ),
            'about': Schema.string(description: 'A question: the artifact id it is about (type defaults to question).'),
            'about_anchor': Schema.string(description: 'A question: the block anchor within about.'),
            'template': Schema.string(
              description:
                  'A document: the same as type. A Kanban: '
                  'priority (Now/Next/Later, default), questions '
                  '(Open/Leaning/Answered: the questions in this folder by '
                  'status) or empty.',
            ),
            'columns': Schema.list(
              items: Schema.string(),
              description: 'A Kanban: its columns, as set_kanban_columns takes them ("Open #status:open").',
            ),
            'scope': Schema.object(
              description: 'A Kanban: its scope, as set_kanban_scope takes it: {"folder": id, "tag" or "tags", "type" or "types"}.',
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
            'body. For partial body changes use edit_body. For type, status '
            'and fields use set_fields. A new body that loses a block anchor '
            'a link, relation or comment uses is refused unless drop_anchors.',
        inputSchema: Schema.object(
          properties: {
            'id': Schema.string(),
            'title': Schema.string(),
            'tags': Schema.list(items: Schema.string()),
            'body': Schema.string(),
            'drop_anchors': Schema.bool(),
            'url': Schema.string(description: "A web page's new address."),
          },
          required: ['id'],
        ),
      ),
      _update,
    ),
    (
      Tool(
        name: 'set_fields',
        description:
            'Sets a document\'s type, status and field values, checked '
            'against its template (read_template): a status changes '
            'by the template\'s moves, through the statuses between in one '
            'go when there is no direct move (proposal to decided through '
            'favoured), each move\'s requirement checked (moving a question to '
            'answered needs its answer written first), and each value must '
            'suit its field and rules. A new type starts where its template does unless '
            'status is given. A field set to null is removed. ids sets the '
            'same on many documents (the reply says which failed).',
        inputSchema: Schema.object(
          properties: {
            'id': Schema.string(),
            'ids': Schema.list(items: Schema.string(), description: 'Several documents, set alike.'),
            'type': Schema.string(description: 'A template key; "" makes it a plain document again.'),
            'status': Schema.string(),
            'fields': Schema.object(description: 'Field values by key; null removes one.'),
            'own_fields': Schema.object(
              description:
                  'Fields of the document itself, beside those of its template (a plain document has only these), by key: '
                  '{kind: text|number|date|choice|choices|checkbox|link, label, description, options: [{value, label, description, color}], open, on_cards}, '
                  'or null to remove one with its value. No rules: rules belong to templates. A key a template or another document has '
                  'comes with the kind and options it has there (the same field).',
            ),
          },
        ),
      ),
      _setFields,
    ),
    (
      Tool(
        name: 'list_templates',
        description:
            'The templates: the kinds of document (a document\'s type names '
            'its template). Each with what it is for, its fields (the status '
            'among them), its rules, the tags and values documents start '
            'with, and its sections. The same field key is the same field in '
            'every template: views, filters and search treat it as one.',
        inputSchema: Schema.object(properties: {}),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _listTemplates,
    ),
    (
      Tool(
        name: 'read_template',
        description:
            'A template in full: its fields with their values and meanings, '
            'its rules (with every move), where documents start, its tags '
            'and its body.',
        inputSchema: Schema.object(properties: {'key': Schema.string()}, required: ['key']),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _readTemplate,
    ),
    (
      Tool(
        name: 'define_template',
        description:
            'Adds a template (a kind of document) or changes one: only what '
            'is given changes. fields adds or changes fields by key (null '
            'removes one; documents keep their values, unshown). kind: text, '
            'number, date (YYYY-MM-DD), choice (one of its options), choices '
            '(several), checkbox, or link (an artifact id). The status is the '
            'field "status", a choice whose options are where a document can '
            'stand, in order. values are what new documents start with ("status": '
            'where they start; else its first). rules check fields, each on '
            'one field, one of a kind per field (given again, it replaces it; '
            'remove: true drops it): "moves" on a choice field (the status, a '
            'build stage) lists the moves allowed between its values, and '
            'set_fields and Kanban columns then go through the values between '
            'in one go (a first value, or none, is always allowed; without the '
            'rule any move is); "range" on a number field: min, max, whole; '
            '"needed": the field can\'t be empty while the document is in the '
            'statuses listed in when (it can\'t move into one, nor be made '
            'there, with it empty; its first status is never held back). '
            'copy_from starts a new template as a copy of another. body is the '
            'markdown new documents start with, usually their ## sections. '
            'remove: true removes the template (its documents keep their '
            'type, shown as unknown).',
        inputSchema: Schema.object(
          properties: {
            'key': Schema.string(description: 'Lowercase words joined by -, e.g. mechanic. Documents name it as their type.'),
            'copy_from': Schema.string(description: 'A new template: the key of one to copy first.'),
            'name': Schema.string(),
            'description': Schema.string(description: 'What documents of it are.'),
            'icon': Schema.string(description: 'One of: ${typeIconNames.join(', ')}.'),
            'color': Schema.string(description: 'Like #3a7bd5.'),
            'fields': Schema.object(
              description:
                  'By key: {"kind", "label", "description", "options": [{"value", "label", "description", "color", '
                  '"icon", "strike"}], "open": accept values beyond the options, "on_cards": shown on cards, '
                  '"required": never empty (it needs a starting value in values; documents start with it and cannot clear it, '
                  'so a value with moves changes only by them)}, or null to remove it. What a field already has stays unless given; a key another template has '
                  'comes with the kind and options it has there (the same field).',
            ),
            'values': Schema.object(description: 'Where new documents start, by field key; null clears one.'),
            'rules': Schema.list(
              items: Schema.object(
                properties: {
                  'rule': Schema.string(description: 'moves, range or needed.'),
                  'field': Schema.string(),
                  'moves': Schema.list(
                    items: Schema.object(
                      properties: {
                        'from': Schema.list(items: Schema.string(), description: 'Values it leaves; omit for any.'),
                        'to': Schema.string(),
                        'label': Schema.string(description: 'The action, e.g. "Publish".'),
                        'requires': Schema.string(
                          description: '"answer": the document must hold an ## Answer section or be answered by a linked document.',
                        ),
                      },
                      required: ['to', 'label'],
                    ),
                  ),
                  'min': Schema.num(),
                  'max': Schema.num(),
                  'whole': Schema.bool(description: 'Whole numbers only.'),
                  'when': Schema.list(items: Schema.string(), description: 'needed: the statuses.'),
                  'is': Schema.list(
                    items: Schema.string(),
                    description: 'needed: the values it must hold in those statuses, any of them (a choice or a checkbox: "true"); omit for any value.',
                  ),
                  'remove': Schema.bool(),
                },
                required: ['rule', 'field'],
              ),
            ),
            'tags': Schema.list(items: Schema.string()),
            'body': Schema.string(description: 'Markdown.'),
            'remove': Schema.bool(),
          },
          required: ['key'],
        ),
      ),
      _defineTemplate,
    ),
    (
      Tool(
        name: 'apply_template',
        description:
            'Brings an existing document in line with its template (or makes '
            'a plain document one of the template): adds the template\'s '
            'tags, the values it leaves unset, and appends the template\'s ## '
            'sections it lacks (matched by heading). Nothing it has is changed '
            'or removed. Says what was added.',
        inputSchema: Schema.object(
          properties: {'id': Schema.string(), 'template': Schema.string()},
          required: ['id', 'template'],
        ),
      ),
      _applyTemplate,
    ),
    (
      Tool(
        name: 'edit_body',
        description:
            'Edits an artifact body in place, keeping the rest (its anchors '
            'and the comments on it). Either: old_text and new_text (old_text '
            'must occur exactly once, or replace_all: true for every '
            'occurrence); or edits, a list of such replacements applied in '
            'order, all or none; or start_line and end_line (1-based, '
            'inclusive, as read_artifact line_numbers shows them) replaced by '
            'new_text, where end_line = start_line - 1 inserts before '
            'start_line and an empty new_text deletes; or append: true to '
            'add new_text at the end. if_updated (the updated stamp '
            'read_artifact gave) refuses the edit when the body changed since '
            'it was read. An edit that would remove a block anchor (^name) '
            'that a link, a relation or a comment uses is refused, naming '
            'them, unless drop_anchors. The reply shows the edited lines, '
            'numbered, with a line of context on each side.',
        inputSchema: Schema.object(
          properties: {
            'id': Schema.string(),
            'old_text': Schema.string(),
            'new_text': Schema.string(),
            'replace_all': Schema.bool(),
            'edits': Schema.list(
              items: Schema.object(
                properties: {
                  'old_text': Schema.string(),
                  'new_text': Schema.string(),
                  'replace_all': Schema.bool(),
                },
                required: ['old_text', 'new_text'],
              ),
            ),
            'start_line': Schema.int(),
            'end_line': Schema.int(),
            'append': Schema.bool(),
            'if_updated': Schema.string(),
            'drop_anchors': Schema.bool(
              description: 'Let the edit remove anchors that links, relations or comments use.',
            ),
          },
          required: ['id'],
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
            'parent': Schema.string(description: 'Folder id, title or path of titles (World/Questions); omit for the top level.'),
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
            'placements. Links to it elsewhere then show as broken. '
            'restore_from_trash puts it back.',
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
        name: 'list_trash',
        description:
            'What the trash holds, newest first: each deletion with the id '
            'and title of what was deleted, when, and how many artifacts it '
            'took (a folder with its contents). Deleting for good is done '
            'in the app.',
        inputSchema: Schema.object(properties: {}),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _listTrash,
    ),
    (
      Tool(
        name: 'restore_from_trash',
        description:
            'Puts a deletion back: the artifacts where they were (at the top '
            'level if their folder is gone), with their relations, comments, '
            'files, board cards (in their frames, with their connectors) and '
            'Kanban cards. id: the id of what was deleted, or a trash entry '
            'as list_trash names it.',
        inputSchema: Schema.object(
          properties: {'id': Schema.string()},
          required: ['id'],
        ),
      ),
      _restore,
    ),
    (
      Tool(
        name: 'import_file',
        description:
            'Copies a local file (markdown, image, pdf, video, audio...) into '
            'the project as a new artifact. Or, with svg instead of path, '
            'makes an image from SVG source text: a drawing that is sharp at '
            'any size, shown in the app on cards, in documents and as embeds '
            '(read_artifact gives its source back).',
        inputSchema: Schema.object(
          properties: {
            'path': Schema.string(
              description: 'Absolute path on this machine.',
            ),
            'svg': Schema.string(description: 'SVG source (<svg ...>...</svg>), instead of path.'),
            'parent': Schema.string(description: 'Folder id, title or path of titles (World/Sources).'),
            'title': Schema.string(),
          },
        ),
      ),
      _import,
    ),
    (
      Tool(
        name: 'draw_mermaid',
        description:
            'Draws a Mermaid flowchart (flowchart or graph, any direction) as '
            'whiteboard shapes and drawn lines, laid out along its direction; '
            'subgraphs become frames, link labels, arrowheads, dotted and '
            'thick links, style/classDef fills and strokes carry over. '
            'Without board, makes a new whiteboard (in parent, titled title or '
            "the chart's front-matter title) whose notes keep the source; with "
            'board, draws it on that board with its top-left corner at x, y '
            '(default: right of what is there). Lists statements it could not '
            'read. A .mmd or .mermaid file given to import_file does the same '
            'as a new board.',
        inputSchema: Schema.object(
          properties: {
            'source': Schema.string(description: 'The Mermaid flowchart text.'),
            'board': Schema.string(description: 'Board id to draw on; omit for a new board.'),
            'title': Schema.string(),
            'parent': Schema.string(description: 'Folder id, title or path of titles, for a new board.'),
            'x': Schema.num(),
            'y': Schema.num(),
          },
          required: ['source'],
        ),
      ),
      _drawMermaid,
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
            'Suggested types: related, expands, questions, shapes, '
            'contradicts, depends-on, alternative-to, example-of, highlights. '
            'links makes many at once (each with the same fields); the reply '
            'says which failed.',
        inputSchema: Schema.object(
          properties: {
            'from': Schema.string(),
            'to': Schema.string(),
            'type': Schema.string(),
            'from_anchor': Schema.string(),
            'to_anchor': Schema.string(),
            'note': Schema.string(),
            'links': Schema.list(
              items: Schema.object(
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
          },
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
        description:
            'Changes the type or note of existing relations, or turns them '
            'round (reverse: from becomes to; connectors drawing them turn '
            'too). relations changes many alike, e.g. every relation '
            'list_relations found of a retired type.',
        inputSchema: Schema.object(
          properties: {
            'relation': Schema.string(),
            'relations': Schema.list(items: Schema.string(), description: 'Several relation ids, changed alike.'),
            'type': Schema.string(),
            'note': Schema.string(description: 'Empty to remove the note.'),
            'reverse': Schema.bool(),
          },
        ),
      ),
      _updateRelation,
    ),
    (
      Tool(
        name: 'list_relations',
        description:
            'Relations and backlinks of an artifact; with type, only its '
            'relations of that type. type without id lists every relation of '
            'that type in the project (to find stray or retired types).',
        inputSchema: Schema.object(
          properties: {'id': Schema.string(), 'type': Schema.string()},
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
        name: 'list_tags',
        description:
            'Every tag in use, with how many artifacts carry it, its colour if '
            'one was chosen and its description, under the group it is listed '
            'in. Find tagged artifacts with search tag:x.',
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
        name: 'describe_tag',
        description: 'Sets what a tag means, shown when hovering it in the app, or removes the description.',
        inputSchema: Schema.object(
          properties: {
            'tag': Schema.string(),
            'description': Schema.string(description: 'One or two sentences. Omit to remove it.'),
          },
          required: ['tag'],
        ),
      ),
      _describeTag,
    ),
    (
      Tool(
        name: 'group_tags',
        description:
            'Arranges tags under named groups, the headings the app lists them '
            'under (by theme, area, kind…). Groups only organise the list: '
            'they change nothing on documents, filters or searches. With group '
            'and tags, puts the tags in it (made if new); a tag leaves the '
            'group it was in. With tags and no group, takes them out of their '
            'groups. With group and rename, position, color or delete, changes the group.',
        inputSchema: Schema.object(
          properties: {
            'group': Schema.string(description: 'The group\'s name.'),
            'tags': Schema.list(items: Schema.string()),
            'rename': Schema.string(description: 'A new name for the group.'),
            'position': Schema.int(description: 'Where the group goes in the order, from 0.'),
            'color': Schema.string(
              description: 'Like #3a7bd5: the colour of its tags that have none of their own; "" removes it.',
            ),
            'delete': Schema.bool(description: 'Remove the group; its tags stay, ungrouped.'),
          },
        ),
      ),
      _groupTags,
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
        name: 'tag_artifacts',
        description:
            'Adds tags to and/or removes tags from many artifacts in one call. '
            'Other tags are kept. first: true puts the added tags first (a '
            'card takes the colour of its first tag), moving them there if '
            'they are already present.',
        inputSchema: Schema.object(
          properties: {
            'ids': Schema.list(items: Schema.string()),
            'add': Schema.list(items: Schema.string()),
            'remove': Schema.list(items: Schema.string()),
            'first': Schema.bool(),
          },
          required: ['ids'],
        ),
      ),
      _tagArtifacts,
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
        name: 'delete_comment',
        description:
            'Deletes one comment of a thread (comment: its id, from '
            'list_threads), or the whole thread when no comment is given. A '
            'thread goes with its last comment. resolve_thread closes a thread '
            'and keeps it.',
        inputSchema: Schema.object(
          properties: {'thread': Schema.string(), 'comment': Schema.string()},
          required: ['thread'],
        ),
        annotations: ToolAnnotations(destructiveHint: true),
      ),
      _deleteComment,
    ),
    (
      Tool(
        name: 'read_kanban',
        description:
            'Columns of a Kanban board (left to right) with their cards in '
            'order; each card is an artifact. A column tied to a tag (#tag) '
            'shows every document with that tag, within the board\'s scope. '
            'It lists the Kanban\'s views; with view, the cards as that view '
            'groups (and swimlanes) them.',
        inputSchema: Schema.object(
          properties: {
            'id': Schema.string(),
            'view': Schema.string(description: 'A view (id or name): its groups and their cards.'),
          },
          required: ['id'],
        ),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _readKanban,
    ),
    (
      Tool(
        name: 'set_kanban_view',
        description:
            'Adds, changes or deletes a view of a Kanban: a way of looking at its cards, shown as a tab in the app '
            'and choosable for its card on a whiteboard. view names one to change (id or name); without it, or '
            'with a name no view has, a new one is made. Give only what changes. The first view added keeps the '
            "Kanban's own columns as a view before it.",
        inputSchema: Schema.object(
          properties: {
            'kanban': Schema.string(),
            'view': Schema.string(description: 'The view to change (id or name).'),
            'name': Schema.string(),
            'layout': Schema.string(description: 'board (columns; a subgroup makes swimlanes), table or list.'),
            'source': Schema.string(
              description: "board (the Kanban's cards) or scope (every document in its scope, on it or not).",
            ),
            'filter': Schema.string(description: 'Which cards show, in the search syntax ("" for all).'),
            'group': _orNull(
              Schema.string(),
              "Columns by status, type, tags, folder or a field's key; null: the Kanban's own columns.",
            ),
            'subgroup': _orNull(Schema.string(), 'Swimlanes by a second property; null: none.'),
            'sort': Schema.list(
              items: Schema.string(),
              description: 'Keys in turn, "-" first for descending (["priority", "-updated"]); [] for by hand.',
            ),
            'properties': Schema.list(items: Schema.string(), description: 'What each card shows.'),
            'hidden': Schema.list(items: Schema.string(), description: 'Group values (or column ids) not shown.'),
            'hide_empty': Schema.bool(description: 'Leave out groups and lanes without a card.'),
            'delete': Schema.bool(description: 'Delete the view.'),
          },
          required: ['kanban'],
        ),
      ),
      _setKanbanView,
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
            'to the first plain column). End a title with #tie to tie the '
            'column: a tag ("Combat #combat"), a status ("Open #status:open"), '
            'a type ("Ideas #type:idea") or a choice field\'s value ("Now '
            '#priority:P1"). Tying a plain column gives its cards that value; '
            'moving a card into a status column follows its type\'s '
            'transitions.',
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
            'folder (at any depth), carrying any of some tags, of any of some types (templates). '
            'Omit all to show the whole project.',
        inputSchema: Schema.object(
          properties: {
            'kanban': Schema.string(),
            'folder': Schema.string(description: 'Folder id.'),
            'tag': Schema.string(description: 'One tag; tags for several.'),
            'tags': Schema.list(items: Schema.string(), description: 'Several tags: a document carrying any of them.'),
            'type': Schema.string(description: 'One type; types for several.'),
            'types': Schema.list(items: Schema.string(), description: 'Several types: a document of any of them.'),
          },
          required: ['kanban'],
        ),
      ),
      _setKanbanScope,
    ),
    (
      Tool(
        name: 'read_board',
        description:
            'Nodes and connectors of a whiteboard, with positions, frame '
            'members and groups. frames_only lists only the frames (the '
            'outline of a big board); frame lists only what one frame holds, '
            'at any depth, with the connectors touching it; query lists only '
            'the cards whose artifact matches a search (the search syntax: '
            'status:dropped, #tag, words), each with its frame.',
        inputSchema: Schema.object(
          properties: {
            'id': Schema.string(),
            'frames_only': Schema.bool(),
            'frame': Schema.string(description: 'A frame id.'),
            'query': Schema.string(description: 'Only the cards whose artifact matches this search.'),
          },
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
            '"artifact"; boards nest), or is text, a shape (rect, ellipse, or '
            'polygon with sides 3 to 12: 3 a triangle, 4 a diamond; "triangle" '
            'and "diamond" are taken too), a sticky note or a frame (a titled area; its text is '
            'the title). Without x/y, nodes are laid out to the right of the '
            'existing content. A node placed in the area of a frame, or given '
            'frame, joins that frame. Without w and h, a document card is '
            '480 wide and as tall as its whole text, up to 720 (a longer one '
            'says it goes on; double-clicking reads the rest): one width, so '
            'cards line up in columns. A Kanban card shows all its columns: cards draw their content at board '
            'scale, so a bigger card shows more of it. To frame '
            'nodes already placed, use '
            'frame_on_board.',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(),
            'nodes': Schema.list(
              items: Schema.object(
                properties: {
                  'type': Schema.string(
                    description: 'artifact, text, shape, sticky or frame.',
                  ),
                  'artifact': Schema.string(),
                  'text': Schema.string(),
                  'shape': Schema.string(description: 'rect, ellipse or polygon (triangle and diamond are polygons of 3 and 4 sides).'),
                  'sides': Schema.int(description: "A polygon's sides, 3 to 12; the usual: 6."),
                  'color': Schema.string(description: 'Fill; "none" draws a shape as an outline only.'),
                  'stroke': Schema.string(description: "A shape's outline or a text's colour."),
                  'fontSize': Schema.num(),
                  'strokeWidth': Schema.num(),
                  'dash': Schema.string(description: "A shape's outline: solid, dashed or dotted."),
                  'x': Schema.num(),
                  'y': Schema.num(),
                  'w': Schema.num(),
                  'h': Schema.num(),
                  'frame': Schema.string(
                    description: 'A frame to put it in. Without x/y it goes in a row under what the frame holds, '
                        'inside its padding.',
                  ),
                  'fill': Schema.bool(
                    description: 'With frame: as wide as the inside of the frame, on a row of its own (a tracker '
                        'across a section); a document card takes the height its text then needs.',
                  ),
                  'kanban_view': Schema.string(
                    description: "A Kanban card: the view it shows (id or name, see read_kanban); default the Kanban's first.",
                  ),
                  'counts': Schema.bool(
                    description: 'A Kanban card: only each column (group) with its count, about 150 tall: progress at '
                        'map scale.',
                  ),
                  'group': Schema.string(
                    description:
                        'A group id (any word): nodes sharing it move and scale as one (a shape and its label).',
                  ),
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
            'Draws connectors between nodes: one (from, to) or many '
            '(connections). Between two artifact cards a connector stands for '
            'a relation: an existing relation between the two documents (of '
            'relation_type, when given) is reused and its direction followed; '
            'otherwise one is created (type "related" unless given), unless '
            'as_relation is false. A relation is drawn once per board. To draw '
            'every relation between the cards already placed, use '
            'draw_relations. line: true draws a line instead, as the Line and '
            'Arrow tools do (for diagrams: between shapes, or to and from '
            'free points given as from_at/to_at [x, y]); it stands for no '
            'relation, and heads says where its arrowheads are (none, end, '
            'start or both; end by default).',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(),
            'from': Schema.string(description: 'Node id.'),
            'to': Schema.string(description: 'Node id.'),
            'label': Schema.string(),
            'relation_type': Schema.string(),
            'as_relation': Schema.bool(),
            'line': Schema.bool(),
            'heads': Schema.string(),
            'from_at': Schema.list(items: Schema.num()),
            'to_at': Schema.list(items: Schema.num()),
            'connections': Schema.list(
              description: 'Several connectors at once, each with the same fields.',
              items: Schema.object(
                properties: {
                  'from': Schema.string(),
                  'to': Schema.string(),
                  'label': Schema.string(),
                  'relation_type': Schema.string(),
                  'as_relation': Schema.bool(),
                  'line': Schema.bool(),
                  'heads': Schema.string(),
                  'from_at': Schema.list(items: Schema.num()),
                  'to_at': Schema.list(items: Schema.num()),
                },
              ),
            ),
          },
          required: ['board'],
        ),
      ),
      _connect,
    ),
    (
      Tool(
        name: 'draw_relations',
        description:
            'Draws on a whiteboard the relations between the documents it '
            'shows: plain connectors already joining two cards are tied to '
            'their relation, and relations not yet drawn get a connector. '
            'Optionally only some relation types.',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(),
            'types': Schema.list(items: Schema.string()),
          },
          required: ['board'],
        ),
      ),
      _drawRelations,
    ),
    (
      Tool(
        name: 'frame_on_board',
        description:
            'Groups nodes already on a whiteboard in a titled frame: they '
            'become its members. A frame is drawn under everything, always '
            'fits around its members (growing and shrinking as they move or '
            'resize), and moving it moves them.',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(),
            'nodes': Schema.list(items: Schema.string(), description: 'Node ids.'),
            'title': Schema.string(),
            'color': Schema.string(description: 'yellow, orange, pink, green, blue, purple or gray.'),
          },
          required: ['board', 'nodes', 'title'],
        ),
      ),
      _frame,
    ),
    (
      Tool(
        name: 'arrange_on_board',
        description:
            'Lays nodes out in a grid, evenly spaced, in reading order, from '
            'the top left of where they are; a frame among them moves with '
            'what it holds. Give a single frame to lay out what it holds and '
            'fit the frame around it.',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(),
            'nodes': Schema.list(items: Schema.string(), description: 'Node ids.'),
            'columns': Schema.int(description: 'Default: about as wide as tall.'),
            'gap': Schema.num(description: 'Space between nodes; default 40.'),
            'order': Schema.string(
              description: 'position (default: reading order of where they stand) or given (the order of nodes, '
                  'or of the members of the frame).',
            ),
          },
          required: ['board', 'nodes'],
        ),
      ),
      _arrange,
    ),
    (
      Tool(
        name: 'arrange_as_tree',
        description:
            'Lays out what connectors (relations or drawn lines) join to a '
            'root node as a tree: each level a column to the right of the '
            'root (direction down: a row below it), each parent centred on '
            'its children, siblings in the order they stood. The root stays '
            'where it is. For an idea and the ideas that expand it, a mind '
            'map, a hierarchy, a tech or skill tree. Only nodes lists take '
            'part when given; otherwise what shares the frame of the root '
            '(or, for a loose root, the loose nodes). Frames fit afterwards; '
            'tidy_board settles what the tree now overlaps.',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(),
            'root': Schema.string(description: 'Node id of the root.'),
            'nodes': Schema.list(items: Schema.string(), description: 'Node ids that may take part.'),
            'direction': Schema.string(description: 'right (default) or down.'),
            'gap': Schema.num(description: 'Space between siblings; default 40, twice that between levels.'),
          },
          required: ['board', 'root'],
        ),
      ),
      _arrangeTree,
    ),
    (
      Tool(
        name: 'tidy_board',
        description:
            'Spreads apart whatever overlaps on a whiteboard, moving as little '
            'as it can: inside each frame first (frames grow to hold their '
            'contents), then frames and loose nodes. Run it after placing '
            'many nodes.',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(),
            'gap': Schema.num(description: 'Space kept between nodes; default 40.'),
          },
          required: ['board'],
        ),
      ),
      _tidy,
    ),
    (
      Tool(
        name: 'scale_on_board',
        description:
            'Scales nodes as one piece, keeping their layout: each card keeps '
            'its aspect ratio, and the gaps between them scale too, from the '
            'top-left corner of what is picked. A frame brings everything it '
            'holds. What lay to the right or below moves out of the way. Use '
            'it to show more of every card (1.5) without arranging again.',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(),
            'ids': Schema.list(
              items: Schema.string(),
              description: 'Nodes or frames to scale; default the whole board.',
            ),
            'factor': Schema.num(description: 'From 0.25 to 4: 1.5 makes everything half as large again.'),
          },
          required: ['board', 'factor'],
        ),
      ),
      _scale,
    ),
    (
      Tool(
        name: 'arrange_by_connections',
        description:
            'Lays a whiteboard out by its connectors, inside one frame or over '
            'the whole board: a node whose only connector leads to something '
            'in the same frame goes right below it, and the rest are ordered '
            'so that connected things sit side by side and connectors cross '
            'as little as it can find (columns inside frames, rows of frames '
            'and loose nodes at the top level). Frames keep their members and '
            'fit them. Running it again on its own result moves nothing.',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(),
            'frame': Schema.string(description: 'Only inside this frame (and the frames it holds). Default: the whole board.'),
            'gap': Schema.num(description: 'Space kept between nodes; default 40, twice that between frames.'),
          },
          required: ['board'],
        ),
      ),
      _arrangeByLinks,
    ),
    (
      Tool(
        name: 'set_board_options',
        description:
            'Sets what a whiteboard leaves out; give only what changes. hide (the search syntax, e.g. '
            '"status:dropped,parked" or "#archived"; null or "" for none): the cards of the documents it matches '
            'leave the board, now and whenever a document comes to match, and their gaps close; when one no longer '
            'matches (or hide changes) its card comes back into the frame that held it, under what it holds, with '
            'its connectors. The documents stay in the project. fold_answered: an answered question that shaped a '
            'decided document with a card on the board leaves it (that card stands for it), now and whenever one '
            'gets answered; false brings them back under the decision they shaped, and their frames are arranged '
            'by connections.',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(),
            'hide': _orNull(Schema.string(), 'Cards to leave out, as a search.'),
            'fold_answered': Schema.bool(),
          },
          required: ['board'],
        ),
      ),
      _boardOptions,
    ),
    (
      Tool(
        name: 'update_board_nodes',
        description:
            'Moves, resizes or edits existing board nodes. fit: true sizes a '
            'document card to its text (as place_on_board does without w/h). '
            'Moving a frame '
            'moves what it holds. A node moved into the area of a frame joins '
            'that frame, and one moved out of the area of its frame leaves it; '
            'frame (a frame id, or null for none) sets that outright. Frames '
            'always fit what they hold (one that grows moves aside what lay '
            'below or to the right of it), so the x/y/w/h of a frame only matter '
            'while it is empty. group (any id; null: none) puts nodes in a '
            'group: nodes sharing one are picked, moved and scaled as one in '
            'the app, with nothing drawn around them; a group left with one '
            'node ends. show sets which part of a nested board its card '
            'shows: [x, y, w, h] in the units of that board, or null to fit it '
            'all. to_frame: true turns a rectangle into a frame of the same '
            'place and size, titled by its text (the new frame ids are in the '
            'reply).',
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
                  'color': _orNull(Schema.string(), 'Fill; "none" draws a shape as an outline only; null: the usual.'),
                  'stroke': _orNull(Schema.string(), "A shape's outline or a text's colour; null: the usual."),
                  'fontSize': _orNull(Schema.num(), 'Size of the words, in board units; null: the usual.'),
                  'strokeWidth': _orNull(Schema.num(), "A shape's outline thickness; null: the usual."),
                  'dash': _orNull(Schema.string(), "A shape's outline: solid, dashed or dotted; null: solid."),
                  'shape': Schema.string(description: 'rect, ellipse or polygon (triangle and diamond are polygons of 3 and 4 sides).'),
                  'sides': Schema.int(description: "A polygon's sides, 3 to 12; the usual: 6."),
                  'frame': _orNull(
                    Schema.string(),
                    'Frame to put the node in (without x/y: under what it holds, inside its padding); null takes it '
                    'out of its frame.',
                  ),
                  'fill': Schema.bool(
                    description: 'As wide as the inside of its frame (the one given, else its own), at its left '
                        'padding; a document card takes the height its text then needs.',
                  ),
                  'kanban_view': _orNull(
                    Schema.string(),
                    "A Kanban card: the view it shows (id or name); null: the Kanban's first. Sizes the card to it "
                    'unless w/h are given.',
                  ),
                  'counts': Schema.bool(
                    description: 'A Kanban card: true shows only each column (group) with its count; false its cards.',
                  ),
                  'group': _orNull(
                    Schema.string(),
                    'Group to put the node in (any id); null takes it out of its group.',
                  ),
                  'fit': Schema.bool(
                    description: 'A document card keeps its width and takes the height of its text (up to 3:2); a shape '
                        'fits its text, a Kanban card all its columns.',
                  ),
                  'lead': Schema.bool(
                    description: 'With fit, a compact document card: it keeps its width and shows only its title and opening paragraph.',
                  ),
                  'show': _orNull(
                    Schema.list(items: Schema.num()),
                    'A nested board card: the region [x, y, w, h] of its board it shows; null: all of it.',
                  ),
                  'to_frame': Schema.bool(description: 'Turn this rectangle into a frame.'),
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
        name: 'copy_on_board',
        description:
            'Copies nodes of a whiteboard, with what frames among them hold '
            'and the connectors and lines among them, onto the same board or '
            'another (to_board): to reuse a diagram, a legend or a layout. '
            'x, y place the top-left corner of the copy; without them it goes '
            'below the original, or to the right of what the other board holds. '
            'Cards show the same documents; a connector keeps its '
            'relation where that relation is not drawn there yet, else it '
            'becomes a plain connector. Groups are copied as new groups.',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(description: 'The board copied from.'),
            'nodes': Schema.list(items: Schema.string(), description: 'Node ids.'),
            'to_board': Schema.string(description: 'The board copied onto; omit for the same one.'),
            'x': Schema.num(),
            'y': Schema.num(),
          },
          required: ['board', 'nodes'],
        ),
      ),
      _copyOnBoard,
    ),
    (
      Tool(
        name: 'update_board_edges',
        description:
            'Changes how connectors look: label, color (yellow, orange, pink, '
            'purple, blue, green, gray or #rrggbb; empty: back to its relation '
            'type\'s colour), style (straight or curved; empty: the board\'s), '
            'points, the [x, y] board positions it bends through, in order '
            '(empty: none), heads (none, end, start or both), dash (solid, '
            'dashed or dotted) and width. A drawn line (see connect_on_board) '
            'can also have its ends moved: from/to a node id, or from_at/to_at '
            'an [x, y] point. edge_style sets how the board\'s connectors run '
            'when they have no style of their own (curved by default). '
            'relation_type turns a drawn line between two cards into a '
            'connector for a relation of that type (the one already joining '
            'them, if any; its label becomes the note); drawing: true turns a '
            'connector into a drawn line, its relation deleted unless drawn '
            'elsewhere on the board. group '
            '(any id; null: none) puts a drawn line in a group with nodes '
            '(see update_board_nodes). Moving '
            'both ends of a connector moves its bends along; moving one end '
            'alone drops them. read_board lists connector ids.',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(),
            'edges': Schema.list(
              items: Schema.object(
                properties: {
                  'id': Schema.string(),
                  'label': Schema.string(),
                  'color': Schema.string(),
                  'style': Schema.string(),
                  'points': Schema.list(items: Schema.list(items: Schema.num())),
                  'heads': Schema.string(),
                  'dash': Schema.string(),
                  'width': Schema.num(),
                  'from': Schema.string(),
                  'to': Schema.string(),
                  'from_at': Schema.list(items: Schema.num()),
                  'to_at': Schema.list(items: Schema.num()),
                  'group': _orNull(Schema.string(), 'Group to put the line in; null takes it out.'),
                  'relation_type': Schema.string(
                    description: 'Make a drawn line between two cards a relation of this type.',
                  ),
                  'drawing': Schema.bool(description: 'Make a connector a drawn line standing for nothing.'),
                },
                required: ['id'],
              ),
            ),
            'edge_style': Schema.string(description: 'straight or curved'),
          },
          required: ['board'],
        ),
      ),
      _updateEdges,
    ),
    (
      Tool(
        name: 'view_board',
        description:
            'A picture of a whiteboard, to see its layout before rearranging '
            'it: cards with their title, status and start of text, frames, '
            'connectors in their colours with their bends, node and connector '
            'ids, and a grid labelled in board units. Of the part around '
            'nodes (around; a frame brings what it holds), of a region (x, y, '
            'w, h in board units), else of the whole board. It is drawn apart '
            'from the app: what the user sees is not moved. Its text has one '
            'size whatever the scale, so long text is cut (ending in "...") '
            'where the app would show it whole. Too far out to read cards (a '
            'whole large map), it is an overview: cards are blocks of their '
            'colour and each top frame says how many cards and open questions '
            'it holds, to judge the arrangement, balance and connectors; '
            'around a frame reads its cards. Faults that can be listed '
            '(overlaps, cut cards, nodes off their frame, connectors across '
            'frames) find_problems reports.',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(),
            'around': Schema.list(items: Schema.string(), description: 'Node ids to frame the view on.'),
            'x': Schema.num(),
            'y': Schema.num(),
            'w': Schema.num(),
            'h': Schema.num(),
            'width': Schema.int(description: 'Picture width in pixels, 200 to 2400 (default 1400).'),
            'ids': Schema.bool(description: 'Mark nodes and connectors with their ids (default true).'),
          },
          required: ['board'],
        ),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _viewBoard,
    ),
    (
      Tool(
        name: 'remove_from_board',
        description:
            'Removes nodes or connectors from a board (the artifacts and '
            'relations themselves are kept): by id, every connector touching '
            'some nodes (connectors_of), or every connector drawing relations '
            'of a type (relation_type), e.g. to take a busy kind of link off '
            'a map. A card taken out of a frame leaves no hole: what stood '
            'after it in its row moves left, and a row left empty closes up '
            '(close_gaps: false keeps everything where it is).',
        inputSchema: Schema.object(
          properties: {
            'board': Schema.string(),
            'ids': Schema.list(items: Schema.string(), description: 'Node or connector ids.'),
            'connectors_of': Schema.list(items: Schema.string(), description: 'Node ids: their connectors go.'),
            'relation_type': Schema.string(description: 'Connectors drawing relations of this type go.'),
            'close_gaps': Schema.bool(description: 'Default true.'),
          },
          required: ['board'],
        ),
      ),
      _removeFromBoard,
    ),
  ];

  Future<CallToolResult> _guard(
    Tool tool,
    CallToolRequest request,
    FutureOr<CallToolResult> Function(Map<String, Object?>) handler,
  ) async {
    final args = request.arguments ?? const {};
    // An argument the tool doesn't have is refused, not ignored: a
    // misspelt or outdated one would otherwise look as if it had worked.
    final known = tool.inputSchema.properties?.keys.toSet() ?? const <String>{};
    final unknown = [for (final k in args.keys) if (!known.contains(k)) k];
    if (unknown.isNotEmpty) {
      String hint(String k) => switch (known.where((x) => _close(x, k)).firstOrNull) {
        final x? => ' (did you mean $x?)',
        null => '',
      };
      return _error(
        '${tool.name} has no argument ${[for (final k in unknown) '"$k"${hint(k)}'].join(', ')}: nothing was done. '
        'Its arguments: ${(known.toList()..sort()).join(', ')}.',
      );
    }
    try {
      project.refresh();
      return await handler(args);
    } on ProjectException catch (e) {
      return _error(e.message);
    } on _ArgumentError catch (e) {
      return _error(e.message);
    }
  }

  /// Whether [a] and [b] are near enough to be one meant for the other:
  /// one inside the other, or one edit apart.
  static bool _close(String a, String b) {
    if (a.contains(b) || b.contains(a)) return true;
    if ((a.length - b.length).abs() > 1) return false;
    var i = 0;
    while (i < a.length && i < b.length && a[i] == b[i]) {
      i++;
    }
    String rest(String s, int from) => from >= s.length ? '' : s.substring(from);
    return rest(a, i + 1) == rest(b, i + 1) || rest(a, i + 1) == rest(b, i) || rest(a, i) == rest(b, i + 1);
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
        'by type: ${[for (final t in project.schema.types.values) if (all.where((a) => a.type == t.key).toList() case final of when of.isNotEmpty) '${t.key} ${of.length} (${[for (final s in t.statuses) if (of.where((a) => a.status == s.value).length case final n when n > 0) '${s.value} $n'].join(', ')})'].join('; ')}',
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
    // The filters can be written inside the query too.
    final q = project.parseQuery(_optString(args, 'query') ?? '');
    final folder = _optString(args, 'folder') ?? q.folder;
    if (folder != null && project.resolveFolder(folder) == null) {
      throw ProjectException('No folder "$folder" (give its id or exact title)');
    }
    final sort = _optString(args, 'sort') ?? 'relevance';
    if (!const ['relevance', 'updated', 'created', 'title'].contains(sort)) {
      throw ProjectException('sort is relevance, updated, created or title, not "$sort"');
    }
    final found = project.find(
      q.refine(
        kind: _optKind(args),
        filters: [
          if (_optString(args, 'tag') case final t?) ('tags', Project.normalizeTag(t)),
          if (_optString(args, 'type') case final t?) ('type', t),
          if (_optString(args, 'status') case final st?) ('status', st),
        ],
        folder: folder,
      ),
      limit: _optInt(args, 'limit') ?? 20,
      sort: sort,
    );
    final hits = found.hits;
    if (hits.isEmpty) return _text('No matches.');
    final b = StringBuffer();
    if (found.total > hits.length) b.writeln('${hits.length} of ${found.total} matches (raise limit for more):');
    for (final h in hits) {
      if (sort == 'updated' || sort == 'created') {
        b.write('${(sort == 'updated' ? h.artifact.updated : h.artifact.created).split('.').first} ');
      }
      b.writeln(_line(h.artifact));
      if (h.snippet != null) {
        final where = h.anchor == null ? '' : ' (^${h.anchor})';
        b.writeln('    ${h.snippet!.replaceAll('\n', '\n    ')}$where');
      } else if (args['preview'] == true) {
        // The opening lines, until there is a sentence's worth: a first
        // line like "Decided (user):" alone says little.
        final lines = h.artifact.body
            .split('\n')
            .map((l) => stripAnchor(l).trim())
            .where((l) => l.isNotEmpty && !l.startsWith('#') && !l.startsWith('!['));
        var first = '';
        for (final l in lines.take(3)) {
          first = first.isEmpty ? l : '$first $l';
          if (first.length >= 80) break;
        }
        if (first.isNotEmpty) b.writeln('    ${_clipLine(first)}');
      }
    }
    return _text(b.toString());
  }

  CallToolResult _grep(Map<String, Object?> args) {
    final folderArg = _optString(args, 'folder');
    final folder = folderArg == null ? null : project.resolveFolder(folderArg);
    if (folderArg != null && folder == null) throw ProjectException('No folder "$folderArg"');
    final only = _optString(args, 'id');
    if (only != null) project.require(only);
    final found = project.grepLines(
      _string(args, 'pattern'),
      regex: args['regex'] == true,
      caseSensitive: args['case_sensitive'] == true,
      within: folder?.id,
      only: only,
      limit: _optInt(args, 'limit') ?? 100,
    );
    if (found.lines.isEmpty) return _text('No lines match.');
    final context = (_optInt(args, 'context') ?? 0).clamp(0, 20);
    final b = StringBuffer();
    if (found.total > found.lines.length) {
      b.writeln('${found.lines.length} of ${found.total} lines (raise limit, or narrow with folder or id):');
    }
    String? current;
    var shownTo = 0;
    for (final l in found.lines) {
      if (l.artifact.id != current) {
        current = l.artifact.id;
        shownTo = 0;
        b.writeln('## ${l.artifact.title} [${l.artifact.id}]');
      }
      if (context == 0) {
        b.writeln('${l.line}: ${_clipLine(l.text)}');
        continue;
      }
      // Like grep -C: matches with ":", the lines around them with "-",
      // and "--" between runs that don't touch.
      final body = l.artifact.body.split('\n');
      final from = math.max(math.max(1, l.line - context), shownTo + 1);
      if (shownTo > 0 && from > shownTo + 1) b.writeln('--');
      for (var i = from; i <= math.min(body.length, l.line + context); i++) {
        b.writeln('$i${i == l.line ? ':' : '-'} ${_clipLine(body[i - 1])}');
        shownTo = i;
      }
    }
    return _text(b.toString());
  }

  /// Says when a shape's text likely needs more room than it has, at its
  /// width: the app would clip it. Estimated, as fit sizes it.
  /// A note when document card [n] hides text it would show at its
  /// default size.
  static String _cut(BoardNode n, Artifact a) {
    if (a.kind == ArtifactKind.kanban && (n.kanbanView != null || n.compact)) {
      return ' (${[if (n.kanbanView != null) 'view ${n.kanbanView}', if (n.compact) 'counts only'].join(', ')})';
    }
    if (a.kind != ArtifactKind.document || n.compact) return '';
    final needs = cutCardNeeds(a, n.w, n.h);
    return needs == null ? '' : ' (cut: about ${n.w.round()}x${needs.round()} shows its text; fit sizes it)';
  }

  static String _overflow(BoardNode n) {
    final text = n.text ?? '';
    if (text.trim().isEmpty) return '';
    final (_, needs) = estimateShapeSize(text, n.shape, sides: n.sides, width: n.w, fontSize: n.fontSize);
    return needs > n.h + 8 ? ' (text needs about ${n.w.round()}x${needs.round()}: fit sizes it)' : '';
  }

  /// [schema], or null to clear the value.
  static Schema _orNull(Schema schema, String description) =>
      Schema.combined(anyOf: [schema, Schema.nil()], description: description);

  static String _clipLine(String s) => s.length > 300 ? '${s.substring(0, 300)}…' : s;

  CallToolResult _findProblems(Map<String, Object?> args) {
    final found = project.findProblems();
    if (found.isEmpty) return _text('No problems found.');
    final limit = _optInt(args, 'limit') ?? 30;
    final b = StringBuffer();
    for (final MapEntry(key: kind, value: items) in found.entries) {
      b.writeln('## $kind (${items.length})');
      for (final f in items.take(limit)) {
        b.writeln('- "${f.artifact.title}" [${f.artifact.id}]: ${f.detail}');
      }
      if (items.length > limit) b.writeln('- ... and ${items.length - limit} more');
    }
    return _text(b.toString());
  }

  CallToolResult _read(Map<String, Object?> args) {
    final many = _optStrings(args, 'ids');
    if (many != null && many.isNotEmpty) {
      // Several at once: their text, one after another.
      return CallToolResult(
        content: [
          for (final id in many)
            for (final c in _readOne({...args, 'id': id}).content)
              if (c is TextContent) c,
        ],
      );
    }
    return _readOne(args);
  }

  CallToolResult _readOne(Map<String, Object?> args) {
    final a = project.require(_string(args, 'id'));
    // body_only: the title line, then the text, without the metadata.
    final b = StringBuffer()
      ..write(args['body_only'] == true ? '# ${a.title} [${a.id}]\n' : _header(a, full: true));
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
        } else if (p.extension(a.file!).toLowerCase() == '.svg') {
          // A vector picture is text: its source says what it draws.
          final source = file.readAsStringSync();
          b
            ..writeln('SVG source (${a.file}):')
            ..writeln(
              source.length > 200000 ? '${source.substring(0, 200000)}\n... (cut at 200000 characters)' : source,
            );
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
    b.writeln('---');
    final text = args['expand_embeds'] == true ? _expand(a.body, {a.id}, 0) : a.body;
    final lines = text.isEmpty ? <String>[] : text.split('\n');
    if (args['outline'] == true) {
      final doc = MarkdownDoc(a.body);
      final headings = doc.blocks.where((x) => x.type == BlockType.heading).toList();
      b.writeln(
        headings.isEmpty
            ? '(outline: ${lines.length} lines, no headings)'
            : '(outline: ${lines.length} lines; headings with their line numbers)',
      );
      for (final h in headings) {
        final anchor = h.anchor == null ? '' : ' ^${h.anchor}';
        b.writeln('${h.start + 1}: ${stripAnchor(doc.lines[h.start]).trim()}$anchor');
      }
    } else {
      var from = 1, to = lines.length;
      final section = _optString(args, 'section');
      if (section != null) {
        if (args['expand_embeds'] == true) throw ProjectException('section and expand_embeds go separately');
        final range = _sectionLines(a, section);
        (from, to) = (range.$1, range.$2);
        if (range.$3.isNotEmpty) {
          final others = range.$3.length == 1 ? 'the other starts at line' : 'the others start at lines';
          b.writeln('(${range.$3.length + 1} sections are titled "$section": this one; $others '
              '${range.$3.join(', ')}: read with offset)');
        }
      }
      final offset = _optInt(args, 'offset'), limit = _optInt(args, 'limit');
      if (offset != null) from = offset.clamp(1, lines.length + 1);
      if (limit != null) {
        to = (from + limit - 1).clamp(0, to);
      } else if (to - from + 1 > _readCap) {
        // Like a file read: a long body comes in parts.
        to = from + _readCap - 1;
      }
      final numbered = args['line_numbers'] == true;
      final partial = from > 1 || to < lines.length;
      if (numbered || section != null || offset != null || limit != null || partial) {
        final more = to < lines.length && section == null ? '; offset ${to + 1} reads on' : '';
        b.writeln('(lines $from to $to of ${lines.length}$more)');
      }
      for (var i = from; i <= to && i <= lines.length; i++) {
        b.writeln(numbered ? '$i\t${lines[i - 1]}' : lines[i - 1]);
      }
    }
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
    if (!const {'folder', 'document', 'board', 'kanban', 'web'}.contains(kindName)) {
      throw _ArgumentError(
        'kind must be folder, document, board, kanban or web (use import_file for media)',
      );
    }
    final aboutId = _optString(args, 'about');
    final parent = aboutId != null && !args.containsKey('parent')
        ? project.require(aboutId).parent
        : _folderArg(args, near: aboutId);
    final kanban = kindName == 'kanban';
    final template = _optString(args, 'template');
    if (aboutId != null) {
      // A question about a document (or block): linked to it.
      final type = _optString(args, 'type') ?? ProjectSchema.question;
      if (kindName != 'document' || type != ProjectSchema.question) {
        throw _ArgumentError('about is for a question: a document of type question');
      }
      var q = project.ask(
        _string(args, 'title'),
        about: Endpoint(aboutId, _optAnchor(args, 'about_anchor')),
        details: _optString(args, 'body') ?? '',
        parent: parent,
        template: template,
        tags: _optStrings(args, 'tags')?.map(Project.normalizeTag).toList(),
        fields: _optMap(args, 'fields'),
        status: _optString(args, 'status'),
      );
      if (_optString(args, 'after') case final after?) q = project.moveArtifact(q.id, parent: parent, after: after);
      return _text('Created ${_line(q)}, a question about ${_line(project.require(aboutId)).substring(2)}${_brokenLinks(q)}');
    }
    var a = project.createArtifact(
      title: _string(args, 'title'),
      kind: ArtifactKind.parse(kindName),
      template: kanban ? null : template,
      parent: parent,
      body: _optString(args, 'body') ?? '',
      tags: _optStrings(args, 'tags')?.map(Project.normalizeTag).toList(),
      type: _optString(args, 'type'),
      status: _optString(args, 'status'),
      fields: _optMap(args, 'fields'),
      ownFields: [for (final e in _optMap(args, 'own_fields').entries) _fieldSpec('own_fields', e.key, e.value, null)],
      url: _optString(args, 'url'),
      blank: args['blank'] == true,
      kanbanTemplate: switch (kanban ? template : null) {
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
    if (kanban && (args['columns'] != null || args['scope'] != null)) {
      final scope = _optMap(args, 'scope');
      if (scope.isNotEmpty) {
        project.setKanbanScope(a.id, folder: scope['folder'] as String?, tags: _oneOrMany(scope, 'tag'), types: _oneOrMany(scope, 'type'));
      }
      final columns = _optStrings(args, 'columns');
      if (columns != null) _setKanbanColumns({'kanban': a.id, 'columns': columns});
      return _text('Created ${_line(a)}\n${_kanbanText(a.id, project.readKanban(a.id), cards: false)}');
    }
    return _text('Created ${_line(a)}${_brokenLinks(a)}');
  }

  CallToolResult _update(Map<String, Object?> args) {
    final body = _optString(args, 'body');
    if (body != null && args['drop_anchors'] != true) project.checkAnchorsKept(_string(args, 'id'), body);
    final before = project.require(_string(args, 'id')).body;
    final a = project.updateArtifact(
      _string(args, 'id'),
      title: _optString(args, 'title'),
      body: _optString(args, 'body'),
      tags: _optStrings(args, 'tags')?.map(Project.normalizeTag).toList(),
      url: _optString(args, 'url'),
    );
    return _text('Updated ${_line(a)}${_brokenLinks(a, before)}');
  }

  CallToolResult _setFields(Map<String, Object?> args) {
    final ids = _optStrings(args, 'ids');
    if (ids != null && ids.isNotEmpty) {
      // Short: which changed, and why any failed.
      final done = <String>[], failed = <String>[];
      for (final id in ids) {
        try {
          _setFields({...args, 'ids': null, 'id': id});
          done.add(id);
        } on ProjectException catch (e) {
          failed.add('$id failed: ${e.message}');
        }
      }
      return _text(
        [
          'Updated ${done.length} of ${ids.length}${done.isEmpty ? '' : ': ${done.join(', ')}'}',
          ...failed,
        ].join('\n'),
      );
    }
    // "" makes the document plain: read it raw, since _optString drops it.
    final type = args['type'] is String ? args['type'] as String : null;
    final a = project.setFields(
      _string(args, 'id'),
      type: type == null || type.isEmpty ? null : type,
      clearType: type != null && type.isEmpty,
      status: _optString(args, 'status'),
      values: _optMap(args, 'fields'),
      ownFields: {
        for (final e in _optMap(args, 'own_fields').entries)
          e.key: e.value == null
              ? null
              : _fieldSpec('own_fields', e.key, e.value, project.require(_string(args, 'id')).ownFields.where((f) => f.key == e.key).firstOrNull),
      },
    );
    return _text(
      'Updated ${_line(a)}${switch (_nextMoves(a)) {
        '' => '',
        final next => '\n$next',
      }}',
    );
  }

  String _value(Object? v) => v is List ? v.join('+') : '$v';

  String _templateLine(DocTemplate t) => [
    '- ${t.title} {${t.key}}',
    if (t.fields.isNotEmpty) 'fields ${t.fields.map((f) => f.key).join(', ')}',
    if (t.rules.isNotEmpty) '${t.rules.length} rule${t.rules.length == 1 ? '' : 's'}',
    if (t.values.isNotEmpty) 'starts with ${[for (final e in t.values.entries) '${e.key} ${_value(e.value)}'].join(', ')}',
    if (t.tags.isNotEmpty) t.tags.map((x) => '#$x').join(' '),
  ].join(', ');

  CallToolResult _listTemplates(Map<String, Object?> args) {
    final all = project.templates;
    if (all.isEmpty) return _text('No templates yet (define_template).');
    final b = StringBuffer();
    for (final t in all) {
      b.writeln(_templateLine(t));
      if (t.description != null) b.writeln('    ${t.description}');
      if (t.sections.isNotEmpty) b.writeln('    sections: ${t.sections.join(' / ')}');
    }
    return _text(b.toString());
  }

  String _describeTemplate(DocTemplate t) {
    final b = StringBuffer('# ${t.title} {${t.key}}${t.icon == null ? '' : ', icon ${t.icon}'}${t.color == null ? '' : ', ${t.color}'}\n');
    if (t.description != null) b.writeln(t.description);
    if (t.tags.isNotEmpty) b.writeln('Tags: ${t.tags.map((x) => '#$x').join(' ')}');
    b.writeln('\n## Fields');
    if (t.fields.isEmpty) b.writeln('None.');
    for (final f in t.fields) {
      b.writeln(
        '- ${f.key}${f.label == null ? '' : ' (${f.label})'}: ${f.kind.name}${f.required ? ', required' : ''}${f.onCards ? ', on cards' : ''}${f.open ? ', open' : ''}'
        '${t.values.containsKey(f.key) ? ', starts ${_value(t.values[f.key])}' : ''}${f.description == null ? '' : ': ${f.description}'}',
      );
      for (final o in f.options) {
        b.writeln(
          '  - ${o.value}${o.label == null ? '' : ' (${o.label})'}${o.color == null ? ', no colour' : ', ${o.color}'}'
          '${o.strike ? ', struck through' : ''}${o.description == null ? '' : ': ${o.description}'}',
        );
      }
    }
    b.writeln('\n## Rules');
    if (t.rules.isEmpty) b.writeln('None.');
    for (final r in t.rules) {
      switch (r.kind) {
        case RuleKind.moves:
          b.writeln('- moves on ${r.field}:');
          for (final m in r.moves) {
            b.writeln('  - "${m.label}": ${m.from.isEmpty ? 'any' : m.from.join('/')} -> ${m.to}${m.requires == null ? '' : ' (requires ${m.requires})'}');
          }
        case RuleKind.range:
          b.writeln('- range on ${r.field}: ${r.min ?? 'no lowest'} to ${r.max ?? 'no highest'}${r.whole ? ', whole' : ''}');
        case RuleKind.needed:
          b.writeln('- needed on ${r.field}: when ${r.when.join(', ')}${r.values.isEmpty ? '' : ', must be ${r.values.join(' or ')}'}');
      }
    }
    b
      ..writeln('\n## Body')
      ..write(t.body.isEmpty ? '(empty)\n' : t.body);
    return b.toString();
  }

  CallToolResult _readTemplate(Map<String, Object?> args) => _text(_describeTemplate(project.requireTemplate(_string(args, 'key'))));
  /// A field from its spec ({kind, label, description, options, open,
  /// on_cards}) under [arg]: what [old] has stays unless given; a key
  /// another template or document has comes as it is there (the same
  /// field).
  FieldDef _fieldSpec(String arg, String k, Object? value, FieldDef? old) {
    if (value is! Map) throw _ArgumentError('$arg.$k is a field ({"kind": ...}) or null');
    final spec = value.cast<String, Object?>();
    final shared = old == null ? project.schema.fields[k] : null;
    final base = old ?? shared?.bare;
    final kind = spec['kind'] ?? base?.kind.name ?? (k == DocTemplate.status ? 'choice' : null);
    if (FieldKind.parse(kind) == null) {
      throw _ArgumentError('$arg.$k: kind must be one of ${FieldKind.values.map((k) => k.name).join(', ')}');
    }
    return FieldDef.fromJson(k, {
      ...?base?.toJson(),
      'type': kind,
      for (final p in const ['label', 'description', 'options', 'open', 'required'])
        if (spec.containsKey(p)) p: spec[p],
      if (spec.containsKey('on_cards')) 'onCards': spec['on_cards'],
    });
  }


  CallToolResult _defineTemplate(Map<String, Object?> args) {
    final key = _string(args, 'key');
    if (args['remove'] == true) {
      project.removeTemplate(key);
      return _text('Removed template $key.');
    }
    final copy = _optString(args, 'copy_from');
    final existing = project.template(key);
    if (copy != null && existing != null) throw _ArgumentError('copy_from starts a new template, and $key exists');
    final was = existing ?? (copy == null ? DocTemplate(key: key) : project.requireTemplate(copy).copyWith(key: key));
    final icon = _optString(args, 'icon');
    if (icon != null && !typeIconNames.contains(icon)) throw _ArgumentError('icon must be one of ${typeIconNames.join(', ')}');

    // Fields: changed by key, the rest kept.
    var fields = [...was.fields];
    var values = {...was.values};
    var rules = [...was.rules];
    if (args['fields'] case final Map given) {
      for (final e in given.entries) {
        final k = '${e.key}';
        final old = fields.where((f) => f.key == k).firstOrNull;
        if (e.value == null) {
          fields.removeWhere((f) => f.key == k);
          values.remove(k);
          rules.removeWhere((r) => r.field == k || (k == DocTemplate.status && r.kind == RuleKind.needed));
          continue;
        }
        final f = _fieldSpec('fields', k, e.value, old);
        fields = old == null ? [...fields, f] : [for (final x in fields) x.key == k ? f : x];
        // Values no longer offered leave the moves and statuses that named them.
        if (f.isChoice) {
          bool has(String v) => f.open || f.option(v) != null;
          rules = [
            for (final r in rules)
              if (r.field == k && r.kind == RuleKind.moves)
                r.copyWith(moves: [for (final m in r.moves) if (has(m.to) && m.from.every(has)) m])
              else if (k == DocTemplate.status && r.kind == RuleKind.needed)
                r.copyWith(when: [for (final s in r.when) if (has(s)) s])
              else
                r,
          ];
          if (values[k] case final String v when !has(v)) values.remove(k);
        }
      }
    }
    if (args['values'] case final Map given) {
      for (final e in given.entries) {
        e.value == null ? values.remove('${e.key}') : values['${e.key}'] = e.value;
      }
    }
    if (args['rules'] case final List given) {
      for (final r in given) {
        if (r is! Map) throw _ArgumentError('each rule is {"rule", "field", ...}');
        final m = r.cast<String, Object?>();
        final kind = RuleKind.parse(m['rule']);
        if (kind == null) throw _ArgumentError('rule must be moves, range or needed');
        final field = '${m['field']}';
        rules.removeWhere((x) => x.kind == kind && x.field == field);
        if (m['remove'] != true) rules.add(FieldRule.fromJson({...m, 'rule': kind.name, 'field': field}));
      }
    }
    final t = project.defineTemplate(
      DocTemplate(
        key: key,
        name: _optString(args, 'name') ?? (existing == null && copy != null ? null : was.name),
        description: _optString(args, 'description') ?? was.description,
        icon: icon ?? was.icon,
        color: _optString(args, 'color') ?? was.color,
        fields: fields,
        values: values,
        rules: [for (final r in rules) if (r.kind != RuleKind.needed || r.when.isNotEmpty) r],
        tags: _optStrings(args, 'tags') ?? was.tags,
        body: _optString(args, 'body') ?? was.body,
      ),
    );
    return _text('Template ${existing == null ? 'added' : 'changed'}:\n${_describeTemplate(t)}');
  }

  CallToolResult _applyTemplate(Map<String, Object?> args) {
    final r = project.applyTemplate(_string(args, 'id'), _string(args, 'template'));
    return _text(
      r.added.isEmpty ? 'Already follows it: ${_line(r.artifact)}' : 'Added ${r.added.join(', ')} to ${_line(r.artifact)}',
    );
  }

  CallToolResult _editBody(Map<String, Object?> args) {
    final id = _string(args, 'id');
    final before = project.require(id).body;
    final newText = args['new_text'] as String? ?? '';
    final ifUpdated = _optString(args, 'if_updated');
    final keep = args['drop_anchors'] != true;
    final Artifact a;
    if (args['start_line'] is num) {
      final start = (args['start_line'] as num).toInt();
      final end = args['end_line'] is num ? (args['end_line'] as num).toInt() : start;
      a = project.replaceLines(id, start, end, newText, ifUpdated: ifUpdated, keepLinkedAnchors: keep);
    } else if (args['append'] == true) {
      if (ifUpdated != null) project.editBodyMany(id, const [], ifUpdated: ifUpdated);
      a = project.appendBody(id, newText);
    } else if (args['edits'] is List) {
      a = project.editBodyMany(id, [
        for (final e in (args['edits'] as List).cast<Map>())
          (e['old_text'] as String? ?? '', e['new_text'] as String? ?? '', e['replace_all'] == true),
      ], ifUpdated: ifUpdated, keepLinkedAnchors: keep);
    } else {
      a = project.editBodyMany(id, [
        (_string(args, 'old_text'), newText, args['replace_all'] == true),
      ], ifUpdated: ifUpdated, keepLinkedAnchors: keep);
    }
    return _text('Edited ${_line(a)} (updated ${a.updated})\n${_changedLines(before, a.body)}${_brokenLinks(a, before)}');
  }

  /// A warning when [a]'s text links to ids or blocks that don't exist,
  /// the ones not already broken in [before]: caught as they are written.
  String _brokenLinks(Artifact a, [String before = '']) {
    final old = {for (final l in extractLinks(before)) '${l.target}#${l.anchor}'};
    final broken = <String>{};
    for (final l in extractLinks(a.body)) {
      if (old.contains('${l.target}#${l.anchor}')) continue;
      final target = project.artifact(l.target);
      if (target == null) {
        broken.add('[[${l.target}]] (no such id)');
      } else if (l.anchor != null && MarkdownDoc(target.body).blockByAnchor(l.anchor!) == null) {
        broken.add('[[${l.target}#${l.anchor}]] (no such block in "${target.title}")');
      }
    }
    return broken.isEmpty
        ? ''
        : '\nWarning: links to what does not exist: ${broken.join(', ')}. Search for the right id and fix them.';
  }

  /// The moves open from [a]'s status ("next: Favour (favoured), ..."),
  /// and the statuses further on, reached through them in one go.
  String _nextMoves(Artifact a) {
    final type = project.schema.type(a.type);
    if (type == null) return '';
    final next = type.movesFrom(a.status);
    if (next.isEmpty) return '';
    final further = [
      for (final r in type.reachableFrom(a.status))
        if (r.path.length > 1) '${r.to} (via ${r.path.take(r.path.length - 1).map((t) => t.to).join(', ')})',
    ];
    return 'next: ${next.map((m) => '${m.label} (${m.to})').join(', ')}'
        '${further.isEmpty ? '' : '; further in one go: ${further.join(', ')}'}';
  }

  /// The lines of [after] that differ from [before], numbered, with a
  /// line of context either side.
  static String _changedLines(String before, String after) {
    final a = before.split('\n'), b = after.split('\n');
    var top = 0;
    while (top < a.length && top < b.length && a[top] == b[top]) {
      top++;
    }
    var tail = 0;
    while (tail < a.length - top && tail < b.length - top && a[a.length - 1 - tail] == b[b.length - 1 - tail]) {
      tail++;
    }
    final from = (top - 1).clamp(0, b.length), to = (b.length - tail + 1).clamp(0, b.length);
    if (from >= to) return '(lines ${top + 1}: removed)';
    final shown = [for (var i = from; i < to && i < from + 40; i++) '${i + 1}\t${b[i]}'];
    return [...shown, if (to - from > 40) '... (${to - from - 40} more lines)'].join('\n');
  }

  CallToolResult _move(Map<String, Object?> args) {
    final a = project.moveArtifact(
      _string(args, 'id'),
      parent: _folderArg(args, near: _string(args, 'id')),
      after: _optString(args, 'after'),
      first: args['first'] == true,
    );
    final path = project.ancestors(a.id).map((x) => x.title).join(' > ');
    return _text(
      'Moved ${_line(a)}\nnow in: ${path.isEmpty ? '(top level)' : path}',
    );
  }

  CallToolResult _listTrash(Map<String, Object?> args) {
    final all = project.listTrash();
    if (all.isEmpty) return _text('The trash is empty.');
    return _text([
      for (final e in all)
        '- ${e.title} [${e.id}] (${e.kind.name}${e.count > 1 ? ', with ${e.count - 1} inside' : ''}), '
            'deleted ${e.deleted.split('.').first}, entry ${e.name}',
    ].join('\n'));
  }

  CallToolResult _restore(Map<String, Object?> args) {
    final back = project.restoreFromTrash(_string(args, 'id'));
    return _text('Restored ${back.length} artifact(s):\n${back.map(_line).join('\n')}');
  }

  CallToolResult _delete(Map<String, Object?> args) {
    final result = project.deleteArtifact(
      _string(args, 'id'),
      recursive: args['recursive'] == true,
    );
    final b = StringBuffer(
      'Moved ${result.removed.length} artifact(s) to the trash (restore_from_trash puts them back).',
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
    final svg = _optString(args, 'svg');
    if (svg != null) {
      if (!svg.contains('<svg')) throw _ArgumentError('svg must be SVG source, with an <svg> element');
      final title = _optString(args, 'title') ?? 'Drawing';
      // Through a file of that name, so the import names it as usual.
      final dir = Directory.systemTemp.createTempSync('stormcenter-svg');
      try {
        final name = title.replaceAll(RegExp(r'[^\w\- ]+'), '').trim();
        final file = File(p.join(dir.path, '${name.isEmpty ? 'drawing' : name}.svg'))..writeAsStringSync(svg);
        final a = project.importFile(file.path, parent: _folderArg(args), title: title);
        return _text('Imported ${_line(a)}');
      } finally {
        dir.deleteSync(recursive: true);
      }
    }
    final a = project.importFile(
      _string(args, 'path'),
      parent: _folderArg(args),
      title: _optString(args, 'title'),
    );
    return _text('Imported ${_line(a)}');
  }

  CallToolResult _drawMermaid(Map<String, Object?> args) {
    final source = _string(args, 'source');
    final boardId = _optString(args, 'board');
    final b = StringBuffer();
    List<String> skipped;
    if (boardId == null) {
      final made = project.importMermaid(source, title: _optString(args, 'title'), parent: _folderArg(args));
      final board = project.readBoard(made.board.id);
      b.write('Made ${_line(made.board)}: ${board.nodes.length} nodes, ${board.edges.length} lines.');
      skipped = made.skipped;
    } else {
      final board = project.readBoard(boardId);
      final right = board.nodes.fold(0.0, (x, n) => x > n.x + n.w + 120 ? x : n.x + n.w + 120);
      final x = (args['x'] as num?)?.toDouble() ?? right;
      final y = (args['y'] as num?)?.toDouble() ?? 0;
      final drawn = project.drawMermaid(boardId, source, x: x, y: y);
      b.write('Drew ${drawn.nodes.length} nodes and ${drawn.edges.length} lines at ($x, $y): ');
      b.write(drawn.nodes.map((n) => '${n.id} "${n.text ?? ''}"').join(', '));
      skipped = drawn.skipped;
    }
    if (skipped.isNotEmpty) {
      b.write('\nNot read: ${skipped.map((s) => '`$s`').join('; ')}');
    }
    return _text(b.toString());
  }

  CallToolResult _guide(Map<String, Object?> args) {
    final topic = _optString(args, 'topic')?.trim().toLowerCase();
    if (topic == null || topic.isEmpty) return _text(guideIndex);
    if (topic == 'all') return _text(guideTopics.values.join('\n\n'));
    final text = guideTopics[topic];
    if (text == null) {
      throw ProjectException(
        'No guide topic "$topic". Topics: ${guideTopics.keys.join(', ')}, all.',
      );
    }
    return _text(text);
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
    if (args['links'] is List) {
      final out = <String>[];
      for (final (i, raw) in (args['links'] as List).cast<Map>().indexed) {
        final l = raw.cast<String, Object?>();
        try {
          final r = project.link(
            Endpoint(_string(l, 'from'), _optAnchor(l, 'from_anchor')),
            Endpoint(_string(l, 'to'), _optAnchor(l, 'to_anchor')),
            type: _string(l, 'type'),
            note: _optString(l, 'note'),
          );
          out.add('Linked ${_relationLine(r, null)}');
        } on ProjectException catch (e) {
          out.add('Link ${i + 1} failed: ${e.message}');
        }
      }
      return _text(out.join('\n'));
    }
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
    final ids = [?_optString(args, 'relation'), ...?_optStrings(args, 'relations')];
    if (ids.isEmpty) throw _ArgumentError('Give relation or relations');
    final lines = [
      for (final id in ids)
        _relationLine(
          project.updateRelation(
            id,
            type: _optString(args, 'type'),
            note: args['note'] as String?,
            reverse: args['reverse'] == true,
          ),
          null,
        ),
    ];
    return _text(lines.length == 1 ? 'Relation is now ${lines.single}' : 'Relations now:\n${lines.join('\n')}');
  }

  CallToolResult _listRelations(Map<String, Object?> args) {
    final id = _optString(args, 'id');
    final type = _optString(args, 'type');
    if (id == null) {
      // Project-wide: every relation of a type.
      if (type == null) throw ProjectException('Give id (one artifact) or type (every relation of that type)');
      final all = [for (final r in project.relations) if (r.type == type) r];
      if (all.isEmpty) return _text('No relations of type "$type".');
      return _text([for (final r in all) _relationLine(r, null)].join('\n'));
    }
    project.require(id);
    if (type != null) {
      final all = [for (final r in project.relationsOf(id)) if (r.type == type) r];
      return _text(all.isEmpty ? 'No "$type" relations.' : [for (final r in all) _relationLine(r, id)].join('\n'));
    }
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
        b.writeln('- ${c.author} (${c.created}) [${c.id}]: ${c.body}');
      }
      b.writeln();
    }
    return _text(b.toString());
  }

  /// The folder a `parent` argument names, near artifact [near] (see
  /// [_nearestFolder]); null or "" for the top level.
  String? _folderArg(Map<String, Object?> args, {String key = 'parent', String? near}) {
    final v = _optString(args, key);
    return v == null || v.trim().isEmpty ? null : _nearestFolder(v, near);
  }

  /// The folder [idOrTitle] names: an id; a path of titles from the top
  /// level (`Voxel engine/Questions`), or from the folder its first title
  /// names; else the folder of that title nearest artifact [near]: in its
  /// folder, else in the folders above it, closest first; else the only
  /// one of that title.
  String _nearestFolder(String idOrTitle, String? near) {
    if (project.artifact(idOrTitle) case final a? when a.kind == ArtifactKind.folder) return a.id;
    final low = idOrTitle.trim().toLowerCase();
    final steps = idOrTitle.split(RegExp(r'\s*(?:/|>)\s*')).where((x) => x.trim().isNotEmpty).toList();
    final exact = project.artifacts.any((a) => a.kind == ArtifactKind.folder && a.title.toLowerCase() == low);
    if (steps.length > 1 && !exact) {
      // The first step: at the top level if there is one, else as a title.
      final first = steps.first.toLowerCase();
      final top = project.artifacts
          .where((a) => a.kind == ArtifactKind.folder && a.parent == null && a.title.toLowerCase() == first)
          .firstOrNull;
      var at = top?.id ?? _nearestFolder(steps.first, near);
      for (final step in steps.skip(1)) {
        final child = project.artifacts
            .where((a) => a.kind == ArtifactKind.folder && a.parent == at && a.title.toLowerCase() == step.toLowerCase())
            .firstOrNull;
        if (child == null) {
          final there = project.artifacts
              .where((a) => a.kind == ArtifactKind.folder && a.parent == at)
              .map((a) => a.title);
          throw ProjectException(
            'No folder "$step" in "${project.require(at).title}"${there.isEmpty ? '' : ' (it holds ${there.join(', ')})'}',
          );
        }
        at = child.id;
      }
      return at;
    }
    final named = [
      for (final a in project.artifacts)
        if (a.kind == ArtifactKind.folder && a.title.toLowerCase() == low) a,
    ];
    if (near != null) {
      final up = [null, ...project.ancestors(near).map((a) => a.id)].reversed.toList();
      for (final place in up) {
        // A folder of that name in [place], or [place] itself.
        if (place != null && project.artifact(place)?.title.toLowerCase() == low) return place;
        if (named.where((f) => f.parent == place).firstOrNull case final f?) return f.id;
      }
    }
    if (named.length == 1) return named.single.id;
    throw ProjectException(
      named.isEmpty ? 'No folder "$idOrTitle"' : '${named.length} folders are titled "$idOrTitle": give its id, or about',
    );
  }

  CallToolResult _listTags(Map<String, Object?> args) {
    final counts = project.tagCounts();
    if (counts.isEmpty) return _text('No tags yet.');
    final colors = project.tagColors;
    final bare = counts.keys.where((t) => project.tagDescription(t) == null).length;
    String line(String tag) =>
        '#$tag: ${counts[tag]}${colors[tag] == null ? '' : ' (${colors[tag]})'}'
        '${project.tagDescription(tag) == null ? ' (no description)' : ': ${project.tagDescription(tag)}'}';
    final groups = project.tagGroups;
    final rest = [for (final t in counts.keys) if (project.tagGroupOf(t) == null) t];
    return _text([
      for (final g in groups) ...[
        '## ${g.name}${g.color == null ? '' : ' (${g.color}, for its tags without one)'}',
        for (final t in g.tags) if (counts.containsKey(t)) line(t),
        if (!g.tags.any(counts.containsKey)) '(no tag in use)',
        '',
      ],
      if (groups.isNotEmpty && rest.isNotEmpty) '## Not in a group',
      for (final t in rest) line(t),
      if (bare > 0) '\n$bare tag(s) without a description: describe_tag says what belongs under one.',
    ].join('\n'));
  }

  CallToolResult _groupTags(Map<String, Object?> args) {
    final group = _optString(args, 'group');
    final tags = _optStrings(args, 'tags');
    if (group == null) {
      if (tags == null) throw _ArgumentError('Give a group, tags, or both');
      project.ungroupTags(tags);
      return _text('${tags.map((t) => '#${Project.normalizeTag(t)}').join(' ')}: in no group now.');
    }
    if (args['delete'] == true) {
      project.removeTagGroup(group);
      return _text('Group $group removed; its tags are in no group.');
    }
    final exists = project.tagGroups.any((g) => g.name == group);
    if (tags != null || !exists) project.groupTags(group, tags ?? const []);
    final rename = _optString(args, 'rename');
    final position = _optInt(args, 'position');
    final color = args['color'] is String ? args['color'] as String : null;
    if (rename != null || position != null || color != null) {
      project.updateTagGroup(group, to: rename, index: position, color: color);
    }
    final now = project.tagGroups.firstWhere((g) => g.name == (rename?.trim() ?? group.trim()));
    return _text(
      'Group ${now.name}${exists ? '' : ' (new)'}${now.color == null ? '' : ' (${now.color})'}: '
      '${now.tags.isEmpty ? 'no tags yet' : now.tags.map((t) => '#$t').join(' ')}.',
    );
  }

  CallToolResult _describeTag(Map<String, Object?> args) {
    final tag = Project.normalizeTag(_string(args, 'tag'));
    project.setTagDescription(tag, _optString(args, 'description'));
    final now = project.tagDescription(tag);
    return _text(now == null ? '#$tag has no description.' : '#$tag: $now');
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

  CallToolResult _deleteComment(Map<String, Object?> args) {
    final thread = _string(args, 'thread');
    final comment = _optString(args, 'comment');
    if (comment == null) {
      project.deleteThread(thread);
      return _text('Thread $thread deleted.');
    }
    project.deleteComment(thread, comment);
    return _text(
      project.thread(thread) == null
          ? 'Comment $comment deleted, and its thread with it (it was the last).'
          : 'Comment $comment deleted.',
    );
  }

  // --------------------------------------------------------------- boards

  /// Kanban [k] as text: its scope, its columns and, unless not [cards],
  /// their cards (setting a Kanban up answers with the counts only).
  String _kanbanText(String id, Kanban k, {bool cards = true}) {
    final b = StringBuffer('# ${project.require(id).title} [$id]\n');
    if (!k.scope.isEmpty) {
      final folder = k.scope.folder == null ? null : project.artifact(k.scope.folder!);
      b.writeln([
        'Shows:',
        if (folder != null) 'inside ${folder.title} [${folder.id}]',
        if (k.scope.tags.isNotEmpty) 'tagged ${k.scope.tags.map((t) => '#$t').join(' or ')}',
        if (k.scope.types.isNotEmpty) 'of type ${k.scope.types.join(' or ')}',
      ].join(' '));
    }
    for (final c in k.columns) {
      final tied = c.tie == null ? '' : ' tied to #${c.tie}';
      b.writeln('${cards ? '\n' : ''}## ${c.title} {${c.id}}$tied (${c.cards.length})');
      if (!cards) continue;
      for (final card in c.cards) {
        final a = project.artifact(card);
        b.writeln(a == null ? '- missing artifact $card' : '  ${_line(a)}');
      }
    }
    return b.toString();
  }

  CallToolResult _readKanban(Map<String, Object?> args) {
    final id = _string(args, 'id');
    final kanban = project.readKanban(id);
    final view = _optString(args, 'view');
    if (view == null) return _text('${_kanbanText(id, kanban)}${_viewsLine(kanban)}');
    return _text(_viewText(id, project.viewOf(kanban, view)));
  }

  String _viewsLine(Kanban k) => k.views.isEmpty
      ? ''
      : '\nviews (read_kanban with view): ${[for (final v in k.views) '${v.name} [${v.id}]${_viewSummary(v)}'].join('; ')}\n';

  String _viewSummary(KanbanView v) {
    final parts = [
      if (v.layout != KanbanLayout.board) v.layout.name,
      if (v.source != KanbanSource.board) 'every document in scope',
      v.group == null ? 'its columns' : 'by ${v.group}',
      if (v.subgroup != null) 'lanes by ${v.subgroup}',
      if (v.filter.isNotEmpty) 'filter "${v.filter}"',
      if (v.sort.isNotEmpty) 'sort ${v.sort.join(', ')}',
      if (v.hidden.isNotEmpty) 'hiding ${v.hidden.join(', ')}',
      if (v.hideEmpty) 'no empty groups',
    ];
    return ' (${parts.join('; ')})';
  }

  String _viewText(String id, KanbanView v) {
    final r = project.resolveView(id, view: v.id.isEmpty ? null : v.id);
    final b = StringBuffer('# ${project.require(id).title} [$id], view ${v.name}${v.id.isEmpty ? '' : ' [${v.id}]'}${_viewSummary(v)}\n');
    b.writeln('${r.total} document(s)');
    for (final g in r.groups) {
      b.writeln('\n## ${g.title.isEmpty ? '(none)' : g.title} (${g.cards.toSet().length})');
      for (final lane in g.lanes) {
        if (r.lanes.length > 1 || lane.key.isNotEmpty) {
          final title = r.lanes.where((l) => l.key == lane.key).firstOrNull?.title ?? lane.key;
          if (lane.cards.isEmpty) continue;
          b.writeln('### ${title.isEmpty ? '(none)' : title}');
        }
        for (final card in lane.cards) {
          final a = project.artifact(card);
          b.writeln(a == null ? '- missing artifact $card' : '  ${_line(a)}');
        }
      }
    }
    return b.toString();
  }

  CallToolResult _setKanbanView(Map<String, Object?> args) {
    final id = _string(args, 'kanban');
    final kanban = project.readKanban(id);
    final named = _optString(args, 'view');
    final existing = named == null ? null : kanban.view(named);
    if (args['delete'] == true) {
      if (existing == null) throw ProjectException('No view "$named" on this Kanban');
      project.deleteKanbanView(id, existing.id);
      return _text('Deleted view ${existing.name}.${_viewsLine(project.readKanban(id))}');
    }
    String? key(String arg) {
      final v = (args[arg] as String?)?.trim();
      if (v == null || v.isEmpty) return null;
      if (!project.viewProperties.contains(v)) {
        throw ProjectException('No property "$v" to group by: ${project.viewProperties.join(', ')}');
      }
      return v;
    }

    final v = existing ?? KanbanView(id: 'v${newId(5)}', name: _optString(args, 'name') ?? named ?? 'View');
    if (_optString(args, 'name') case final n?) v.name = n;
    if (args['layout'] is String) {
      v.layout = KanbanLayout.values.firstWhere(
        (l) => l.name == args['layout'],
        orElse: () => throw ProjectException('layout is board, table or list'),
      );
    }
    if (args['source'] is String) {
      v.source = KanbanSource.values.firstWhere(
        (l) => l.name == args['source'],
        orElse: () => throw ProjectException('source is board or scope'),
      );
    }
    if (args['filter'] is String) v.filter = (args['filter'] as String).trim();
    if (args.containsKey('group')) v.group = key('group');
    if (args.containsKey('subgroup')) v.subgroup = key('subgroup');
    if (_optStrings(args, 'sort') case final sort?) {
      v.sort
        ..clear()
        ..addAll(sort.map(KanbanSort.parse));
    }
    if (_optStrings(args, 'properties') case final props?) {
      v.properties
        ..clear()
        ..addAll(props);
    }
    if (_optStrings(args, 'hidden') case final hidden?) {
      v.hidden
        ..clear()
        ..addAll(hidden);
    }
    if (args['hide_empty'] is bool) v.hideEmpty = args['hide_empty'] as bool;
    project.saveKanbanView(id, v);
    return _text('${existing == null ? 'Added' : 'Changed'} view ${v.name} [${v.id}].\n${_viewText(id, v)}');
  }

  CallToolResult _placeOnKanban(Map<String, Object?> args) {
    final id = _string(args, 'kanban');
    final k = project.placeOnKanban(
      id,
      _string(args, 'artifact'),
      column: _optString(args, 'column'),
      index: _optInt(args, 'position'),
    );
    // Only the column it went to: read_kanban shows the rest.
    final artifact = _string(args, 'artifact');
    final column = k.columns.where((c) => c.cards.contains(artifact)).firstOrNull;
    if (column == null) return _text('Placed; read_kanban shows where.');
    final at = column.cards.indexOf(artifact);
    return _text(
      'In "${column.title}" at position $at of ${column.cards.length}: '
      '${[for (final c in column.cards.take(8)) project.artifact(c)?.title ?? c].join(' | ')}'
      '${column.cards.length > 8 ? ' | ...' : ''}',
    );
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
    return _text(_kanbanText(id, k, cards: false));
  }

  CallToolResult _setKanbanScope(Map<String, Object?> args) {
    final id = _string(args, 'kanban');
    final k = project.setKanbanScope(id, folder: _optString(args, 'folder'), tags: _oneOrMany(args, 'tag'), types: _oneOrMany(args, 'type'));
    return _text(_kanbanText(id, k, cards: false));
  }

  CallToolResult _readBoard(Map<String, Object?> args) {
    final id = _string(args, 'id');
    final board = project.readBoard(id);
    final b = StringBuffer('# ${project.require(id).title} [$id]\n');
    if (board.hide != null || board.hidden.isNotEmpty) {
      b.writeln('hides ${board.hide == null ? 'nothing now' : '"${board.hide}"'}: ${board.hidden.length} card(s) off the board');
    }
    if (board.foldAnswered) b.writeln('answered questions fold into what they shaped');
    if (board.nodes.isEmpty) b.writeln('(empty board)');
    // Only the frames, or only what one frame holds (at any depth).
    final framesOnly = args['frames_only'] == true;
    final within = _optString(args, 'frame');
    Set<String>? inside;
    if (within != null) {
      final f = board.node(within);
      if (f == null || f.type != BoardNodeType.frame) throw ProjectException('No frame "$within" on this board');
      inside = {f.id};
      void take(BoardNode frame) {
        for (final m in frame.members ?? const <String>[]) {
          if (board.node(m) case final n? when inside!.add(m) && n.type == BoardNodeType.frame) take(n);
        }
      }

      take(f);
    }
    // Only the cards of the artifacts a search finds.
    final query = _optString(args, 'query');
    final matching = query == null
        ? null
        : {for (final h in project.find(project.parseQuery(query), limit: 0).hits) h.artifact.id};
    var shown = 0;
    for (final n in board.nodes) {
      if (framesOnly && n.type != BoardNodeType.frame) continue;
      if (inside != null && !inside.contains(n.id)) continue;
      if (matching != null && !matching.contains(n.artifact)) continue;
      shown++;
      final where =
          '@(${n.x.round()}, ${n.y.round()}) ${n.w.round()}x${n.h.round()}';
      final what = switch (n.type) {
        BoardNodeType.artifact => () {
          final a = project.artifact(n.artifact ?? '');
          if (a == null) return 'missing artifact ${n.artifact}';
          return '${_line(a).substring(2)}${_cut(n, a)}';
        }(),
        BoardNodeType.shape =>
          '${n.shape == 'polygon' ? 'polygon (${n.sides} sides)' : n.shape ?? 'rect'}${n.dash == null || n.dash == 'solid' ? '' : ', ${n.dash}'} "${n.text ?? ''}"'
              '${_overflow(n)}',
        BoardNodeType.frame =>
          '"${n.text ?? ''}" ${(n.members ?? const []).isEmpty ? '(empty)' : 'holding ${n.members!.join(', ')}'}',
        _ => '"${n.text ?? ''}"',
      };
      final pins = project
          .threadsFor(id)
          .where((t) => t.pin?.node == n.id)
          .length;
      b.writeln(
        '- ${n.id} ${n.type.name} $where: $what'
        '${n.color == null ? '' : ' colour ${n.color}'}'
        '${n.stroke == null ? '' : ' stroke ${n.stroke}'}'
        '${n.strokeWidth == null ? '' : ' strokeWidth ${n.strokeWidth}'}'
        '${n.fontSize == null ? '' : ' fontSize ${n.fontSize}'}'
        '${n.group == null ? '' : ' group ${n.group}'}'
        '${pins == 0 ? '' : ' ($pins comment thread${pins == 1 ? '' : 's'})'}'
        '${matching == null ? '' : switch (board.frameOf(n.id)) {
                null => ' (in no frame)',
                final f => ' in frame ${f.id} "${f.text ?? ''}"',
              }}',
      );
    }
    if (matching != null) {
      b.writeln(shown == 0 ? 'No card here matches "$query".' : '$shown card(s) match "$query".');
      return _text(b.toString());
    }
    final loose = [
      for (final t in project.threadsFor(id))
        if (t.pin case BoardPin(:final x?, :final y?)) 'thread ${t.id} @(${x.round()}, ${y.round()})',
    ];
    if (loose.isNotEmpty) b.writeln('\nComments pinned to points: ${loose.join(', ')}');
    if (board.edges.isNotEmpty) {
      b.writeln('\nConnectors${board.edgeStyle == BoardEdge.curved ? '' : ' (${board.edgeStyle} unless said)'}:');
    }
    for (final e in board.edges) {
      if (framesOnly) break;
      if (inside != null && !inside.contains(e.from) && !inside.contains(e.to)) continue;
      b.writeln(
        '- ${e.id}: ${e.isLine ? 'line ' : ''}${_end(e.from, e.fromAt)} -> ${_end(e.to, e.toAt)}'
        '${e.label == null ? '' : ' "${e.label}"'}'
        '${e.heads == null ? '' : ' heads ${e.heads}'}'
        '${e.dash == null ? '' : ' ${e.dash}'}'
        '${e.width == null ? '' : ' width ${e.width}'}'
        '${e.relation == null ? '' : ' (relation ${e.relation})'}'
        '${e.color == null ? '' : ' colour ${e.color}'}'
        '${e.style == null ? '' : ' ${e.style}'}'
        '${e.group == null ? '' : ' group ${e.group}'}'
        '${e.points.isEmpty ? '' : ' through ${e.points.map((p) => '(${p.$1.round()}, ${p.$2.round()})').join(' ')}'}',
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
            BoardNodeType.frame => (800.0, 600.0),
          };
          // A document card is sized to its text, unless told: as tall as
          // it needs, or wider for a long one.
          final doc = switch (project.artifact(s['artifact'] as String? ?? '')) {
            final a? when a.kind == ArtifactKind.document => a,
            _ => null,
          };
          // Fitted, but a long document (a glossary) stays a card: 640
          // wide and 900 tall at most; fit in update_board_nodes shows all.
          final kanban = project.artifact(s['artifact'] as String? ?? '')?.kind == ArtifactKind.kanban;
          final kanbanView = !kanban || s['kanban_view'] is! String
              ? null
              : project.viewOf(project.readKanban(s['artifact'] as String), s['kanban_view'] as String).id;
          final counts = kanban && s['counts'] == true;
          final fitted = s['w'] != null
              ? null
              // A Kanban card shows all its columns, at board scale.
              : kanban
              ? project.kanbanCardSize(s['artifact'] as String, view: kanbanView, counts: counts)
              // A document card shows its whole text, up to 640x900.
              : doc == null
              ? null
              : defaultCardSize(doc);
          return BoardNode(
            id: '',
            type: type,
            artifact: s['artifact'] as String?,
            text: s['text'] as String?,
            shape: type == BoardNodeType.shape
                ? (s['shape'] as String? ?? 'rect')
                : null,
            sides: (s['sides'] as num?)?.toInt(),
            color: s['color'] as String?,
            stroke: s['stroke'] as String?,
            fontSize: (s['fontSize'] as num?)?.toDouble(),
            strokeWidth: (s['strokeWidth'] as num?)?.toDouble(),
            dash: s['dash'] as String?,
            compact: counts,
            kanbanView: kanbanView == null || kanbanView.isEmpty ? null : kanbanView,
            group: s['group'] is String && (s['group'] as String).trim().isNotEmpty
                ? (s['group'] as String).trim()
                : null,
            x: (s['x'] as num?)?.toDouble() ?? double.nan,
            y: (s['y'] as num?)?.toDouble() ?? double.nan,
            w: (s['w'] as num?)?.toDouble() ?? fitted?.$1 ?? w,
            h: (s['h'] as num?)?.toDouble() ??
                fitted?.$2 ??
                (doc == null ? h : estimateCardHeight(doc, width: (s['w'] as num).toDouble(), max: documentCardMaxHeight)),
          );
        }(),
    ];
    final board = _string(args, 'board');
    // A node going into a frame without a place starts aside (on the
    // frame, it would join a subframe there and stretch it), then goes
    // under what the frame holds.
    final existing = project.readBoard(board);
    for (var i = 0; i < nodes.length; i++) {
      final s = specs[i].cast<String, Object?>();
      if (existing.node(s['frame'] as String? ?? '') != null && (s['x'] == null || s['y'] == null)) {
        nodes[i]
          ..x = double.nan
          ..y = double.nan;
      }
    }
    final placed = project.placeOnBoard(board, nodes);
    // Nodes given a frame go in it: those placed where they were put, the
    // others together under what it holds.
    Set<String> fill0(int i) => specs[i]['fill'] == true ? {placed[i].id} : const {};
    final below = <String, List<String>>{};
    for (var i = 0; i < placed.length; i++) {
      final s = specs[i].cast<String, Object?>();
      final frame = s['frame'] as String?;
      if (frame == null || frame.isEmpty) continue;
      if (s['x'] == null || s['y'] == null) {
        (below[frame] ??= []).add(placed[i].id);
      } else {
        project.addToFrame(board, frame, [placed[i].id], fill: fill0(i));
      }
    }
    final fill = {
      for (var i = 0; i < placed.length; i++)
        if (specs[i]['fill'] == true && specs[i]['frame'] is String) placed[i].id,
    };
    for (final MapEntry(key: frame, value: ids) in below.entries) {
      project.addToFrame(board, frame, ids, below: true, rowWidth: existing.node(frame)?.w, fill: fill);
    }
    // Where they ended up, frames having moved them.
    final after = project.readBoard(board);
    String where(BoardNode n) {
      final f = after.frameOf(n.id);
      return '${n.id} @(${n.x.round()}, ${n.y.round()}) ${n.w.round()}x${n.h.round()}${f == null ? '' : ' in ${f.id}'}';
    }

    return _text('Placed: ${[for (final p in placed) ?after.node(p.id)].map(where).join(', ')}');
  }

  CallToolResult _connect(Map<String, Object?> args) {
    final board = _string(args, 'board');
    final specs = [
      if (args['from'] != null || args['to'] != null || args['from_at'] != null || args['to_at'] != null) args,
      for (final c in (args['connections'] as List? ?? const []).cast<Map>())
        c.cast<String, Object?>(),
    ];
    if (specs.isEmpty) {
      throw ProjectException('Give from and to, or connections');
    }
    final lines = [
      for (final c in specs)
        () {
          if (c['line'] == true) {
            BoardPoint? point(Object? v) => v is List && v.length == 2 && v[0] is num && v[1] is num
                ? ((v[0] as num).toDouble(), (v[1] as num).toDouble())
                : null;
            final e = project.drawLine(
              board,
              from: _optString(c, 'from'),
              fromAt: point(c['from_at']),
              to: _optString(c, 'to'),
              toAt: point(c['to_at']),
              heads: _optString(c, 'heads') ?? 'end',
              label: _optString(c, 'label'),
            );
            return 'Line ${e.id} ${_end(e.from, e.fromAt)} -> ${_end(e.to, e.toAt)}';
          }
          final e = project.connectOnBoard(
            board,
            _string(c, 'from'),
            _string(c, 'to'),
            label: _optString(c, 'label'),
            relationType: _optString(c, 'relation_type'),
            asRelation: c['as_relation'] != false,
          );
          return 'Connector ${e.id} ${e.from} -> ${e.to}'
              '${e.relation == null ? '' : ' (relation ${e.relation})'}';
        }(),
    ];
    return _text(lines.join('\n'));
  }

  CallToolResult _drawRelations(Map<String, Object?> args) {
    final types = _optStrings(args, 'types')?.toSet();
    final r = project.drawRelations(_string(args, 'board'), types: types);
    return _text('Tied ${r.tied} existing connector(s) to their relation and drew ${r.added} new one(s).');
  }

  CallToolResult _frame(Map<String, Object?> args) {
    final f = project.frameNodes(
      _string(args, 'board'),
      _optStrings(args, 'nodes') ?? const [],
      title: _optString(args, 'title'),
      color: _optString(args, 'color'),
    );
    return _text('Frame ${f.id} @(${f.x.round()}, ${f.y.round()}) ${f.w.round()}x${f.h.round()}');
  }

  CallToolResult _arrange(Map<String, Object?> args) {
    final ids = _optStrings(args, 'nodes') ?? const [];
    project.arrangeNodes(
      _string(args, 'board'),
      ids,
      columns: (args['columns'] as num?)?.toInt(),
      gap: (args['gap'] as num?)?.toDouble() ?? 40,
      keepOrder: _optString(args, 'order') == 'given',
    );
    return _text('Arranged ${ids.length} node(s). read_board shows where they are now.');
  }

  CallToolResult _arrangeTree(Map<String, Object?> args) {
    final direction = _optString(args, 'direction') ?? 'right';
    if (direction != 'right' && direction != 'down') {
      throw ProjectException('direction is right or down, not "$direction"');
    }
    final laid = project.arrangeTree(
      _string(args, 'board'),
      _string(args, 'root'),
      ids: _optStrings(args, 'nodes'),
      down: direction == 'down',
      gap: (args['gap'] as num?)?.toDouble() ?? 40,
    );
    return _text(
      laid.length == 1
          ? 'Nothing is connected to ${laid.single.id} there: no tree to lay out.'
          : 'Laid out ${laid.length} node(s) as a tree from ${laid.first.id}. '
                'view_board shows it; tidy_board settles any overlap with the rest.',
    );
  }

  CallToolResult _tidy(Map<String, Object?> args) {
    final moved = project.tidyBoard(_string(args, 'board'), gap: (args['gap'] as num?)?.toDouble() ?? 40);
    return _text(moved == 0 ? 'Nothing overlapped.' : 'Moved $moved node(s).');
  }

  CallToolResult _scale(Map<String, Object?> args) {
    final boardId = _string(args, 'board');
    final board = project.readBoard(boardId);
    final ids = _optStrings(args, 'ids') ?? [for (final n in board.nodes) if (board.frameOf(n.id) == null) n.id];
    final factor = (args['factor'] as num?)?.toDouble() ?? (throw ProjectException('factor is required'));
    final n = project.scaleNodes(boardId, ids, factor);
    return _text(n == 0 ? 'Nothing to scale.' : 'Scaled $n node(s) by $factor.');
  }

  CallToolResult _boardOptions(Map<String, Object?> args) {
    final board = _string(args, 'board');
    final out = <String>[];
    if (args.containsKey('hide')) {
      final hide = (args['hide'] as String?)?.trim();
      final n = project.setBoardHide(board, hide);
      out.add(
        '${hide == null || hide.isEmpty ? 'Hides nothing' : 'Hides the cards of "$hide"'}: '
        '${n.hidden} card(s) left the board, ${n.shown} came back.',
      );
    }
    if (args['fold_answered'] is bool) {
      final fold = args['fold_answered'] as bool;
      final n = project.foldAnswered(board, fold);
      out.add(
        fold ? 'Answered questions fold into what they shaped: $n card(s) left the board.' : 'Answered questions show as cards: $n came back.',
      );
    }
    return _text(out.isEmpty ? 'Nothing to change: give hide or fold_answered.' : out.join('\n'));
  }

  CallToolResult _arrangeByLinks(Map<String, Object?> args) {
    final boardId = _string(args, 'board'), frameId = args['frame'] as String?;
    final moved = project.arrangeByLinks(
      boardId,
      frameId: frameId,
      gap: (args['gap'] as num?)?.toDouble() ?? 40,
    );
    final b = StringBuffer(moved == 0 ? 'Already arranged: nothing moved.' : 'Moved $moved node(s).');
    // It orders by the connectors on the board: say so when there are none,
    // because relations not yet drawn don't count.
    final board = project.readBoard(boardId);
    final scope = frameId == null
        ? null
        : {
            for (final n in board.nodes)
              if (board.framesOf(n).any((f) => f.id == frameId)) n.id,
          };
    final linked = board.edges.any((e) => scope == null || scope.contains(e.from) || scope.contains(e.to));
    if (!linked) {
      b.write(
        '\nNo connectors ${scope == null ? 'on this board' : 'touch this frame'}, so the order is by position only: '
        'draw_relations draws the relations among its cards, then arrange again.',
      );
    }
    return _text(b.toString());
  }

  CallToolResult _tagArtifacts(Map<String, Object?> args) {
    final ids = _optStrings(args, 'ids') ?? const [];
    final n = project.tagArtifacts(
      ids,
      add: _optStrings(args, 'add') ?? const [],
      remove: _optStrings(args, 'remove') ?? const [],
      first: args['first'] == true,
    );
    return _text('Changed the tags of $n of ${ids.length} artifact(s).');
  }

  /// A connector's end as read_board lists it: a node id, or a free point.
  static String _end(String node, BoardPoint? at) =>
      node.isNotEmpty || at == null ? node : '(${at.$1.round()}, ${at.$2.round()})';

  CallToolResult _updateNodes(Map<String, Object?> args) {
    final board = _string(args, 'board');
    final nodes = [
      for (final n in (args['nodes'] as List? ?? const []).cast<Map>())
        n.cast<String, Object?>(),
    ];
    final prior = project.readBoard(board);
    final before = {for (final n in prior.nodes) n.id: prior.frameOf(n.id)?.id};
    project.updateBoardNodes(board, nodes);
    // Moves can carry nodes into or out of frames: say so.
    final after = project.readBoard(board);
    final changes = <String>[
      for (final MapEntry(key: id, value: was) in before.entries)
        if (after.node(id) != null && after.frameOf(id)?.id != was)
          after.frameOf(id) == null
              ? '$id left frame $was'
              : '$id is now in frame ${after.frameOf(id)!.id} "${after.frameOf(id)!.text ?? ''}"'
                    '${was == null ? '' : ' (was in $was)'}',
    ];
    final moved = changes.isEmpty ? '' : '\n${changes.join('\n')}';
    final framed = [
      for (final n in nodes)
        if (n['to_frame'] == true) n['id'] as String,
    ];
    if (framed.isNotEmpty) {
      final frames = project.shapesToFrames(board, framed);
      return _text(
        'Updated ${nodes.length} node(s); now frames: '
        '${frames.map((f) => '${f.id} "${f.text ?? ''}"').join(', ')}.$moved',
      );
    }
    return _text('Updated ${nodes.length} node(s).$moved');
  }

  CallToolResult _copyOnBoard(Map<String, Object?> args) {
    final added = project.copyOnBoard(
      _string(args, 'board'),
      _optStrings(args, 'nodes') ?? const [],
      toBoard: _optString(args, 'to_board'),
      x: (args['x'] as num?)?.toDouble(),
      y: (args['y'] as num?)?.toDouble(),
    );
    return _text(
      'Copied: ${added.nodes.map((n) => '${n.id} @(${n.x.round()}, ${n.y.round()})').join(', ')}'
      '${added.edges.isEmpty ? '' : '; connectors ${added.edges.map((e) => e.id).join(', ')}'}.',
    );
  }

  CallToolResult _updateEdges(Map<String, Object?> args) {
    final board = _string(args, 'board');
    final notes = <String>[];
    for (final e in (args['edges'] as List? ?? const []).cast<Map>()) {
      final id = e['id'] as String?;
      if (id == null) continue;
      if (e['drawing'] == true) {
        project.connectorToLine(board, id);
        notes.add('$id is now a drawn line');
      } else if (e['relation_type'] is String) {
        final made = project.lineToRelation(board, id, type: e['relation_type'] as String);
        notes.add('$id now stands for relation ${made.relation}');
      }
    }
    final edges = [
      for (final e in (args['edges'] as List? ?? const []).cast<Map>())
        {
          for (final MapEntry(:key, :value) in e.cast<String, Object?>().entries)
            if (key != 'drawing' && key != 'relation_type')
              (switch (key) { 'from_at' => 'fromAt', 'to_at' => 'toAt', _ => key }): value,
        },
    ];
    project.updateBoardEdges(board, edges, edgeStyle: _optString(args, 'edge_style'));
    return _text('Updated ${edges.length} connector(s).${notes.isEmpty ? '' : ' ${notes.join('; ')}.'}');
  }

  CallToolResult _viewBoard(Map<String, Object?> args) {
    final board = _string(args, 'board');
    Box? region;
    if (args['x'] is num && args['y'] is num && args['w'] is num && args['h'] is num) {
      final x = (args['x'] as num).toDouble(), y = (args['y'] as num).toDouble();
      region = (left: x, top: y, right: x + (args['w'] as num).toDouble(), bottom: y + (args['h'] as num).toDouble());
    }
    final shot = renderBoardSnapshot(
      project,
      board,
      around: _optStrings(args, 'around'),
      region: region,
      width: args['width'] is int ? args['width'] as int : 1400,
      ids: args['ids'] != false,
    );
    return CallToolResult(
      content: [
        ImageContent(data: base64Encode(shot.png), mimeType: 'image/png'),
        TextContent(
          text:
              'Board units x ${shot.left.round()} to ${shot.right.round()}, y ${shot.top.round()} to '
              '${shot.bottom.round()}, at ${shot.scale.toStringAsFixed(3)} px per unit; grid lines every '
              '${shot.gridStep.round()} units.'
              '${shot.scale < overviewScale ? ' An overview: too far out to read cards, so they are blocks of their '
                  'colour and each frame says what it holds. Look at the arrangement, balance, gaps and connectors; '
                  'view_board with around: [a frame id] reads one frame.' : ''}',
        ),
      ],
    );
  }

  CallToolResult _removeFromBoard(Map<String, Object?> args) {
    final id = _string(args, 'board');
    final board = project.readBoard(id);
    final of = {...?_optStrings(args, 'connectors_of')};
    final type = _optString(args, 'relation_type');
    final edges = [
      for (final e in board.edges)
        if (of.contains(e.from) ||
            of.contains(e.to) ||
            (type != null && e.relation != null && project.relation(e.relation!)?.type == type))
          e.id,
    ];
    final ids = {...?_optStrings(args, 'ids'), ...edges};
    if (ids.isEmpty) return _text('Nothing to remove.');
    project.removeFromBoard(id, ids.toList(), closeGaps: args['close_gaps'] != false);
    return _text('Removed ${ids.length}: ${ids.join(', ')}');
  }

  // ------------------------------------------------------------ rendering

  String _line(Artifact a) {
    final extra = [
      if (a.kind != ArtifactKind.document) a.kind.name,
      ?a.url,
      if (a.type != null) a.status == null ? a.type! : '${a.type}: ${a.status}',
      if (a.tags.isNotEmpty) a.tags.map((t) => '#$t').join(' '),
      for (final e in a.fields.entries) '${e.key} ${e.value is List ? (e.value as List).join('+') : e.value}',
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

  /// The lines (1-based, inclusive) of the section headed [heading] in
  /// [a]: from its heading to the line before the next heading of the
  /// same or a higher level.
  /// Most lines a read returns unless given a limit.
  static const _readCap = 2000;

  /// The lines (from 1) of the first section of [a] headed [heading], and
  /// where the others with that heading start.
  (int, int, List<int>) _sectionLines(Artifact a, String heading) {
    final lines = a.body.split('\n');
    final want = heading.trim().replaceFirst(RegExp(r'^#+\s*'), '').toLowerCase();
    int level(String l) => RegExp(r'^(#{1,6})\s').firstMatch(l)?[1]!.length ?? 0;
    (int, int)? first;
    final others = <int>[];
    for (var i = 0; i < lines.length; i++) {
      final n = level(lines[i]);
      if (n == 0) continue;
      final title = stripAnchor(lines[i]).replaceFirst(RegExp(r'^#+\s*'), '').trim().toLowerCase();
      if (title != want) continue;
      if (first != null) {
        others.add(i + 1);
        continue;
      }
      var end = lines.length;
      for (var j = i + 1; j < lines.length; j++) {
        final m = level(lines[j]);
        if (m > 0 && m <= n) {
          end = j;
          break;
        }
      }
      first = (i + 1, end);
    }
    if (first == null) throw ProjectException('No heading "$heading" in "${a.title}" (outline: true lists them)');
    return (first.$1, first.$2, others);
  }

  String _header(Artifact a, {bool full = false}) {
    final b = StringBuffer()
      ..writeln('# ${a.title}')
      ..writeln(
        'id: ${a.id} | kind: ${a.kind.name}'
        '${a.type == null ? '' : ' | type: ${a.type}'}'
        '${a.status == null ? '' : ' | status: ${a.status}'}'
        '${a.tags.isEmpty ? '' : ' | tags: ${a.tags.join(', ')}'}',
      );
    if (_nextMoves(a) case final next when next.isNotEmpty) b.writeln(next);
    for (final e in a.fields.entries) {
      final f = project.schema.fieldOfDoc(a, e.key);
      b.writeln('${f?.name ?? e.key}: ${e.value is List ? (e.value as List).join(', ') : e.value}${f == null ? ' (left over: no field of its own or of its template has it; set_fields {"${e.key}": null} removes it)' : ''}');
    }
    final own = [for (final f in a.ownFields) if (project.schema.perType[a.type]?[f.key] == null) f];
    if (own.isNotEmpty) {
      b.writeln(
        'fields of its own: ${[for (final f in own) '${f.key} (${f.kind.name}${f.options.isEmpty ? '' : ': ${f.options.map((o) => o.value).join(', ')}'})'].join('; ')}',
      );
    }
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
    if (full) {
      b.writeln('created: ${a.created.split('.').first} | updated: ${a.updated} (if_updated for edit_body)');
      final out = <String>{};
      for (final link in extractLinks(a.body)) {
        final t = project.artifact(link.target);
        final anchor = link.anchor == null ? '' : '#^${link.anchor}';
        final missingBlock = t != null && link.anchor != null && MarkdownDoc(t.body).blockByAnchor(link.anchor!) == null;
        out.add(
          t == null
              ? '  [[${link.target}$anchor]] BROKEN: no such artifact'
              : '  ${link.embed ? 'embeds' : 'links'} "${t.title}" [${t.id}$anchor]'
                    '${missingBlock ? ' BROKEN: no such block' : ''}',
        );
      }
      if (out.isNotEmpty) b.writeln('links in the text:\n${out.join('\n')}');
      final shown = project.shownOn(a.id);
      if (shown.isNotEmpty) {
        // On a whiteboard, the card's node id and frame, to act on it.
        String where(({Artifact view, String? column}) s) {
          if (s.column != null) return '${s.view.title} [${s.view.id}] in "${s.column}"';
          if (s.view.kind != ArtifactKind.board) return '${s.view.title} [${s.view.id}]';
          final board = project.readBoard(s.view.id);
          final nodes = [
            for (final n in board.nodes)
              if (n.artifact == a.id)
                'node ${n.id}${switch (board.frameOf(n.id)) {
                  null => '',
                  final f => ' in frame ${f.id} "${f.text ?? ''}"',
                }}',
          ];
          return '${s.view.title} [${s.view.id}] as ${nodes.join(', ')}';
        }
        b.writeln('shown on: ${shown.map(where).join('; ')}');
      }
    }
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

Map<String, Object?> _optMap(Map<String, Object?> args, String key) => switch (args[key]) {
  null => const {},
  final Map m => m.cast<String, Object?>(),
  _ => throw _ArgumentError('$key must be an object'),
};

/// [key] (one value, or a list) and [key]s (a list), together.
List<String> _oneOrMany(Map<String, Object?> args, String key) => [
  for (final v in [args[key], args['${key}s']])
    if (v is String && v.isNotEmpty)
      v
    else if (v is List)
      for (final x in v)
        if (x is String && x.isNotEmpty) x,
];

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

