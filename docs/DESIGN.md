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
  tags.json                             colours chosen for tags (optional)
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
kind: document        # folder | document | board | kanban | image | pdf | video | audio | file
parent: "a1b2c3d4"    # the folder holding it, null for top level
order: 3.0            # sort key among siblings (fractional, so inserting never renumbers)
tags: ["cultures", "question"]
file: "files/k3m9x2ab.png"   # only for media kinds
created: "2026-12-10T12:00:00.000Z"
updated: "2026-12-10T12:00:00.000Z"
---
Markdown body…
```

The file name `<slug>--<id>.md` is just for readability. The frontmatter `id` is what counts, and the slug is refreshed when the title changes.

**Folders** (`kind: folder`) are the only containers: `parent` is a folder or null, and `Project` refuses anything else. Folders nest, and a folder's body is an optional description. Documents never contain documents; they relate through links and relations. New things go, unless you pick otherwise, into the folder you are looking at, else the folder holding what you are looking at (`Project.folderOf`), else the top level.

**Built-in tags** make deferred thinking visible: `question` (an open question), `answered`, `parked` (explicitly delayed), `decided` and `dropped` (title struck through). They have icons and default colours, and the app and the agent can list any of them across the whole project.

**Questions** are documents tagged `question`. Asked from a document, a question is created in that document's folder and linked to it with a `questions` relation (question → document), so the document's Links panel shows its open questions and the Questions list shows what each one is about. Parked ideas work the same way, tagged `parked`, with a `related` relation.

**Tags** are free text without `#`, spaces turned into `-`. Each tag has a colour: the one chosen in `tags.json`, else one picked from a fixed palette by hashing its name, so it never changes on its own:

```json
{"version": 1, "colors": {"combat": "#d9534f"}}
```

Colour changes and tag renames are journalled like any other write (undoable), `tags.json` is watched like the data folders, and the agent's undo snapshot includes it.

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

The type is free text. Suggested types: `related`, `expands`, `questions`, `answers`, `contradicts`, `depends-on`, `alternative-to`, `example-of`, `highlights`. The folder tree (`parent`) is storage and relations are the graph. Inline links are a third, implicit kind of edge (backlinks).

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
    { "id": "n4", "type": "sticky", "text": "…", "color": "yellow", "x": 200, "y": 300, "w": 160, "h": 160 }
  ],
  "edges": [ { "id": "e1", "from": "n1", "to": "n3", "label": "why?", "relation": "r9..." } ] }
