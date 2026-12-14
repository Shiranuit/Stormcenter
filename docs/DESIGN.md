# Stormcenter — design

A local tool for brainstorming that doesn't flatten thinking. Ideas branch, link to each other, get parked, get promoted into their own pages, and get laid out on whiteboards. A local Claude Code agent works on the same data as the user.

## Why

When you brainstorm in flat markdown files, every new question becomes a buried bullet. The same topic ends up split across several files with no link between them, and "let's come back to this" disappears. The unit of thought is the **idea**, not the file. Files, a tree, whiteboards and chat are all views of the same set of ideas and the links between them.

## Principles

- **Plain files are the source of truth.** One folder per project, readable and diffable without the app. Claude Code can still `grep` it.
- **The app is a viewer.** The Flutter app and the MCP server both read and write the folder through `stormcenter_core`. The app watches the folder and redraws when an agent changes something, so no running app is needed for the agent to work.
- **Ids, not paths.** Everything refers to everything else by id, so renaming or moving a file never breaks a link.
- **Single user for now.** Writes are atomic (temp file then rename) and there's no sync or CRDT layer.
- **The LLM works on text and images.** Video, audio and PDF are for display only.

## Repository layout

```
lib/                            Flutter app (Linux desktop)
  state/workspace.dart          open project, selection, history, undo, live reload
  agent/agent_service.dart      Claude Code runs (chat and @claude comments)
  ui/                           tree, documents, whiteboard, side panel, media
  dev/driver.dart               scripted UI driver for headless screenshots
packages/stormcenter_core/       pure Dart: model, file format, operations, undo journal
  bin/stormcenter_import.dart    markdown importer CLI
  bin/stormcenter_mcp.dart       stdio MCP server CLI
tool/install.sh                 release build + per-user install
docs/DESIGN.md                  this file
```

## Project folder format

```
my-project/
  project.yaml                          name, format version
  tags.json                             colours and descriptions of tags (optional)
  templates/<key>.md                    one per kind of document: its fields, rules, starting values and text
  items/<slug>--<id>.md                 one file per artifact (every kind, folders included)
  files/<id>.<ext>                      payload of image / pdf / video / audio / file artifacts
  boards/<id>.board.json                payload of whiteboard artifacts
  boards/<id>.kanban.json               payload of Kanban artifacts
  relations/<id>.json                   one file per typed relation
  comments/<id>.json                    one file per comment thread
  .stormcenter/trash/                    deleted artifacts and their files (recoverable)
  .stormcenter/mcp.json                  MCP config the app hands to Claude Code
  .stormcenter/agent/                    chat history and per-run logs (stream-json)
```

Each relation and each comment thread gets its own file, so the app and an agent writing at the same moment don't overwrite each other's changes.

The app used to be called Brainstorm, and older projects keep their private folder in `.brainstorm/`. Opening such a project renames it to `.stormcenter/`, unless a `.stormcenter/` already exists. Likewise the app reads the old `brainstorm/settings.json` until it saves its own.

### Artifacts

Every artifact, whatever its kind, is a markdown file with YAML frontmatter. For media and boards the markdown body is the description or notes the LLM reads, and the payload lives next to it.

```markdown
---
id: "k3m9x2ab"
title: "Culture regions"
kind: document        # folder | document | board | kanban | web | image | pdf | video | audio | file
parent: "a1b2c3d4"    # the folder holding it, null for top level
order: 3.0            # sort key among siblings (fractional, so inserting never renumbers)
tags: ["cultures"]
type: "question"      # the key of its template; absent for a plain note
status: "open"        # one of the type's statuses
fields: {"priority":"P1","areas":["combat","ui"]}   # JSON, keys from its template's fields
file: "files/k3m9x2ab.png"   # only for media kinds
url: "https://example.com"     # only for web pages
created: "2026-12-10T12:00:00.000Z"
updated: "2026-12-10T12:00:00.000Z"
---
Markdown body…
```

The file name `<slug>--<id>.md` is just for readability. The frontmatter `id` is what counts, and the slug is refreshed when the title changes.

**Folders** (`kind: folder`) are the only containers: `parent` is a folder or null, and `Project` refuses anything else. Folders nest, and a folder's body is an optional description. Documents never contain documents; they relate through links and relations. New things go, unless you pick otherwise, into the folder you are looking at, else the folder holding what you are looking at (`Project.folderOf`), else the top level.

**Templates** say what a document is, where it stands, and what else the project tracks about it. A template is a kind of document: a document's `type` is the key of its template, one markdown file in `templates/` (keys are lowercase words joined by `-`). There are no types apart from templates. The template holds:

- its name, description, `icon` and `color` (they mark its documents in the tree and on cards);
- its **fields**, each with a kind: `text`, `number`, `date` (`YYYY-MM-DD`), `choice`, `choices`, `checkbox` or `link` (an artifact id). Choice fields list options (value, label, colour, description, `strike`: titles struck through) and can be `open` to new values; `onCards` shows a field on cards. **The status is the field `status`**, a choice whose options are the statuses in order; a document keeps it as the top-level `status` key, not in `fields`. The same key in several templates is one field for Kanban views, filters and search (`ProjectSchema.fields` merges them: the first definition, options unioned), so `defineTemplate` refuses a key whose kind differs from another template's;
- its **rules**, each on one field, at most one of a kind per field, checked on every write (`Project.setFields`, `createArtifact`, `updateArtifact`):
  - `moves` on a choice field: the moves allowed between its values (`from`, absent for any; `to`; `label`; `requires: "answer"`, the only requirement so far). Without it any move is allowed. On the status it is the template's workflow. A value further on is reached in one change through the values between (`TypeDef.pathTo` / `FieldDef.pathTo`: the shortest chain whose requirements are met; if every chain has an unmet one, the error names it), so proposal → favoured → decided lets a proposal be decided at once. Menus list the direct moves, then the further values ("Decide (via Favoured)", `reachableFrom`); MCP replies say "further in one go". A first value of another field, or none, is always allowed.
  - `range` on a number field: `min`, `max`, `whole`.
  - `needed`: the statuses (`when`) a document can't be in with the field empty. `setFields` refuses moving into one with the field empty, or clearing it there, and `createArtifact` refuses making a document straight into one (never where the template starts, so New <template> always works);
- `values`: what new documents start with (`status` among them: where they start, else the first status), and `tags`;
- the body: the text new documents start with, usually the `##` sections every such document should have.

```markdown
---
name: "Lore page"
description: "A page of the world's history."
icon: "book"
tags: ["lore"]
fields:
  status:
    kind: choice
    options:
      - value: draft
      - value: final
        description: Canon
  priority:
    kind: choice
    onCards: true
    options: [{value: P1, color: "#d9534f", description: This milestone}, {value: P2}]
values:
  status: draft
rules:
  - rule: moves
    field: status
    moves: [{from: [draft], to: final, label: Publish}]
---
## What happened

_In a paragraph._
```

`ProjectSchema.fromTemplates` derives from the templates what the rest of the code reads: a `TypeDef` per template (statuses from its status field, `initial` from its starting status, transitions from the status's moves rule) and each template's effective `FieldDef`s with its rules folded in (`perType`, `fieldOf(type, key)`). Changing a document's template starts its status over.

**Fields of a document's own.** Any document, plain or of a template, can have fields of its own beside its template's: `ownFields` in its frontmatter (JSON, by key, like a template's fields), its values in `fields` as usual. They take no rules: rules are a template's. A key its template has is the template's field (`Project` refuses it as its own); the same key elsewhere, in a template or another document, is the same field, so its kind must match, and `ProjectSchema.fields` merges them too (with no template in `types`), for Kanban views, filters and search. `ProjectSchema.fieldsOf(a)` gives a document's fields, its template's first; `check(..., own:)` checks a value against them. `setFields(ownFields: {key: def or null})` adds, changes or removes them (removing one removes its value) and `createArtifact(ownFields:)` starts a document with them; the schema is rebuilt when they change. A plain document has no status.

- Two templates are built in, written to `templates/` for a project that has none: `question` (`open` → `leaning` → `answered`; `answered` requires an answer: an `## Answer` section with text in the body, or a document linked `shapes`; it can be reopened) and `idea` (`proposal`, `favoured`, `decided`, `parked`, `dropped`, title struck through; any move).
- `defineTemplate` checks the whole template: reserved keys (`title`, `tags`, `type` and the other frontmatter keys; `status` only as a choice with options), options for a choice, no duplicate values, kinds matching other templates, rules that suit their field, one per kind and field, and the starting values against the fields. `renameTemplate` retypes its documents; `removeTemplate` leaves them with a type that no longer exists. `defineType`, `defineField` and `removeField` remain as conveniences over templates. Template edits are journalled and undoable; `templates/` is watched and in the agent's undo snapshot. Removing a field leaves documents' values in place, unshown.
- **Conversion on open.** A project from before (with `fields.json`, no `templates/`, or a template in the old shape: `type:`, `default:`, field values in `fields`) is converted when opened, not as an undo step: the old files are copied to `.stormcenter/before-templates-<time>/`, each type becomes a template with its statuses, moves and the fields that applied to it, field rules become rules, and a template whose key is its type's merges into it (its text, tags and values). Other templates become templates of their own, copies of their type's with their text, tags and values (the old `default` flag goes). `fields.json` is removed.
- Search filters by any of them: `type:question`, `status:open`, `priority:P1` (for `choices`, any of the values).

- `createArtifact(type:)` fills in whatever isn't given from the template: status, tags, field values (given ones win) and the body (a given body replaces it); `blank: true` takes nothing but the status.
- `applyTemplate(id, key)` brings an existing document in line without changing or removing anything: the template as its type if it has none, its tags, the field values it leaves unset, and the template's `##` sections it lacks (matched by heading, case ignored), appended with the template's text under them. It returns what it added; nothing to add writes nothing. Documents don't remember their text's origin: changing a template's text leaves them as they are until it is applied again.
- An empty `## Answer` section, as a question template leaves it, isn't an answer: marking the question answered still needs text under it or an answering document.

**Questions** are documents of type `question`. Asked from a document, a question is created in that document's folder and linked to it with a `questions` relation (question → document), so the document's Links panel shows its open questions and the Questions list shows what each one is about. The Questions list puts questions with no answer at all before those with a leaning. Parked ideas are ideas with status `parked`, linked `related` to where they came from.

**Tags** are free labels, without `#`, spaces turned into `-`. Anything with a fixed set of values belongs in a field instead. Each tag has a colour: the one chosen in `tags.json`, else one picked from a fixed palette by hashing its name, so it never changes on its own:

```json
{"version": 1, "colors": {"combat": "#d9534f"}}
```

A tag can have a **description** (`"descriptions": {"combat": "Fights and weapons"}` in `tags.json`), shown when hovering the tag anywhere and under it in the Tags tab, and edited from the tag's menu or with the agent's `describe_tag`. Renaming a tag moves its description.

Tags can be listed under **groups** (`"groups": [{"name": "World", "color": "#2e9a5c", "tags": ["biomes", "water"]}]` in `tags.json`, in order): headings only, which change nothing about the tags, so filters, searches and Kanban columns ignore them. A group's optional colour is that of its tags without a colour of their own (`tagColor`: the tag's, else its group's, else the hashed one). Every list of tags to pick from goes by group (`Project.tagSections`): the Tag picker, a Kanban's *Only this tag*, filter values (`queryValues` gives the group as each tag's detail) and search suggestions. A tag is in one group at most (`Project.groupTags` moves it; `ungroupTags`, `updateTagGroup` (rename, reorder) and `removeTagGroup`, whose tags stay ungrouped). A tag renamed keeps its group, unless it merges into a tag that has one. A group may name a tag nothing carries yet; lists show only tags in use. No migration: a file without `groups` has none, but an older build that rewrites `tags.json` drops them.

Colour changes, descriptions, groups and tag renames are journalled like any other write (undoable), `tags.json` is watched like the data folders, and the agent's undo snapshot includes it.

### Blocks and anchors

A body is split into blocks: headings, paragraphs, list items (with their nested lines), quotes, tables, code fences and embeds. A block that something points to (a relation, a comment, a link) gets a stable anchor at the end of its last line, in the Obsidian style:

```markdown
## Beacons: landmarks visible from 10 km ^b7k2q9
- **Beacon fires lighting in sequence**, visible at 10 km. ^x81mfa
```

Anchors are added only when needed, so most blocks never have one. A heading's **section** runs from the heading to the next heading of the same or higher level.

### Links and embeds

- `[[id]]`, `[[id|label]]` and `[[id#^anchor|label]]` are inline links. They're indexed as backlinks.
- A line that contains only `![[id|Title]]` is an embed (transclusion): the app renders the embedded artifact inline, and `read_artifact` can expand it.

### Promotion

Promoting a block or heading section:
1. creates a new document in the source's folder, right after it (the title comes from the heading, the body is the section with its heading levels shifted up),
2. replaces the section in the source with `![[newId|Title]]`,
3. retargets every relation or comment thread that pointed at an anchor inside the moved text.

Read with embeds expanded, the source looks the same as before. A promoted **list item** leaves a link (`- [[newId|Title]]`) instead of an embed, so the list stays a list, and `asLink` leaves a link for any block (for dragging a block out on a whiteboard). A short one-line block is all title, so its new document starts with an empty body.

### Importing flat markdown

`stormcenter_import` turns each file into a folder titled by its `#` heading, holding a root document of the same title. Every `##` and `###` section becomes a document in that folder, in reading order, with section numbering dropped, and the document it came from keeps an embed where the section was. Read with `expand_embeds`, the root gives back the original document.

Sections titled "…favourites" are lists of picks from the rest of the brainstorm. Each pick's bold subject is matched to the block that discusses it (an exact match first, then a word-overlap heuristic that favours bold lead-ins) and linked with a `highlights` relation. The heuristic can pick the wrong block, so review these links in the UI.

### Relations

`relations/<id>.json`:

```json
{ "id": "r9...", "type": "depends-on",
  "from": { "artifact": "k3m9x2ab", "anchor": "x81mfa" },
  "to":   { "artifact": "p0q1r2s3" },
  "note": "optional free text", "created": "…" }
```

The type is free text. Suggested types: `related`, `expands`, `questions`, `shapes`, `contradicts`, `depends-on`, `alternative-to`, `example-of`, `highlights`. The folder tree (`parent`) is storage and relations are the graph. Inline links are a third, implicit kind of edge (backlinks).

### Comments

`comments/<id>.json` holds one thread anchored to an artifact, and optionally to a block anchor:

```json
{ "id": "t...", "artifact": "k3m9x2ab", "anchor": "x81mfa", "quote": "visible at 10 km",
  "resolved": false, "created": "…",
  "comments": [ { "id": "c...", "author": "user", "body": "@claude expand this", "created": "…" } ] }
```

`author` is `user` or `claude`. `quote` is optional: the words within the anchored block that the thread is about, as rendered (no markdown syntax). It needs an anchor, and it moves with the thread when the block is promoted. It is plain text rather than character offsets, so it survives edits elsewhere in the block. If the words are edited away, the thread stays on its block and the quote is just no longer highlighted.

### Whiteboards

A whiteboard is an artifact with `kind: board`. Its payload is `boards/<id>.board.json`:

```json
{ "version": 1,
  "viewport": { "x": 0, "y": 0, "zoom": 1 },
  "nodes": [
    { "id": "n1", "type": "artifact", "artifact": "k3m9x2ab", "x": 0, "y": 0, "w": 320, "h": 240,
      "view": { "x": 0, "y": 0, "zoom": 0.5 } },
    { "id": "n2", "type": "text",   "text": "…", "x": 400, "y": 0, "w": 200, "h": 60 },
    { "id": "n3", "type": "shape",  "shape": "rect", "text": "…", "x": 0, "y": 300, "w": 160, "h": 80 },
    { "id": "n4", "type": "sticky", "text": "…", "color": "yellow", "x": 200, "y": 300, "w": 160, "h": 160 },
    { "id": "n5", "type": "shape",  "shape": "ellipse", "color": "none", "stroke": "blue", "strokeWidth": 3.5,
      "fontSize": 22, "text": "…", "x": 400, "y": 300, "w": 160, "h": 100 }
  ],
  "edges": [ { "id": "e1", "from": "n1", "to": "n3", "label": "why?", "relation": "r9...",
               "color": "green", "style": "straight", "points": [[200, 150]] },
             { "id": "e2", "kind": "line", "from": "n3", "to": "", "toAt": [700, 420],
               "heads": "end", "dash": "dashed", "width": 4 } ],
  "edgeStyle": "straight" }
```

- **Connector looks:** `color` is a colour name (yellow, orange, pink, purple, blue, green, gray) or `#rrggbb`; without one, a relation's connector takes its type's colour (shapes green, expands blue, questions amber, contradicts red, depends-on purple, alternative-to orange, example-of teal, highlights pink, related grey; another type a stable colour from its name), and a plain one the drawing colour. `style` is `curved` or `straight`; without one, the board's `edgeStyle` (curved when absent). `points` are where it bends, in board units, from `from` to `to`. A curved connector leaves and enters square to the sides it crosses, or runs as a smooth curve through its points; a straight one is a line, bent at its points (`connectorRoute`). Every board write keeps bends where they belong: moving both ends of a connector by the same amount moves its bends along, and moving one end alone drops them.

- An `artifact` node renders that artifact: a markdown card, an image, a PDF page, a player, or **another board** with its own `view` (pan and zoom inside the node). Nested boards are rendered with a depth limit and cycle detection.
- **Shapes:** a shape node's `shape` is `rect`, `ellipse` or `polygon`, and a polygon's `sides` its number of sides (3 to 12; 6 when missing). `diamond` and `triangle`, from older boards or given to the MCP, are read as polygons of 4 and 3 sides.
- **Node looks:** a shape's `color` is its fill (a colour name, `#rrggbb`, or `none` for an outline only), `stroke` its outline (a text's colour, for a text), `strokeWidth` the outline's thickness and `dash` its line (`solid`, `dashed`, `dotted`; missing, solid); texts, shapes and stickies take a `fontSize` (headings in a text scale with it). Missing, each is the usual.
- **Drawn lines:** an edge with `kind: "line"` is a drawing made with the Line or Arrow tool. It stands for no relation, whatever it joins. Each end is a node (`from`/`to`) or, with the id empty, a free point (`fromAt`/`toAt`). It runs straight unless styled. `heads` (none, end, start, both; arrowhead at the end when missing), `dash` (solid, dashed, dotted; missing: solid for relations and lines, dashed for plain connectors) and `width` apply to every connector. Removing a node leaves the lines drawn to it, their end a free point where they met it. A line between two cards can be made a relation (`Project.lineToRelation`), and a relation's connector turned into a line (`connectorToLine`, which deletes the relation as deleting the connector would).
- **Connector policy:** an edge between two `artifact` nodes stands for a relation and records its id in `relation`. Drawing one reuses the relation already joining the two artifacts (in its direction), and creates one (`related` unless a type is given) only when there is none; a relation is drawn at most once per board. `draw_relations` ties existing plain edges to their relations and draws the missing ones. Edges that touch free shapes, text or frames are just drawing. Deleting the edge deletes its relation; removing a card removes its edges but keeps the relations. Because `relation` is optional, this rule can change without a migration.
- **Frames:** a `frame` node is a group with a title (`text`) and its `members` (node ids; frames among them hold their own). It is drawn under every other node and under the connectors. Every board write fits each frame that holds something around its members (40 units clear, an 80-unit title band on top), growing and shrinking as they move or resize; an empty frame keeps its own size. A frame that grows makes room (`Board.makeRoom`, on every write): what lay below it (or to its right) at its level, in the same frame or loose with it, moves down (right) as far as it takes to keep the gap it had (80 at most), a group as one and a frame with all it holds; what moves pushes in turn, and the frames around fit and push at their level. A frame that only moves pushes nothing. Cards taken out of a frame with `closeGaps` (`remove_from_board` by default, folding answered questions) leave no hole (`Board.closeGaps`): what stood after one in its row moves left into it, keeping the gaps, and a row left empty closes up. A node given a frame without a place goes under what the frame holds, inside its padding; `fill` makes a card as wide as the frame's inside. Moving a frame moves what it holds. Dropping a node (in the app, or moving it through `update_board_nodes` or `place_on_board`) makes it a member of the innermost frame its anchor (the middle of its top) lands on, judged on where frames were before the move, or takes it out of its frame when it lands outside; `frame` in those tools sets it outright. A board saved before frames had `members` gets them from where things lie. Removing a frame leaves its members, in the frame around it if any. A frame's colour is its own, else that of the topic tag most of its cards share, shown as a translucent wash and outline. The app picks a frame up by its title band or its edge, so a press inside it pans or starts a selection; a frame that holds something has no resize handle. Its title is drawn at screen size, inside the band or just above the frame when zoomed out; double-click it or right-click, Rename, to edit it.
- **Groups:** a node or an edge may carry a `group` id; everything sharing one is a group, picked, moved and scaled as one in the app. Unlike a frame, a group draws nothing and holds no place of its own, and nothing joins it by being dropped on it. Grouping takes things out of any group they were in (groups do not nest). Every board write ends a group left with fewer than two things; a pasted or duplicated group gets a fresh id. MCP: `group` in `update_board_nodes`; `read_board` shows it.
- **Arranging:** `arrangeNodes` lays nodes out in an even grid in reading order (a single frame: what it holds, then the frame fits around them). `tidyBoard` keeps the layout and only pushes right or down as far as needed: inside each frame its members are stacked in their columns (and the frame fits them), then frames and loose nodes keep their rows.
- **Arranging by connections:** `arrangeByLinks` (app: right-click, "Arrange by connections", for the board or one group; MCP `arrange_by_connections`) reorders by the connectors. Inside each frame, innermost first: a short node (up to 700 units) whose only connector leads to another member goes right below it; the rest are ordered greedily so connected members sit side by side, then improved by swapping pairs while the cost (connector length, plus 400 per crossing, counting connectors that leave the frame) drops; the order fills columns split so the tallest is lowest. At the top level frames and loose nodes are ordered the same way in rows about the shape of a screen. A few rounds run until nothing moves, and the search also starts from the current order, so arranging an arranged board moves nothing. On the converted game board: crossings 287 to 80, connector length roughly halved.
- **Content scale:** a card is a window on flowing content and draws it at board scale, so one zoom makes the text of every card the same size: a document, a Kanban (its columns at their 290) and a web page show more of themselves in a bigger card, not larger. Pictures, video, PDF pages and nested boards fit their card instead (a board has no size of its own; its card's view is how a detail is framed). A Kanban card is placed, and fitted, at the size that shows all its columns (`estimateKanbanCardSize`); a narrower one shows the first columns, and used in place it scrolls sideways. Embedded in a document, whose page has a fixed width, a Kanban still scales to fit it.
- **Scaling, keeping the layout:** `scaleNodes` scales picked nodes (a frame brings all it holds) by a factor from 0.25 to 4 as one piece: sizes, gaps and connector bends scale from the top-left corner, frames fit, and what lay wholly to the right or below moves by the growth, so rows and columns of frames stay aligned; `tidyBoard` settles the rest. Cards of one size lay out cleanly; scaling them together shows more of each without arranging again. App: the selection bar, a node's right-click menu, and "Scale everything" on the background; MCP `scale_on_board`.
- **Finding a card:** Ctrl+F on a whiteboard (or the search button by the zoom) searches the cards on it, and its frames, stickies, shapes and text by their words (frames first, all of them before anything is typed); a card picked is selected and centred, zoomed in to be read, a frame is fitted in view. A document's side panel lists the boards and Kanbans it is on ("On boards"); a board opens centred on its card (`Workspace.showOnBoard`, a focus request the canvas takes). Search also finds a document by its id, alone, bracketed, as a `[[id|Title]]` link or `id#anchor`.
- **Card opening:** a card's title takes up to four lines (`cardTitleLines`), as titles state the idea in a sentence. MCP `place_on_board` gives a document card its `defaultCardSize`: 480 wide (`documentCardWidth`, one width for every card, so an agent's layout lines up in columns) and as tall as its text, up to 720 (3:2), so a board shows documents' content without opening them; `fit` keeps a card's width and sets its height so. `read_board` marks a card that hides text it would show at that size ("cut:", `cutCardNeeds`), and `findProblems` counts such cards per board ("cut card"). `fit` with `lead` makes a compact card instead: its width, its whole title and opening paragraph (`estimateLeadHeight`); the node keeps `compact: true`, so it isn't reported cut. Edits over MCP (`create_artifact`, `update_artifact`, `edit_body`) warn in their reply about links they add to ids or blocks that don't exist. A project folder holds a `.gitattributes` (`* -text`), written on open when missing, so git keeps its files as written.
- **Card height:** a document card is as tall as its text; one that would be over 1.25 times taller than wide widens instead (400, 480, 560, 640, 800, 1040 or 1280: the narrowest at which it no longer is), up to 2400 tall. A card shows a document's first 6000 characters; when its text does not all fit, it fades out above a "Continues: double-click to read it all" line, decided as the card lays out. The app measures it exactly by drawing the card unseen, when a document is dropped on a board and with "Fit to content" / "Fit every card to its text". The MCP server, which cannot draw, estimates it from the markdown (`estimateCardHeight`, within a few percent) when `place_on_board` gets no `h`.
- **Rectangles to frames:** `shapesToFrames` turns rectangles into frames in place, taking a text node in the rectangle's top band as the title (boards made before frames grouped that way). In the app: right-click a rectangle, or empty space for every rectangle. Colours are names only (`yellow`... `gray`); anything else, such as a colour code, is no colour.

### Mermaid flowcharts

A Mermaid flowchart (`flowchart` or `graph`, TB/TD, BT, LR or RL) becomes whiteboard drawing (`mermaid.dart`): each node a shape (`[ ]`, `( )`, `[[ ]]`, `[( )]`, `>…]` and the slanted ones as rectangles, `([ ])` an oval, `{{ }}` a hexagon (a 6-sided polygon), `{ }` a diamond (a 4-sided polygon), `(( ))` and `((( )))` a circle; `@{ shape: … }` too), each link a drawn line with its label, its arrowheads (`-->`, `---`, `<-->`, `--o`, `--x`), dotted (`-.->`) or thick (`==>`); `~~~` only places things. `A & B --> C --> D` chains. Subgraphs become frames (nested ones nested, a link to a subgraph joins its frame, `direction` inside one lays it out its own way). `style`, `classDef`/`class`/`:::` and `linkStyle` fills and strokes become colours. Front matter `title:` names the board. A statement it cannot read is left out and reported; anything that is not a flowchart is refused.

Layout is layered, done innermost first: each subgraph is laid out on its own, then stands as one block (its frame) at the level above. At each level, links back up a depth-first path are turned round, layers are the longest path from a start (a start comes down to just above what it leads to), order inside a layer comes from a few sweeps of barycentres, and each node is pulled across towards what it joins while keeping order and 50 units apart. Layers are 70 units apart (100 across in LR/RL), more under layers that labelled links leave. Shapes are sized from their words.

Ways in: *New → Whiteboard from Mermaid…* (a dialog with the source, what it will draw and what it can't read); importing a `.mmd` or `.mermaid` file (a flowchart becomes a board, any other diagram stays a file); pasting Mermaid text on a board (drawn centred where it lands); *Turn into a whiteboard* in a page's block menu on a ```` ```mermaid ```` block (a board beside the page, embedded where the block was); MCP `draw_mermaid` (a new board, or drawn on one at x, y). The board's notes keep the source in a `mermaid` code block (`mermaidNotes`; pasting appends it).

### Web pages

A web page is an artifact with `kind: web` and a `url` (http or https; `example.com` gets `https://`); its body is notes. Without a title it takes the site's name. Where the platform can (Windows with the WebView2 runtime, through `webview_windows`), it is shown live: opened as a page with back, forward, reload, an address field (enter an address to go there; *Keep this address* makes where you browsed to its address) and *Open in browser*; embedded in a page, 420 tall and usable; on a whiteboard, shown but not taking the mouse until double-clicked, then used in place. Elsewhere, or when the runtime is missing, it is a card with its title, address and *Open in browser*. At most 12 pages are live at once; more show as cards. Kanban cards show its site. *New → Web page…* asks for the address; pasting a lone link on a whiteboard makes a web page in the board's folder, its card where it lands. MCP: `create_artifact` with `kind: web` and `url`; `update_artifact` changes `url`.

A file artifact holding an HTML page (`.html`, `.htm`) shows the same way, live from the file: on its page (with a button to open it in the browser), in its preview in other documents, and on whiteboard cards (double-clicked, used in place).

### Kanban boards

A Kanban is an artifact with `kind: kanban`. It is for prioritising: columns left to right, and cards top to bottom by priority. Its payload is `boards/<id>.kanban.json`:

```json
{ "version": 1,
  "columns": [
    { "id": "c1a2b3", "title": "Now",   "cards": ["k3m9x2ab", "p0q1r2s3"] },
    { "id": "c4d5e6", "title": "Next",  "cards": [] },
    { "id": "c7f8g9", "title": "Later", "cards": ["zz11yy22"] } ] }
```

- Each card is a reference to an artifact, and an artifact appears at most once per Kanban. Several Kanbans can prioritise the same ideas differently.
- Deleting an artifact removes its cards. Dropping a column moves its cards to the first remaining column.
- New boards start with Now / Next / Later.

### Kanban views

A Kanban can have **views**, shown as tabs: ways of looking at its cards. A Kanban without views shows its columns as they are. `views` in the payload (format version 3):

```json
{ "id": "v1", "name": "Build", "layout": "board", "source": "scope",
  "filter": "build-state:planned,building -status:dropped",
  "group": "build-state", "subgroup": "milestone",
  "sort": [{"key": "priority"}, {"key": "updated", "descending": true}],
  "properties": ["status", "estimate"], "hidden": ["done"], "hideEmpty": true,
  "order": {"building": ["k3m9x2ab"]} }
```

- **layout:** `board` (columns; a sub-group makes swimlanes, each under a header bar across the board with its count; lanes start folded, and one opened stays open while the app runs), `table` (a row per document, a column per property) or `list` (compact rows under group headings).
- **source:** `board`, the Kanban's cards (its plain columns and what its tied columns pull in), or `scope`, every document in its scope (a folder, any of some tags, any of some types; the whole project without one; in the file `tag` and `type` hold one value or a list), on the Kanban or not.
- **filter:** the search syntax (`Project.parseQuery`), which also takes `key:a,b` (any of), `key:>3`, `due:<2027-01-01`, `created:>=2026-06-01` (compare; numbers as numbers, a day against a timestamp's day) and `key:any` (any value; `-key:none` too). Terms side by side must all match; `OR` takes either of the terms beside it and binds them before the spaces do (as in Gmail: `status:open priority:P1 OR #urgent` is open, and P1 or urgent); parentheses group terms (`(type:idea #biomes) OR (type:question status:open)`) and `-(...)` excludes a group (`SearchQuery.anyOf`, `noneOf`). The same language serves search (Ctrl+K, MCP `search`, `read_board` `query`) and view filters.
- **group:** null for the Kanban's own columns (with source `scope`, a last group "Not on this Kanban"), else `status`, `type`, `tags`, `folder` or a field: a group per value, in the schema's order (a status's or a choice's options, types), tags and folders by name, others sorted; then "No …" (shown only when it holds cards). A multi-valued property (tags, a multi-choice field) puts a card in each of its values' groups. **subgroup** cuts every group the same way, into lanes.
- **sort:** keys in turn (options in their order, numbers as numbers, missing values last); none for the hand-made order: the columns' own, or `order` by group value.
- Moving a card in a view (`moveInView`) gives it the value of the group and lane it lands in, as a tied column does: a status by its type's transitions, a type, a tag in place of the one it left, a folder, a field's value; "No …" takes it off. Grouped by columns, it moves between columns.
- Adding the first view to a Kanban keeps its columns as a view before it (`saveKanbanView`); editing the columns from the app turns them into the view instead (`keepColumns: false`).
- **On a whiteboard,** a Kanban card shows the view in its node's `kanbanView` (null: the first), and with `compact` only each group's title and count, in tiles that scale with the card and stay drawn at every zoom, where other cards turn into titles and blocks (`kanbanCardSize` sizes either; `fill` keeps a counts card's proportions). The card's menu picks the view and switches counts on or off; MCP `place_on_board` and `update_board_nodes` take `kanban_view` and `counts`.
- **In the app:** tabs (right-click: view settings, rename, duplicate, move, delete; *+* adds a board, table or list view), and *View settings*, with icons for a filter, a sort or a grouping in effect. The settings are a *View* tab of the side panel (`KanbanViewPanel`), the one a Kanban opens on (unless *Links* was picked on a Kanban): the view's name, its layout as three tiles, its filter, then rows that open a page each, with a back arrow, a search box and a note on what the setting does (`menu_panel.dart`): *Group by* (the Kanban's columns or a property, then each group with an eye to show or hide it), *Swimlanes* / *Sub-groups*, *Sort* (sorts in turn, each ascending or descending), *Shown on cards* (shown properties dragged into order, hidden ones below, *Hide all* / *Show all*), *Documents shown* (on the Kanban, or all in scope), *Hide empty groups*. Under *Kanban · every view*: its folder, type and tag, and *Columns from…*; then *Duplicate view* and *Delete view*. The filter is edited as Notion does (`FilterBar`): a chip per rule, each opening a popover with its operator and its values to tick (in their colours) or to type, applied as they change; *+ Filter* picks a property from a searchable list. Rules that mix And and Or, or groups, show as one *N rules* chip opening the advanced list: *Where*, then *And* or *Or* (one choice per level), rule groups one level deep, *Add rule*, *Add rule group*, *Delete filter*. The model is `QueryGroup` / `QueryRule` (`queryRules` reads a filter, `toQuery` writes it); a filter rules can't express (groups within groups, And and Or mixed at one level, an excluded group) is edited as text. The text form, like Ctrl+K, is a `QueryField`: the query coloured as it is typed (a finished filter reads as a chip in its value's colour, OR and parentheses stand out, excluded terms in red; `queryParts`) and suggestions under it for the term at the caret (properties, their values, tags, OR; `suggestQuery`), taken with Tab or a click. A list's items may be quoted (`milestone:"M1 Readable world",M2`).

## Agent integration

### MCP server (`stormcenter_mcp --project <dir>`)

A stdio server. Before every call it reloads only the files whose mtime changed, so it always sees what the app wrote. Its tools:

| Area | Tools |
|---|---|
| Navigate | `guide` (the manual, by topic: one per structure, plus brainstorming, planning (milestones, priorities, a Kanban per section and for the project) and diagrams), `project_overview`, `get_tree`, `search` (`kind:x`, `tag:x`, `type:x`, `status:x` and `<field>:x` filter, `<field>:none` an empty one, `title:x`, `"a phrase"`, `in:<folder>`, `-` excludes; `sort` by relevance, updated, created or title; says how many match; an empty query with `status:open` lists every open question; `preview` adds each hit's first line, a digest in one call; the app's search box reads the same syntax), `grep` (lines with their numbers, text or regex, in the project, a folder or one document; `context` lines around, like `grep -C`), `read_artifact` (images are returned as image content, an SVG as its source; `body_only` leaves out the header; embeds can be expanded; `ids` reads several; `line_numbers`, `offset`/`limit` (a body past 2000 lines comes in parts, each saying the offset that reads on), `section` (says where others with that heading start), `outline`; the header lists the links in the text, broken ones marked, the boards and Kanbans showing it and the `updated` stamp), `find_problems` (broken links, lone documents, questions about nothing, same titles, empty documents, untyped documents where most are typed, connectors whose relation is gone, cards whose artifact is gone, tags named like a status; on boards, document cards hiding text, overlapping cards, nodes on a frame that doesn't hold them, frames touching, connectors across a frame holding neither end) |
| Edit | `create_artifact` (folder, document, board, kanban or web), `update_artifact`, `edit_body` (an exact passage, once or `replace_all`; `edits`, several all or none; `start_line`/`end_line`; `append`; `if_updated` refuses a stale edit; refuses to remove a block anchor that a link, relation or comment uses unless `drop_anchors`, as does `update_artifact` with a body; errors give the lines of every match, a near miss in spacing or case, or line numbers pasted from a read; the reply shows the edited lines, numbered), `move_artifact`, `delete_artifact` (to trash), `list_trash`, `restore_from_trash` (back where it was, board and Kanban cards included; there is no tool to delete for good: only the app's Trash does that), `import_file` (a file, or `svg` source text) |
| Structure | `promote` (leaves an embed, or a plain link with `as_link`), `anchor_block`, `link` (`links`: many at once), `update_relation` (type or note, `reverse` turns it and its connectors round; `relations`: many alike), `unlink` (its connectors go too), `list_relations` (`type` filters; `type` without `id` lists the project's relations of that type) |
| Comments | `list_threads` (with where a thread is pinned), `comment` (on a whiteboard, `node` or `x`/`y` pins it), `resolve_thread`, `delete_comment` (one comment, by the id `list_threads` shows, or the whole thread; undoable in the app) |
| Questions | `create_artifact` with `about` (a question about a document or block: typed question, linked `questions`, in its folder or the `parent` given by id, title nearest it, or path; templates apply as to any document), no tool of their own beyond creation: an answer is written under `## Answer` (`edit_body`), linked `shapes` to what it shaped (`link`), and the status moves with `set_fields`, checked by the question type's transitions ("Mark answered" requires an answer) like any status |
| Templates and fields | `list_templates` (fields, rules, starting values, sections), `read_template` (statuses, values and moves in full), `define_template` (what is given changes: `fields` by key, null removes; a key another template has comes with its definition; `rules` replace one of a kind per field, `remove: true` drops one; `values`, `tags`, `body`; `copy_from`; `remove`; moves and needed statuses follow options removed), `apply_template` (says what it added), `set_fields` (type, status, values; `own_fields`: a document's fields of its own, by key, null removes one with its value; checked; `ids`: many alike); `create_artifact` takes `type`, `status`, `fields`, `own_fields` and `blank`; `read_artifact` lists a document's fields of its own |
| Tags | `list_tags` (counts, colours and descriptions, by group), `group_tags` (put tags in a group, take them out, rename, reorder, colour or delete a group), `set_tag_color`, `rename_tag` (with its colour and tied Kanban columns; onto a tag in use, it merges), `tag_artifacts` (add and remove tags on many documents at once; `first` puts the added tags first) |
| Boards | `read_board` (`frames_only`, or one `frame` with what it holds, or the cards a `query` finds with their frames; notes a shape whose text needs more room), `view_board` (a picture of the board, the part around some nodes or a region, with ids and a grid in board units and the pictures on image cards, drawn apart from the app without moving the user's view; below `overviewScale` an overview, cards as blocks of their colour and each top frame labelled with its counts of cards and open questions), `place_on_board` (`group` too; nodes given a `frame` and no place go in rows as wide as the frame, under what it holds; the reply gives where each landed and its frame), `connect_on_board` (one or many; reuses existing relations), `draw_relations`, `frame_on_board` (around frames too: frames nest), `arrange_on_board` (`order: given` keeps the order listed), `arrange_as_tree` (what connectors join to a root, as a tree to its right or below it; the root stays), `tidy_board` (moves only what overlaps, the shorter way out), `update_board_nodes` (a frame carries what it holds; `null` clears `frame`, `group`, colours and `show`; the reply says which nodes a move carried into or out of a frame; `fit` sizes a document card or a shape to its text; `group`; `show` the region of a nested board its card shows; `to_frame` turns a rectangle into a frame), `update_board_edges` (label, colour, style, bends; `group`; `relation_type` makes a drawn line a relation, `drawing` a connector a line; the board's `edge_style`), `copy_on_board` (nodes with their frames' contents and the lines among them, onto the same board or another; `Project.copyOnBoard` over `pasteOnBoard`), `remove_from_board` (by id, `connectors_of` nodes, or `relation_type`), `draw_mermaid` (a flowchart as shapes and lines), `set_board_options` (`hide`, a search whose cards leave the board and come back; `fold_answered`) |
| Kanban | `read_kanban` (lists the views; `view`: its groups, lanes and cards), `set_kanban_view` (add, change or `delete` a view: name, layout, source, filter, group, subgroup, sort, properties, hidden, hide_empty), `place_on_kanban` (add or move a card: column and position; into a tied column it gives the column's value; replies with that column only), `remove_from_kanban`, `set_kanban_columns` (`"Open #status:open"` ties a column), `set_kanban_scope` (folder, tag, type); `create_artifact` takes a Kanban `template`, `columns` and `scope` |

Every tool refuses an argument its schema doesn't declare, naming the arguments it has (and the near one, for a typo), and does nothing: a misspelt or outdated argument would otherwise be ignored and look as if it had worked.

Comments the agent writes are authored `claude`.

The server's instructions (sent when a client connects, kept under 2,000 characters in case a client shortens them) describe how the project works: a graph where ideas are linked rather than duplicated, one idea per document, typed relations, questions asked with `about` their origin, answers written in the question's own document, types and statuses, tags as free labels, and what deleting does. They point the agent to the **guide**. They describe the tool, not how the agent should behave toward the user: that belongs in the user's own CLAUDE.md.

`guide <topic>` is the manual, in `mcp_guide.dart`: *brainstorming* (how ideas are best structured: understand what exists, diverge, one idea per document, connect, converge through a question, lay out), *model*, *fields* (types, statuses, transitions and fields), *tags*, *links* (what each relation type means, read from → to), *questions*, *whiteboards* (node types, default sizes, layout), *kanbans*, *comments* and *code*.

It also offers four **prompts**, which Claude Code shows as commands (`/mcp__stormcenter__<name>`):

| Prompt | Does |
|---|---|
| `review [scope]` | Goes through open questions and comment threads, proposes answers, and applies only what the user approves. |
| `brainstorm <topic>` | Builds on what the project already says: new linked documents, the questions they raise, and a whiteboard laying them out. |
| `triage [scope]` | Proposes moves, tags, merges, splits and new questions, and applies only what the user approves. Never deletes. |
| `from-code <feature>` | Compares a feature's code with its design documents and records each difference as a question; edits neither. |

### Agent runs from the app

`lib/agent/agent_service.dart` runs the local CLI once per request, with only the project's MCP server:

```
claude -p "<prompt>" --output-format stream-json --verbose \
       --mcp-config <project>/.stormcenter/mcp.json --strict-mcp-config \
       --allowedTools mcp__stormcenter --disallowedTools Bash Edit Write NotebookEdit \
       --append-system-prompt "<how to work in Stormcenter>" [--resume <session>]
```

- The stormcenter tools are pre-approved. Shell and direct file edits are disallowed, so every change goes through `stormcenter_core`, stays consistent, and shows up live. Read-only file tools stay available.
- **Chat (Claude tab):** each message runs `--resume` on the conversation's session, prefixed with the artifact being viewed (the "About: …" chip turns this off). Tool calls are listed as they happen, and `[[id|Title]]` links in replies are clickable. History and the session id are kept in `.stormcenter/agent/chat.json`.
- **`@claude` in a comment:** starts a separate run whose prompt holds the thread, the anchored block and the artifact id. Claude acts with the tools, then replies in the thread through `comment`. The thread shows "Claude is working on it…" with a Stop button. Failures are posted to the thread.
- **The MCP server binary** comes from `$STORMCENTER_MCP` (the installed launcher sets it), or is compiled from this repository into `~/.local/share/stormcenter/bin` on first use and rebuilt when the sources are newer.
- `$STORMCENTER_AGENT_MODEL` picks a model, and `$STORMCENTER_CLAUDE` the CLI path. Every run's raw event stream is logged under `.stormcenter/agent/logs/`.

## UI

The app is a Linux desktop build that runs under WSLg. Its layout:

- **Look:** one shape language, rounded rectangles (no pills): dialogs, menus and popups sit on a lighter surface with an outline so they stand off the page; fields are boxes that take the accent when focused. Notices are **toasts** in the bottom-right corner: see-through until hovered, gone after a few seconds (not while hovered), each with ×, at most three; the same notice again replaces the last.

- **Toolbar:** project menu (open, new, recent, *Templates…*, close), back/forward, undo/redo, search, New (folder, document, whiteboard, Kanban, whiteboard from Mermaid, web page, question, parked idea), Import, and a toggle for the side panel.
- **Creating:** one dialog for everything, with an **In** picker (top level or any folder) that defaults as described under Folders. Questions and parked ideas also take optional details and an **About** document, prefilled with what is open; they don't open once created, so you keep reading.
- **Sidebar:** tabs as icons, the open one with its name; counts as badges on the icons.
  - **Tree:** folders and what they hold, from `parent`/`order`. Questions (open or answered) that are about something are left out: they show on what they are about and in the Questions tab. A question about nothing stays. Drag a row above or below another to reorder, or onto a folder to put it inside. Right-click a folder for a new folder, document, whiteboard or Kanban inside, or the empty space below the rows for one at the top level (an empty tree shows those four as buttons); any row for a question about it, rename, add tag, the status moves its type allows (or *Make it an idea* for a plain document), *Move to…* (any folder or the top level), and delete. Rows also drag onto whiteboards.
  - **Questions** and **Parked:** every open question (open or leaning) and every idea with status `parked`, grouped by top-level folder, with what each is about (↳). *New question* / *Park an idea* at the top.
  - **Templates**: a tree, folded at first (what is unfolded is kept in `Workspace.schemaOpen`). A template's row says how many rules it has, with a ⋯ menu (new document, duplicate, remove); clicked, it opens the template's page and unfolds (clicked again, folds), and its chevron only folds. Under it: its rules, each said in a line ("Status: only the 7 moves drawn", "Cost from 0 to 10, whole"), and *New rule* (a menu of the rules its fields can take), each opening its page. Its fields are on its page, not in the tree. *New template* at the top asks a name and starts it with a status of Draft and Done.
  - **A template** (in that tab or on its type's page) clicked opens to open it as a page: its name and what documents made from it are for, *New document from it*, *Duplicate* and *Remove*, then its properties edited in place as a document's are (type, the status it starts in, default for its type, tags, and the value of each field the type has: a menu for choices, a date picker, a search for links…), then *Add a property* (a new field for the template's type, or an existing field of other types, which then applies to its type too), then its body, rendered, which a click turns into the markdown editor (Ctrl+Enter or clicking away saves, Esc cancels). Renaming a template whose key still follows its name (one just made) renames its key and file too (`Project.renameTemplate`). Its page's header leads back to its type. *New template* under a type makes "<Type> template" for it (its default when it is the first); *Save as template…* makes an "Untitled template"; each opens its page with the name ready to type; its ⋯ menu or a right-click also offers *New document from it…*, *Duplicate*, making it (or no longer) the default, and *Remove…*.
  - Tree rows, search results and cards show a kind's icon in its colour: folders gold, whiteboards blue, Kanbans teal, media and files terracotta; documents take their status's or type's colour.
  - **Tags** (tag icon): every tag with its count and colour, under its group's heading (then *Other tags*), with *New group* at the top. Drag a tag onto a group to move it there (onto *Other tags* to take it out); a group's heading folds it, its ⋯ or right-click sets its colour, renames, moves up or down, or removes it. Pick a tag to list what carries it; right-click to recolour, reset, rename (renaming onto an existing tag merges them) or *Move to group…*. Clicking a tag chip anywhere opens this tab on it.
- **Side panel *View* tab** (`PanelTab.view`): the view settings of what is shown. A Kanban's (`KanbanViewPanel`, see Kanban views) and a whiteboard's (`BoardViewPanel`: *Hide cards* as filter rules with how many are off the board and *Show every card*, *Fold answered questions*, connectors curved or straight, the spotlight) open on it, unless *Links* was picked on one; a document's (`DocumentViewPanel`: its page layout) opens from *Layout* or the tab, and documents then open on it until *Links* is picked. The settings share the links' place in the panel (`Workspace.panelTab`).
- **Document page layout** (*Layout* in a document's header opens it in the View tab; kept in the app's settings for every document): properties *In the side panel* moves the type, status and fields from the top of the page to a Properties section at the top of the Links panel (its button puts them back); *Full width* (else a *Reading column*) lifts the 820 reading column, so the page and its embeds use the whole width.
- **Embeds in documents:** an embedded whiteboard or Kanban is a preview; double-click it (or its pencil) to work in it in place, as a nested card on a whiteboard is; *Done* or Esc returns to the preview.
- **Trash** (project menu): every deletion, newest first, to restore or delete for good; *Empty trash*.
- **Template page** (a template in the tree, *Edit statuses and moves…* at the end of a document's status menu opens its status rule): its icon (picked from a grid), name (renaming keeps the key), description and colour, *New <template>*, *Duplicate*, *Remove*. Then *Fields*: its tags, then each field with its kind and the value new documents start with (edited in place); a field's name or chevron opens its page; *Add a field* asks only its name and kind (a choice field starts with two values; a name another template or document has brings that field as it is, said under the name), then opens it. Then *Text* (the body, clicked to edit). Every change is one undo step through `Project.defineTemplate`.
- **Field panel** (a field clicked on its template's page, highlighted there; on a rule's page, the rule's field): the side panel's *Field* tab, beside the page, every change saved at once: its template › its kind, its name and what it records (edited in place), how many documents have a value and which other templates have it (one field for views, filters and search). *New documents start with*, then *On cards*, *Other values* for a choice, *Required*. *Statuses* / *Values* (a choice field): a list top to bottom, each row a drag handle, its colour (a click picks it), its name and what it means edited in place, *struck through* for a status, and remove; *Add a value*. *Rules on it*: its rules, and *Add a rule*. *Remove* the field at the bottom.
- **Rule page**: the field it is on (a menu) and *Remove rule*. A moves rule draws the field's values as a state machine: values in a row in their order (a dot marks where new documents start), moves as labelled arcs, forward above and backward below, moves from any value leaving from *Any*; ⚑ marks a move that needs an answer. Dragging from a value (or Any) to another adds a move; clicking a move edits its label, the values it leaves (or any other), where it goes, whether it needs an answer, or removes it; clicking a value edits it as on the field page. A range rule has its lowest and highest (empty: none) and *Whole numbers*; a needed rule, the statuses as chips. A diagram wider than the page shrinks to fit.
- **Document:** breadcrumb (its folders), editable title, coloured tag chips, and buttons for *Tag* (autocompletes the tags in use), *Template* (on a plain document), *Ask* (a question linked to this document), *Link* and *Source*. Under the header, a question shows a bar with what it is about, *Mark answered* (when the question holds no `## Answer` yet, it asks for the answer and writes it there) and *Link what it shaped…* (the decision it led to, or the idea it changed), what it shaped (*Leaning towards* while it leans), and *Reopen*; any other page lists the questions asked about it, open ones first. A folder also has *Add* (folder, document, whiteboard or Kanban inside) and shows its contents as cards above its description. The body is a list of rendered blocks:
  - Under the header, a property list, on every document: *Template* (a menu of the project's templates; *Plain document* when none), *Status* (its badge opens the moves its template allows; a question's is in its bar), every field of its template, then its fields of its own (their name underlined: a click edits one, its name, meaning, values one per line as `Name: meaning`, other values, on cards, or removes it with its value), each edited in place: a menu for choices (each option with its colour and what it means), checkboxes, a date picker, a search for links, a prompt for text and numbers, and × to clear. Under the fields, *Add a field* (one of its own: name and kind), *Bring in line with its template* adds what the template has and the document lacks (a toast says what), and *Save as template…* asks a name and makes a template of the document's: its template's fields, rules and values, its own fields, the document's values and tags, and its section headings. *New document* offers the templates, or *Plain document · no fields*.
  - Click a block to edit its markdown in place. Ctrl+Enter or clicking away saves, Esc cancels. The block's anchor is hidden while editing and put back on save.
  - **Contents:** a document with two headings or more (down to `###`) lists them beside the text, in the margin right of the page when the window leaves room, else behind a Contents button at the top right. The section being read is marked as the page scrolls; a click scrolls to the heading.
  - Drag to select rendered text, within a block or across several (Ctrl+C copies). While a selection exists, a comment button takes the place of the ⋮⋮ handle in the margin of the block where the selection starts. It, *Comment* in the right-click menu, and Ctrl+Alt+M open a thread on that block quoting the selected words. Quoted words are highlighted in the document. Comments and chat replies are selectable too.
  - The hover menu (⋮⋮) has *Promote to document*, *Link this block to…*, *Copy link to block*, *Comment on this block*, *Ask a question about this block*, *Insert text below* and *Delete block*. Selected text can also be asked about (right-click → *Ask a question*): the question links to the block and quotes the words.
  - Pictures, video and files dropped on a document, pasted on it (Ctrl+V; also while a block is edited, at the cursor), or picked with *Insert a picture, video or file below…* in a block's menu become media documents in the document's folder (a folder's own description: in that folder), embedded (`![[id|Title]]`) after the block they were dropped on, else at the end. One undo step each.
  - *Embed…* (under the last block, and *Embed a document, whiteboard or Kanban below…* in a block's menu) searches the project and embeds what is picked; *Picture or video…* beside it brings files in; *Web page…* (and *Embed a web page below…*) asks for an address and embeds a new web page made beside the document. A row dragged from the tree (or a Kanban card) and dropped on the page is embedded after the block it lands on.
  - Embeds render inline, collapsible, with nested embeds collapsed. Embedded boards show a fitted preview, Kanbans their columns, PDFs their first page, video and audio a player (play/pause, time, seek, mute and volume), folders what they hold (each opening on a click) and files their name. Clicking embedded text opens that artifact at that block.
  - Blocks show a badge for relations and one for open comment threads.
  - *Source* edits the whole body as raw markdown.
- **Whiteboard** (board artifacts):
  - **View:** wheel zooms around the cursor; the middle or right button pans, as does a left drag with Space held. A left drag on the background draws a selection box (Shift adds to the selection): it takes the nodes it touches and the drawn lines that pass through it. Shift-click adds or removes a drawn line. Selected lines move with the selection (their free ends and bends; an end on a node stays on it), and copy, duplicate and delete with it. Read-only previews pan with a left drag.
  - **Select:** shift-drag draws a selection rectangle, and Ctrl+A selects everything.
  - **Edit:** drag to move, drag any of the four corner handles to resize (the opposite corner stays; Shift keeps the proportions), and Del to remove from the board (the artifact itself stays).
  - **Right-click** a card for Open, *Ask a question about it* (the question lands beside it, connected by its `questions` relation), *Comment on it…* (a thread on that document), its comments, tags and *Remove*. Right-click a sticky, shape or text, or an empty spot, for *Comment here* (a thread pinned there, written in a card beside it), new document or sticky.
  - **Double-click a card** to read and edit it in a window over the board; click outside or Esc to go back. A link to another document followed inside the window opens in it, with a back button (Alt+←) naming the previous one; links to anything else open as the page. The window can fill the app window, or become the page. Boards, Kanbans and web pages are used in place instead, and folders open as a page.
  - **Zoomed out**, a card's title grows to stay readable (about 13 px on screen, a dozen characters a line) and the whole card takes its topic colour; further out (under 80 px wide) a card is a block in that colour. Hovering a card too small to read shows its title, and its connectors stand out.
  - **Groups as tiles:** under 20% zoom, each outermost group that holds something is drawn as a tile in its colour with its name (as large as fits, spilling past a small tile rather than breaking a word) and a count of its cards, open questions and decisions; its cards are not drawn. The connectors between two tiles are one line, thicker the more it stands for and labelled "N links"; those inside a group are not drawn. A tile is picked up anywhere; double-click zooms to the group. The board zooms out to 3%.
  - **Text nodes** starting with `#` or `##` read as headings, without the marks.
  - **Fit to content** (selection bar) sizes document cards to their whole text, as last measured when drawn in full, then tidies the board. A card's text fades at the bottom only when it is cut off.
  - **Connectors** that run between two frames are faint, and so is every connector when zoomed far out (under 30%). With a card hovered or a selection, every connector not touching it is faint, so each cluster reads on its own. The **spotlight** (the button by the zoom controls, or L; it stays on across boards until turned off) goes further: with a selection, every card, group and connector not touching it recedes, leaving the selection, the cards it is connected to and their connectors.
  - **Frames:** the frame tool, or *Put in a frame* on the selection bar, frames the selection; right-click empty space for "Frame here" and "Tidy up". With several nodes or one frame selected, "Arrange in a grid".
  - **Groups:** Ctrl+G (or *Group* on the selection bar or the right-click menu) groups the selection, drawn lines included; Ctrl+Shift+G (*Ungroup*) breaks up the groups of what is picked. A click on anything in a group (or a selection box touching it) picks the whole group, outlined by a dashed box; dragging moves it all, and the box's corners scale it all, keeping its proportions: places, sizes, the size of words (texts, stickies, shapes) and drawn lines. A second click on a member, without a drag, picks it alone to work on inside the group.
  - **Cards** show their tag chips and a badge with their open threads. Their accent is the colour set on the card (selection bar swatches; stored as the node's `color`, this board only), else the colour of its first tag, else of its status. The status shows as a badge ahead of the tags, then the fields marked *on cards*, each meaning on hover. Zoomed far out, a card is a block in its topic colour, outlined in its status colour.
  - **Drag a block out:** a selected document card shows a ⋮⋮ handle beside each block. Dragging one out onto the board (`Project.promoteOntoBoard`) makes it a document in the source's folder, leaves a link in the source, and puts the new card where it was dropped, connected to its source by an `expands` relation. A heading takes its section. One undo step.
  - **Pinned comments** are bubbles that follow their node (or stay at their point); clicking one picks it (Delete deletes the thread) and opens it in a card beside it. A removed node leaves its threads pinned where it was. In the card and in the Comments panel, a thread can be resolved or deleted, and one comment of several deleted (its × shows on hover).
  - **Tools:** new document (created in the board's folder), add an existing artifact, sticky, text, rectangle, ellipse, polygon, line, arrow and comment. A shape is drawn by dragging out its size (Shift for even sides); a click alone draws nothing. A polygon has 3 to 12 sides, a corner at the top middle, stretched to its box (3, a triangle; 4, a diamond): − n + beside the tool sets the next one's, and *Sides* in Properties a drawn one's (which the next one then takes). The comment tool pins a new comment to what is clicked (a card, shape, sticky or group), or to the spot clicked on the empty board: a card opens there to write it (Ctrl+Enter posts, Esc closes). A pinned thread shows as a bubble; clicking it opens the same card with the whole thread, a reply field and Resolve (and a way to it in the comments panel). Right-click *Comment here* and the selection bar's comment button open the card too. A text's box ends where its words do, and connectors stop at a shape's own outline, so both meet what is drawn. Double-clicking the background drops a sticky.
  - **Double-click** edits a node's text, opens an artifact, or goes into a nested board, a Kanban or a web page card to use it in place. Going in shows for a few seconds what it is and that Esc or a click outside leaves (a live web page, which holds the keyboard, reports Esc itself). A Kanban used in place keeps the scale of its preview (only its columns, the scope bar staying on its page): zooming the board makes it bigger.
  - **Line and Arrow tools:** drag from a node (or anywhere) to a node (or anywhere); the line attaches to what it starts and ends on and follows it. A selected line shows its two ends, which drag to another node or a free point; a line with a free end moves when dragged. A click alone draws nothing.
  - **Properties** (the panel under the tool palette, for the selection; × folds it to a button): a shape's kind (and a polygon's sides), fill (or none), outline colour, width and line (solid, dashed, dotted); a text's colour; the size of words of texts, shapes and stickies (presets S 12, M 16, L 24, XL 32, XXL 48 set that number, and a field takes any size from 6 to 400); the colour of stickies, cards and groups; a connector's colour, line (solid, dashed, dotted), thickness, arrowheads and path (straight or curved, bends), its label, and what it stands for: a relation's type and *Turn into a drawing*, or *Make it a relation…* for a line between two cards. The floating bar over the selection keeps the actions (group, arrange, fit, open, ask, comment, edit, delete).
  - **Pictures, video and files:** drop files from the desktop on the board, paste them (files copied in a file manager, or a picture such as a screenshot), or pick them with the *Picture, video or file* button. A video card plays on the board with the player's bar under its picture (play/pause, time, seek, mute and volume), which takes clicks while the rest of the card moves it; audio cards likewise. A web page card shows the page; double-clicked, it is used in place (scroll, click links) as a nested board is, until a click outside it. The *Web page* button asks for an address and puts a web page card (made in the board's folder) in the middle of the view. Each becomes its own media document in the board's folder (`Project.importFile`, or `importBytes` for a pasted picture, which is kept as a PNG), and its card goes where it was dropped or pasted: a picture's card takes the picture's shape under its title. Adding and placing is one undo step.
  - **Copy and paste:** Ctrl+C copies the selection (with what its groups hold and the connectors among it; a selected line with its ends), Ctrl+X cuts, Ctrl+D duplicates beside it, and Ctrl+V pastes where the mouse is, on this board or another, also in another window (the clip travels as text on the clipboard, `BoardClip`). Pasted things get new ids (`Project.pasteOnBoard`). A pasted connector keeps its relation unless this board already draws it; a card whose document isn't in the project is left out. Ctrl+V takes, in this order: a copied part of a board, files copied in a file manager, text (a text item), a picture. The floating bar has Copy and Duplicate; the right-click menu has Copy and Duplicate on a node and *Paste here* on the background.
  - **Connect:** drag a selected node's ⊕ handle onto another node. Between two artifacts this creates a relation (solid line), whose type you can change from the selection bar. Other connectors are dashed and visual only. Double-click a connector to label it.
  - **Connectors** are curved by default and coloured by relation type, with an arrowhead that grows with the line. A label shows where its line has room for it; the connectors of the hovered or selected card are drawn stronger, with their labels over the cards, on a stretch of the line clear of them. A selected connector's bar sets it curved or straight, its colour (or back to its type's), and removes its bends. Its handles pull out a bend from halfway along each stretch, drag a bend, or remove one with a double-click.
  - **Cards:** documents show their markdown and collapse to a title when zoomed out. Images, PDFs (first page), video (first frame), audio (a player), Kanbans and nested boards always render.
  - **Sharpness:** a card holding pictures, a PDF page, a Kanban or a board is told how many screen pixels a board unit takes, in powers of two (so it is drawn again only when that doubles or halves). Pictures are decoded at the size they show (`ScreenImage`: their box times that ratio, rounded up to a power of two of 256 pixels, never above the picture's own size), PDF pages rendered at it, and a nested board passes it on to its own cards. Pictures in pages and on Kanban cards are decoded at their shown size too. A video's first frame is still decoded at the video's size.
  - **Nested boards:** each has its own viewport, saved in the parent node's `view`. Double-click (or the selection bar) to enter one and pan, zoom or edit inside it. Esc or clicking outside leaves. A Kanban card goes in the same way and becomes the Kanban itself (columns, moving and adding cards), at the same board scale as its preview, until Esc or a click outside.
- **Kanban** (Kanban artifacts):
  - Columns scroll horizontally. Double-click a title to rename it, and use the ⋯ menu to add or delete a column.
  - Drag cards between and within columns; the insertion line shows where a card will land. Tree rows can be dropped in to add cards.
  - A column can be tied (column menu: *Tie to…* / *Untie*) to a status, a choice field's option, a type or a tag. It then shows every document with that value, and its header says which. *Columns from…* (view settings) makes one tied column per status of a type (scoping the board to that type), per option of a field, or per type; plain columns stay after them. The view settings set what tied columns draw from: a folder (at any depth), a type and/or a tag.
  - New Kanbans start from a template: *Priorities* (Now / Next / Later), *Questions* (Open / Leaning / Answered, the questions in the folder it is created in) or *Empty*.
  - "Add card" creates a new document (in the folder the board shows, else the Kanban's own folder) or adds an existing artifact.
  - A card that isn't a page shows it under its title: a picture, a PDF's first page, a video's first frame, an audio player, or a whiteboard or Kanban drawn small (not in a card inside such a preview, so previews never nest without end).
  - Cards show their status icon, title, the first paragraph, folder, tags, fields marked *on cards* (except the column's own), and open threads. Clicking a card opens it as a double-click does on a whiteboard: a document in a window over the Kanban, a folder, whiteboard or Kanban as the page. Right-click for *Open as the page*, the status moves, or to remove a card (from a tag or field column, that takes the value off; a status or type column has no remove). A tied column's header shows what it is tied to.
  - Kanbans embedded in documents or placed on whiteboards look as they do on their own page (the same headers and cards, read-only), scaled down to the width they have. On a whiteboard the columns fill the card's height, each showing the cards that fit, then "+N more"; in a document each shows up to five.
- **Editing markdown:** block editing and *Source* use re_editor, a code editor. It has markdown highlighting, line numbers (in Source), find/replace (Ctrl+F) and line moves (Alt+↑/↓), and it stays fast on long documents. Ctrl+Enter, Ctrl+S and Esc are reserved from its own bindings. When the `code` CLI is on PATH, a *VS Code* button opens the artifact's file in VS Code (through WSL remote), and saving there live-reloads in the app.
- **Media:** PDFs open in a full viewer (pdfrx, PDFium bundled). Video and audio play inline (video_player through fvp/libmdk, software decoding, because hardware-decoder probing crashes under WSL).
- **Side panel:** **Links** (typed relations in both directions with the block snippet at each end, backlinks, details), **Comments** (threads on the page, a block, or quoted words in a block; reply, resolve or reopen; `@claude`), and **Claude** (chat).
- **Search:** Ctrl+K (or Ctrl+P), with keyboard navigation. `#tag`, `status:open`, `type:idea` and field words (`priority:P1`, `milestone:"Vertical slice"`) filter (all must match; values are matched to how the schema spells them) and the other words search as usual; results show their tags. Alt+←/→ moves through history.
- **Import:** files go into the current artifact or the top level, and markdown can be split into a tree by headings.

**Undo:** every app action is one transaction in `stormcenter_core`'s journal, which records the previous bytes of each file it touches (writes, renames, moves to trash, copied imports). Ctrl+Z, Ctrl+Shift+Z and Ctrl+Y act on the project unless a text field has focus. Claude works in another process, so the app snapshots the small data files (items, relations, comments, boards, templates, tags.json) before each run and records whatever the run changed as one step, "Claude: <request>". Media files deleted by an agent aren't restored by undo; their artifacts still go to `.stormcenter/trash`.

**Trash:** each deletion is a folder in `.stormcenter/trash` (`<time>-<id>`) holding the files it moved, under their project paths, and `deleted.json`: what was deleted, its parent, and where its cards were (board nodes with their frame and connectors, Kanban columns and positions). `restoreFromTrash` moves the files back (refused if a path is taken again), puts the cards back on boards and Kanbans that still exist, and puts an artifact whose folder is gone at the top level; it is one undoable step. The project menu's Trash lists deletions to restore or delete for good, one or all (`deleteFromTrash`, `emptyTrash`, not undoable, confirmed first). MCP has `list_trash` and `restore_from_trash` only: no tool deletes for good. Deleting moves an artifact's file first, all or nothing: Windows will not move a file a program holds open, so a file still held after about a second of retries leaves the artifact and everything else as it was, with an error saying to close it. The app's own players and PDF views close the files of what it deletes before it does (`withMediaClosed`). If a file in the step being undone has changed since, the undo is refused and history is cleared, so no one's later work is silently overwritten.

**Live reload:** the app watches `items/`, `files/`, `boards/`, `relations/`, `comments/` and `templates/` one folder at a time, plus `tags.json` in the root, because Dart's recursive watch only reports the top level on Linux. Atomic writes arrive as moves from a temp file, so a move counts when its destination matters. An agent's edits appear within about 150 ms.

**Dev driver:** set `STORMCENTER_DRIVE=steps.json` to script the running app (open, tab, panel, palette (optionally with a query), showTag, link, tap on visible text, comment, chat, waitAgent, undo, wait, shot, exit; see `lib/dev/driver.dart`). Combined with `xvfb-run`, this gives headless screenshots for checking UI changes.

## Next: the redesign

Target model, agreed on 2026-12-10. The sections above describe the app as it is; this one says where it goes. No migration: old projects are not converted.

### One job per structure

| Structure | Job | Answers |
|---|---|---|
| **Folders** | Storage only | Where is this file? |
| **Links** | Meaning | What is this about, what depends on what, which answer shaped what? |
| **Types and statuses** | What a document is and where it stands, checked | Is this an open question, a decided idea? |
| **Fields** | The project's own values, typed | Which priority, milestone, area? |
| **Tags** | Free labels, coloured | Which themes does it touch? (`#combat`) |
| **Whiteboards** | Thinking spatially | How do these ideas fit together? |
| **Kanbans** | Order | What do I do first? |

A document lives in exactly one folder. It can sit on any number of whiteboards and Kanbans and carry any number of tags and links. Whiteboards and Kanbans are views of documents, never their containers.

### Kinds and containment

- Kinds: `folder`, `document` (markdown, was `note`), `board`, `kanban`, `web` (a web page: its `url`), and the media kinds `image`, `pdf`, `video`, `audio`, `file`.
- **Only folders contain.** `parent` is a folder id or null. `Project` refuses any other parent, so documents no longer have child documents: related documents are linked. The tree becomes a file browser and never shows relations.
- A document created from a whiteboard or a Kanban goes into the board's folder.

### Status becomes tags, then types and statuses

- The `status` field went away first, replaced by built-in tags (`#question`, `#answered`, `#parked`, `#decided`, `#dropped`).
- Tags couldn't say that a document is either open or answered, never both, nor which moves make sense, and the leftmost Kanban column decided when a document carried two. They were replaced by **types and statuses** with transitions, and by **fields** for the project's own values (see *Types, statuses and fields* above). Old projects aren't migrated.

### Ask and Answer

- **Ask**, on a document or on a selected block, creates a question (type `question`, status `open`) in the source's folder. It is linked to the source with a `questions` relation (question → document or block).
- **Answer**, on a question:
  - The answer is written in the question document itself, with the normal editor; *Mark answered* then moves the question to `answered`.
  - *Link what it shaped…* picks the document its answer shaped, linked question `shapes` → document. Several answers can shape one decision. A decision that would only repeat its answer isn't written: the answered question is the record. (The `answers` relation, decision → question, came first; it ran against the way the reasoning goes and was replaced. Old projects aren't migrated.)
  - Reopening moves it back to `open`.
  - `Project.answer` can also write the text under an `## Answer` heading. MCP has no answering tool: an agent writes the answer, links `shapes` and moves the status with `set_fields`, the type's transitions checking it.
- A question's page lists what it is about and what it shaped. A document's page lists its open questions.
- Core: `Project.ask`, `answer`, `reopen`, `questionsAbout`, `shapedBy`, `shapersOf`, `aboutOf`. **Done.**
- A whiteboard that folds answered questions leaves out each one that shaped a decided document with a card on it: the decision holds the design the answer led to, so its card stands for the question. An answer that only refined an idea keeps its own card.
- A whiteboard can **hide** cards by a search (`hide` in the board file, set with `Project.setBoardHide`, MCP `set_board_options`, or the whiteboard's View tab in the side panel, which *Hide cards…* in the board's menu opens, edited as filter rules): the cards of the documents it matches leave the board, now and whenever a change to a document's status, type, fields or tags makes it match, and their gaps close. Each is kept in `hidden` (its node, its frame and its connectors) and comes back when its document no longer matches, or the search changes: into that frame under what it holds (else where it was), with its connectors, under its old id when free. The board shows a chip, *Hiding … · N cards*, that opens the View tab. `read_board` says what a board hides.

### Kanban columns tied to values

- A column can optionally be **tied** to a value: a status (`status:open`), a type (`type:idea`), a choice field's option (`priority:P1`) or a tag (`combat`).
  - **Tied column:** shows every document carrying that value. Dropping a card in gives it the value: a status by its type's transitions (a refused move leaves the card where it was), a field value in place of the old one, a tag in place of the board's other column tags. A document matching two columns shows in the leftmost.
  - **Plain column:** cards are added by hand. Use these for an order that matters on this board only.
- Order within any column is saved on the board.
- A board can have a **scope** (a folder, a tag and/or a type), so tied columns only pull in matching documents.
- New Kanbans start from a template:
  - **Questions:** the folder's questions by status: Open / Leaning / Answered.
  - **Priority:** Now / Next / Later, plain.
  - **Empty.**

```json
{ "version": 2,
  "scope": { "folder": "f1...", "type": "question" },
  "columns": [
    { "id": "c1", "title": "Open",   "field": "status", "value": "open", "order": ["k3m9x2ab"] },
    { "id": "c2", "title": "Combat", "tag": "combat", "order": [] },
    { "id": "c3", "title": "Later",  "cards": ["zz11yy22"] } ] }
```

For a tied column, `order` only ranks cards: membership comes from the value. A plain column lists its `cards`. `set_kanban_columns` writes a tie after `#` in the title: `"Open #status:open"`, `"Combat #combat"`.

As built (`Project.readKanban` resolves the tied columns, so the app and the agent see the same cards):
- A card placed by hand in a plain column stays there, even if it matches a tied column. Moving it to a plain column leaves its values alone.
- Newly matching documents join the bottom of their tied column. A document outside the scope can't be dropped into a tied column; a scope tag is added on drop, and a plain document dropped on a board scoped to a type gets that type.
- Removing a card from a tag or field column takes the value off; a status or type column refuses (a typed document always has a status).
- Nothing disappears when columns change: tying a plain column gives its cards the value, untying keeps the current cards by hand, and deleting a plain column moves its cards to the first plain column left. Renaming a tag follows into columns and scope. **Done.**

### The whiteboard as the main surface

- **No home board.** It's too early to know how people will work, so the app opens nothing at first and you open a board yourself. Folders, tags, search and Kanbans stay in the sidebar.
- **Create on the board:** new document, ask a question about a card, link two cards with a connector (a relation, as today).
- **Drag a block out of a document card:** promotion made physical.
  1. The block (or heading section) becomes a new document in the source's folder. Its title is the heading, or the block's first line; the rest of the text is its body.
  2. The source keeps a link line `[[id|Title]]` where the block was.
  3. The new card lands where it was dropped, connected to its source by an `expands` relation.
- **Tags and colours on cards:**
  - Cards show their tag chips, and the card's accent is the colour of its first topic tag; the status is a badge.
  - A colour set on the card itself (stored as the node's `color`) overrides that, on this board only.
  - Right-click a card for tags, colour, Ask, and comments.
- **Comments on the whiteboard:**
  - Commenting on a document card opens a thread on that document, the same thread seen from its page. The card shows a badge with the count of open threads.
  - Commenting on the board itself pins a thread to a node (sticky, shape, text) or to a point. Pins are drawn as bubbles that move with their node, and they also show in the Comments panel.
  - `@claude` works in both, and the agent is given the board's content.

```json
{ "id": "t...", "artifact": "<board id>", "pin": { "node": "n4" }, "comments": [ … ] }
{ "id": "t...", "artifact": "<board id>", "pin": { "x": 120, "y": -40 }, "comments": [ … ] }
```

### What changes

| Area | Change |
|---|---|
| Core model | `note` becomes `document`; `status` removed; `parent` must be a folder; comment `pin`; Kanban v2 (tied columns, scope). |
| Core operations | Containment checks; promote creates in the source's folder; `ask`, `answer` and `reopen`; Kanban column resolution from tags; comment pins (removing a node keeps its threads, at the node's last position). |
| Importer | Each file becomes a folder holding the root document and one document per section. The root keeps embeds, so reading it in full gives the original back. |
| MCP | `status` arguments become tags; `ask_question` and `answer_question` tools; Kanban tools learn tied columns and scope; `comment` takes `node` or `x`/`y`; `get_tree` lists folders only. |
| Sidebar | Folders-only tree (dropping onto a document is refused); tag views replace the status tabs. |
| Document page | Status chip and the "Inside" list removed; *Add* only on folders; Answer flow and "Shaped" on questions; open questions listed on documents. |
| Kanban | Tied-column editor, scope, templates. |
| Whiteboard | Drag a block out, card tags and colours, comment pins and badges, Ask from a card. |
| Removed | Status everywhere, documents holding documents, "new … inside" a document. |

### Steps

1. Model: `document` kind, folders-only containment, status as tags with the built-in tags. Core, MCP, importer and app all change together. **Done.**
2. Ask and Answer, and the question page. **Done.**
3. Kanbans tied to tags, with scope and templates. **Done.**
4. Whiteboard as the main surface: card tags and colours, comment pins. **Done.**
5. Dragging blocks out of document cards on whiteboards. **Done.**

### Settled

- Dragging a block out leaves a link in the source, not an embed: the text really moves out.
- No home board for now (see above).

## Phases

1. **Core, importer and MCP server.** Done.
2. **Tree view, document view, relations panel, promotion, questions view.** Done.
3. **Whiteboard:** artifact cards, shapes, connectors becoming relations, nested boards. Done.
4. **Comments, `@claude` mentions, chat panel.** Done.
5. **Rich media (PDF, video, audio).** Done.
6. **Undo/redo and a per-user install.** Done.
7. **Kanban boards for prioritising, and a code editor for markdown (plus Open in VS Code).** Done.
8. **Folders, one creation dialog with a place picker, quick questions linked to documents, coloured and searchable tags.** Done.
9. **The redesign** (see *Next: the redesign*). Done.

## Open questions

- Connector ↔ relation policy (provisional rule above).
- Whether board edges between artifacts should appear automatically on every board where both ends are placed.
- Agent runs are undone as a whole (one step per run). Finer-grained agent undo would need Claude to open transactions through MCP.
- PDF text for the agent (today the LLM reads text and images only, by design).