```

- An `artifact` node renders that artifact: a markdown card, an image, a PDF page, a player, or **another board** with its own `view` (pan and zoom inside the node). Nested boards are rendered with a depth limit and cycle detection.
- **Connector policy (provisional):** an edge between two `artifact` nodes creates a real relation (`related` unless a type is given) and records its id in `relation`. Edges that touch free shapes or text are just drawing. Deleting the edge deletes the relation it created. Because `relation` is optional, this rule can change without a migration.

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

## Agent integration

### MCP server (`stormcenter_mcp --project <dir>`)

A stdio server. Before every call it reloads only the files whose mtime changed, so it always sees what the app wrote. Its tools:

| Area | Tools |
|---|---|
| Navigate | `project_overview`, `get_tree`, `search` (`tag:x` and `kind:x` filter; an empty query with `tag:question` lists every open question), `read_artifact` (images are returned as image content; embeds can be expanded) |
| Edit | `create_artifact` (folder, document, board or kanban), `update_artifact`, `edit_body` (exact-match replace), `move_artifact`, `delete_artifact` (to trash), `import_file` |
| Structure | `promote` (leaves an embed, or a plain link with `as_link`), `anchor_block`, `link`, `update_relation` (type or note), `unlink`, `list_relations` |
| Comments | `list_threads` (with where a thread is pinned), `comment` (on a whiteboard, `node` or `x`/`y` pins it), `resolve_thread` |
| Questions | `ask_question` (about a document or block, in its folder), `answer_question` (write the answer, point at a document that answers it, or both), `reopen_question` |
| Tags | `list_tags` (counts and colours), `set_tag_color`, `rename_tag` (with its colour and tied Kanban columns; onto a tag in use, it merges) |
| Boards | `read_board`, `place_on_board`, `connect_on_board`, `update_board_nodes`, `remove_from_board` |
| Kanban | `read_kanban`, `place_on_kanban` (add or move a card: column and position; into a tied column it swaps the tags), `remove_from_kanban`, `set_kanban_columns` (`"Open #question"` ties a column), `set_kanban_scope`; `create_artifact` takes a Kanban `template` |

Comments the agent writes are authored `claude`.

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

- **Toolbar:** project menu (open, new, recent, close), back/forward, undo/redo, search, New (folder, document, whiteboard, Kanban, question, parked idea), Import, and a toggle for the side panel.
- **Creating:** one dialog for everything, with an **In** picker (top level or any folder) that defaults as described under Folders. Questions and parked ideas also take optional details and an **About** document, prefilled with what is open; they don't open once created, so you keep reading.
- **Sidebar:**
  - **Tree:** folders and what they hold, from `parent`/`order`. Questions (open or answered) that are about something are left out: they show on what they are about and in the Questions tab. A question about nothing stays. Drag a row above or below another to reorder, or onto a folder to put it inside. Right-click a folder for a new folder, document, whiteboard or Kanban inside, or the empty space below the rows for one at the top level (an empty tree shows those four as buttons); any row for a question about it, rename, add tag, toggling the built-in tags, *Move to…* (any folder or the top level), and delete. Rows also drag onto whiteboards.
  - **Questions** and **Parked:** every document tagged `question` or `parked`, grouped by top-level folder, with what each is about (↳). *New question* / *Park an idea* at the top.
  - **Tags** (tag icon): every tag with its count and colour. Pick one to list what carries it; right-click to recolour, reset, or rename (renaming onto an existing tag merges them). Clicking a tag chip anywhere opens this tab on it.
- **Document:** breadcrumb (its folders), editable title, coloured tag chips, and buttons for *Tag* (autocompletes existing and built-in tags), *Ask* (a question linked to this document), *Link* and *Source*. Under the header, a question shows a bar with what it is about, *Mark answered* (the answer is written in the question's own body, in the editor) and *Link an answer…* (another document already answers it), what answers it, and *Reopen*; any other page lists the questions asked about it, open ones first. A folder also has *Add* (folder, document, whiteboard or Kanban inside) and shows its contents as cards above its description. The body is a list of rendered blocks:
  - Click a block to edit its markdown in place. Ctrl+Enter or clicking away saves, Esc cancels. The block's anchor is hidden while editing and put back on save.
  - Drag to select rendered text, within a block or across several (Ctrl+C copies). While a selection exists, a comment button takes the place of the ⋮⋮ handle in the margin of the block where the selection starts. It, *Comment* in the right-click menu, and Ctrl+Alt+M open a thread on that block quoting the selected words. Quoted words are highlighted in the document. Comments and chat replies are selectable too.
  - The hover menu (⋮⋮) has *Promote to document*, *Link this block to…*, *Copy link to block*, *Comment on this block*, *Ask a question about this block*, *Insert text below* and *Delete block*. Selected text can also be asked about (right-click → *Ask a question*): the question links to the block and quotes the words.
  - Embeds render inline, collapsible, with nested embeds collapsed. Embedded boards show a fitted preview, PDFs their first page, and video and audio a player. Clicking embedded text opens that artifact at that block.
  - Blocks show a badge for relations and one for open comment threads.
  - *Source* edits the whole body as raw markdown.
- **Whiteboard** (board artifacts):
  - **View:** wheel zooms around the cursor, and dragging the background pans (also middle or right drag).
  - **Select:** shift-drag draws a selection rectangle, and Ctrl+A selects everything.
  - **Edit:** drag to move, use the corner handle to resize, and Del to remove from the board (the artifact itself stays).
  - **Right-click** a card for Open, *Ask a question about it* (the question lands beside it, connected by its `questions` relation), *Comment on it…* (a thread on that document), its comments, tags and *Remove*. Right-click a sticky, shape or text, or an empty spot, for *Comment here* (a thread pinned there), new document or sticky.
  - **Cards** show their tag chips and a badge with their open threads. Their accent is the colour set on the card (selection bar swatches; stored as the node's `color`, this board only), else the colour of the first tag.
  - **Drag a block out:** a selected document card shows a ⋮⋮ handle beside each block. Dragging one out onto the board (`Project.promoteOntoBoard`) makes it a document in the source's folder, leaves a link in the source, and puts the new card where it was dropped, connected to its source by an `expands` relation. A heading takes its section. One undo step.
  - **Pinned comments** are bubbles that follow their node (or stay at their point); clicking one opens it in the Comments panel. A removed node leaves its threads pinned where it was.
  - **Tools:** new document (created in the board's folder), add an existing artifact, sticky, text, rectangle, ellipse and diamond. Double-clicking the background drops a sticky.
  - **Double-click** edits a node's text, opens an artifact, or enters a nested board.
  - **Connect:** drag a selected node's ⊕ handle onto another node. Between two artifacts this creates a relation (solid line), whose type you can change from the selection bar. Other connectors are dashed and visual only. Double-click a connector to label it.
  - **Cards:** documents show their markdown and collapse to a title when zoomed out. Images, PDFs (first page), video (first frame) and nested boards always render.
  - **Nested boards:** each has its own viewport, saved in the parent node's `view`. Double-click (or the selection bar) to enter one and pan, zoom or edit inside it. Esc or clicking outside leaves.
- **Kanban** (Kanban artifacts):
  - Columns scroll horizontally. Double-click a title to rename it, and use the ⋯ menu to add or delete a column.
  - Drag cards between and within columns; the insertion line shows where a card will land. Tree rows can be dropped in to add cards.
  - A column can be tied to a tag (column menu: *Tie to a tag…* / *Untie*). It then shows every document with that tag, and its tag chip sits next to its title. When a board has tied columns, a bar above them sets what they draw from: a folder (at any depth) and/or a tag.
  - New Kanbans start from a template: *Priorities* (Now / Next / Later), *Questions* (Open / Answered / Decided, tied, showing the folder it is created in) or *Empty*.
  - "Add card" creates a new document (in the folder the board shows, else the Kanban's own folder) or adds an existing artifact.
  - Cards show their state tag, title, the first paragraph, folder, tags, and open threads. Right-click to toggle built-in tags or remove a card (from a tied column, that removes its tag).
  - Kanbans embedded in documents or placed on whiteboards show a compact column summary.
- **Editing markdown:** block editing and *Source* use re_editor, a code editor. It has markdown highlighting, line numbers (in Source), find/replace (Ctrl+F) and line moves (Alt+↑/↓), and it stays fast on long documents. Ctrl+Enter, Ctrl+S and Esc are reserved from its own bindings. When the `code` CLI is on PATH, a *VS Code* button opens the artifact's file in VS Code (through WSL remote), and saving there live-reloads in the app.
- **Media:** PDFs open in a full viewer (pdfrx, PDFium bundled). Video and audio play inline (video_player through fvp/libmdk, software decoding, because hardware-decoder probing crashes under WSL).
- **Side panel:** **Links** (typed relations in both directions with the block snippet at each end, backlinks, details), **Comments** (threads on the page, a block, or quoted words in a block; reply, resolve or reopen; `@claude`), and **Claude** (chat).
- **Search:** Ctrl+K (or Ctrl+P), with keyboard navigation. `#tag` words filter by tag (all must match) and the other words search as usual; results show their tags. Alt+←/→ moves through history.
- **Import:** files go into the current artifact or the top level, and markdown can be split into a tree by headings.

**Undo:** every app action is one transaction in `stormcenter_core`'s journal, which records the previous bytes of each file it touches (writes, renames, moves to trash, copied imports). Ctrl+Z, Ctrl+Shift+Z and Ctrl+Y act on the project unless a text field has focus. Claude works in another process, so the app snapshots the small data files (items, relations, comments, boards, tags.json) before each run and records whatever the run changed as one step, "Claude: <request>". Media files deleted by an agent aren't restored by undo; their artifacts still go to `.stormcenter/trash`. If a file in the step being undone has changed since, the undo is refused and history is cleared, so no one's later work is silently overwritten.

**Live reload:** the app watches `items/`, `files/`, `boards/`, `relations/` and `comments/` one folder at a time, plus `tags.json` in the root, because Dart's recursive watch only reports the top level on Linux. Atomic writes arrive as moves from a temp file, so a move counts when its destination matters. An agent's edits appear within about 150 ms.

**Dev driver:** set `STORMCENTER_DRIVE=steps.json` to script the running app (open, tab, panel, palette (optionally with a query), showTag, link, tap on visible text, comment, chat, waitAgent, undo, wait, shot, exit; see `lib/dev/driver.dart`). Combined with `xvfb-run`, this gives headless screenshots for checking UI changes.

## Next: the redesign

Target model, agreed on 2026-12-10. The sections above describe the app as it is; this one says where it goes. No migration: old projects are not converted.

### One job per structure

| Structure | Job | Answers |
|---|---|---|
| **Folders** | Storage only | Where is this file? |
| **Links** | Meaning | What is this about, what answers or depends on what? |
| **Tags** | Cross-cutting categories, coloured | What kind of thing is this? (`#question`, `#combat`) |
| **Whiteboards** | Thinking spatially | How do these ideas fit together? |
| **Kanbans** | Order | What do I do first? |

A document lives in exactly one folder. It can sit on any number of whiteboards and Kanbans and carry any number of tags and links. Whiteboards and Kanbans are views of documents, never their containers.

### Kinds and containment

- Kinds: `folder`, `document` (markdown, was `note`), `board`, `kanban`, and the media kinds `image`, `pdf`, `video`, `audio`, `file`.
- **Only folders contain.** `parent` is a folder id or null. `Project` refuses any other parent, so documents no longer have child documents: related documents are linked. The tree becomes a file browser and never shows relations.
- A document created from a whiteboard or a Kanban goes into the board's folder.

### Status becomes tags

- The `status` field goes away. A few tags are built in, with default colours and special views: `#question`, `#answered`, `#parked`, `#decided`, `#dropped` (titles struck through).
- The Questions and Parked tabs become saved tag views. Any tag can be pinned to the sidebar the same way.

### Ask and Answer

- **Ask**, on a document or on a selected block, creates a document tagged `#question` in the source's folder. It is linked to the source with a `questions` relation (question → document or block).
- **Answer**, on a question:
  - The answer is written in the question document itself, with the normal editor; *Mark answered* then swaps `#question` for `#answered`.
  - *Link an answer…* picks an existing document that answers it, linked `answers` → the question, and marks it answered too.
  - Reopening swaps the tags back.
  - `Project.answer` can also write the text under an `## Answer` heading; Claude's `answer_question` uses that, the app does not.
- A question's page lists what it is about and what answers it. A document's page lists its open questions.
- Core: `Project.ask`, `answer`, `reopen`, `questionsAbout`, `answersTo`, `aboutOf`. **Done.**

### Kanban columns tied to tags

- A column can optionally be tied to a tag:
  - **Tied column:** shows every document with that tag. Dropping a card in adds the tag and removes the tags of the board's other tied columns. If a document carries two of the board's column tags, it shows in the leftmost one.
  - **Plain column:** cards are added by hand, as today. Use these for priorities: "Now" means now for this board only, so it must not become a tag.
- Order within any column is saved on the board.
- A board can have a **scope** (a folder and/or a tag), so tied columns only pull in matching documents.
- New Kanbans start from a template:
  - **Questions:** `#question` / `#answered` / `#decided`, tied.
  - **Priority:** Now / Next / Later, plain.
  - **Empty.**

```json
{ "version": 2,
  "scope": { "folder": "f1...", "tag": "combat" },
  "columns": [
    { "id": "c1", "title": "Open",     "tag": "question", "order": ["k3m9x2ab"] },
    { "id": "c2", "title": "Answered", "tag": "answered", "order": [] },
    { "id": "c3", "title": "Later",    "cards": ["zz11yy22"] } ] }
```

For a tied column, `order` only ranks cards: membership comes from the tag. A plain column lists its `cards`.

As built (`Project.readKanban` resolves the tied columns, so the app and the agent see the same cards):
- A card placed by hand in a plain column stays there, even if it carries a column tag. Moving it to a plain column leaves its tags alone.
- Newly tagged documents join the bottom of their tied column. A document outside the scope folder can't be dropped into a tied column, and a scope tag is added on drop.
- Nothing disappears when columns change: tying a plain column tags its cards, untying keeps the current cards by hand, and deleting a plain column moves its cards to the first plain column left. Renaming a tag follows into columns and scope. **Done.**

### The whiteboard as the main surface

- **No home board.** It's too early to know how people will work, so the app opens nothing at first and you open a board yourself. Folders, tags, search and Kanbans stay in the sidebar.
- **Create on the board:** new document, ask a question about a card, link two cards with a connector (a relation, as today).
- **Drag a block out of a document card:** promotion made physical.
  1. The block (or heading section) becomes a new document in the source's folder. Its title is the heading, or the block's first line; the rest of the text is its body.
  2. The source keeps a link line `[[id|Title]]` where the block was.
  3. The new card lands where it was dropped, connected to its source by an `expands` relation.
- **Tags and colours on cards:**
  - Cards show their tag chips, and the card's accent is the colour of its first tag.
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
| Document page | Status chip and the "Inside" list removed; *Add* only on folders; Answer flow and "Answered by" on questions; open questions listed on documents. |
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
