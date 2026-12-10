# Brainstorm — design

A local tool for brainstorming that doesn't flatten thinking. Ideas branch, link to each other, get parked, get promoted into their own pages, and get laid out on whiteboards. A local Claude Code agent works on the same data as the user.

## Why

When you brainstorm in flat markdown files, every new question becomes a buried bullet. The same topic ends up split across several files with no link between them, and "let's come back to this" disappears. The unit of thought is the **idea**, not the file. Files, a tree, whiteboards and chat are all views of the same set of ideas and the links between them.

## Principles

- **Plain files are the source of truth.** One folder per project, readable and diffable without the app. Claude Code can still `grep` it.
- **The app is a viewer.** The Flutter app and the MCP server both read and write the folder through `brainstorm_core`. The app watches the folder and redraws when an agent changes something, so no running app is needed for the agent to work.
- **Ids, not paths.** Everything refers to everything else by id, so renaming or moving a file never breaks a link.
- **Single user for now.** Writes are atomic (temp file then rename) and there's no sync or CRDT layer.
- **The LLM works on text and images.** Video, audio and PDF are for display only.

## Repository layout

```
brainstorm/                     Flutter app (UI), phase 2+
packages/brainstorm_core/       pure Dart: model, file format, operations
  bin/brainstorm_import.dart    markdown importer CLI
  bin/brainstorm_mcp.dart       stdio MCP server CLI
docs/DESIGN.md                  this file
```

## Project folder format

```
my-project/
  project.yaml                          name, format version
  items/<slug>--<id>.md                 one file per artifact (every kind)
  files/<id>.<ext>                      payload of image / pdf / video / audio / file artifacts
  boards/<id>.board.json                payload of whiteboard artifacts
  relations/<id>.json                   one file per typed relation
  comments/<id>.json                    one file per comment thread
  .brainstorm/trash/                    deleted artifacts and their files (recoverable)
```

Each relation and each comment thread gets its own file, so the app and an agent writing at the same moment don't overwrite each other's changes.

### Artifacts

Every artifact, whatever its kind, is a markdown file with YAML frontmatter. For media and boards the markdown body is the description or notes the LLM reads, and the payload lives next to it.

```markdown
---
id: "k3m9x2ab"
title: "Culture regions"
kind: note            # note | board | image | pdf | video | audio | file
parent: "a1b2c3d4"    # null for top level: the tree is built from this field
order: 3.0            # sort key among siblings (fractional, so inserting never renumbers)
status: open          # open | question | parked | decided | dropped
tags: ["cultures"]
file: "files/k3m9x2ab.png"   # only for media kinds
created: "2026-12-10T12:00:00.000Z"
updated: "2026-12-10T12:00:00.000Z"
---
Markdown body…
```

The file name `<slug>--<id>.md` is just for readability. The frontmatter `id` is what counts, and the slug is refreshed when the title changes.

**Status** is what makes deferred thinking visible. `question` marks an unanswered question and `parked` marks something explicitly delayed. The app and the agent can list either across the whole project.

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
1. creates a new artifact (the title comes from the heading, the body is the section with its heading levels shifted up, and its parent is the source artifact),
2. replaces the section in the source with `![[newId|Title]]`,
3. retargets every relation or comment thread that pointed at an anchor inside the moved text.

Read with embeds expanded, the source looks the same as before. It now also has a real child in the tree. A promoted **list item** leaves a link (`- [[newId|Title]]`) instead of an embed, so the list stays a list.

### Importing flat markdown

`brainstorm_import` turns each file into a top-level artifact titled by its `#` heading. Every `##` and `###` section becomes a child artifact, with section numbering dropped (the tree order replaces it), and the parent keeps an embed where the section was. Read with `expand_embeds`, a root gives back the original document.

Sections titled "…favourites" are lists of picks from the rest of the brainstorm. Each pick's bold subject is matched to the block that discusses it (an exact match first, then a word-overlap heuristic that favours bold lead-ins) and linked with a `highlights` relation. The heuristic can pick the wrong block, so review these links in the UI.

### Relations

`relations/<id>.json`:

```json
{ "id": "r9...", "type": "depends-on",
  "from": { "artifact": "k3m9x2ab", "anchor": "x81mfa" },
  "to":   { "artifact": "p0q1r2s3" },
  "note": "optional free text", "created": "…" }
```

The type is free text. Suggested types: `related`, `expands`, `questions`, `answers`, `contradicts`, `depends-on`, `alternative-to`, `example-of`, `highlights`. The tree (`parent`) is containment and relations are the graph. Inline links are a third, implicit kind of edge (backlinks).

### Comments

`comments/<id>.json` holds one thread anchored to an artifact, and optionally to a block anchor:

```json
{ "id": "t...", "artifact": "k3m9x2ab", "anchor": "x81mfa", "resolved": false,
  "created": "…",
  "comments": [ { "id": "c...", "author": "user", "body": "@claude expand this", "created": "…" } ] }
```

`author` is `user` or `claude`.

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

## Agent integration

### MCP server (`brainstorm_mcp --project <dir>`)

A stdio server. Before every call it reloads only the files whose mtime changed, so it always sees what the app wrote. Its tools:

| Area | Tools |
|---|---|
| Navigate | `project_overview`, `get_tree`, `search` (an empty query with a status filter lists every open question or parked idea), `read_artifact` (images are returned as image content; embeds can be expanded) |
| Edit | `create_artifact`, `update_artifact`, `edit_body` (exact-match replace), `move_artifact`, `delete_artifact` (to trash), `import_file` |
| Structure | `promote`, `anchor_block`, `link`, `unlink`, `list_relations` |
| Comments | `list_threads`, `comment`, `resolve_thread` |
| Boards | `read_board`, `place_on_board`, `connect_on_board`, `update_board_nodes`, `remove_from_board` |

Comments the agent writes are authored `claude`.

### Agent runs from the app (phase 4)

The app launches the local CLI in streaming mode with the project's MCP server attached:

```
claude -p --input-format stream-json --output-format stream-json \
       --mcp-config <project>/.brainstorm/mcp.json [--resume <session>]
```

- **Chat panel:** one long-running session, with the events streamed into the UI.
- **`@claude` in a comment:** starts a run whose prompt contains the thread, the anchored block and the artifact's neighbours (parent, children, relations). The agent replies with the `comment` tool and edits through the other tools. The app's folder watcher shows those edits live.

## UI

The app is a Linux desktop build that runs under WSLg. It shows three panes:

- **Sidebar:** **Tree** (built from `parent`/`order`; drag a row above or below another to reorder, onto it to nest; right-click for new child, rename, status, move to top level, delete), **Questions** and **Parked** (every artifact with that status, grouped by top-level topic).
- **Document:** breadcrumb, editable title, status chip, tags, and buttons for *Child*, *Link* and *Source*. The body is a list of rendered blocks:
  - Click a block to edit its markdown in place. Ctrl+Enter or clicking away saves, Esc cancels. The block's anchor is hidden while editing and put back on save.
  - The hover menu (⋮⋮) has *Promote to artifact*, *Link this block to…*, *Copy link to block*, *Insert text below* and *Delete block*.
  - Embeds render inline and read-only, collapsible, with nested embeds collapsed. Clicking embedded text opens that artifact at that block.
  - Blocks with relations show a link badge.
  - Children the body doesn't embed or link are listed under **Inside**, so branches created from the tree or by an agent stay visible.
  - *Source* edits the whole body as raw markdown.
- **Relations panel:** typed relations in both directions, with the block snippet at each end (click to jump to that block, ✕ to remove), backlinks, and details.
- **Search:** Ctrl+K (or Ctrl+P), with keyboard navigation. Alt+←/→ moves through history.
- **Import:** files go into the current artifact or the top level, and markdown can be split into a tree by headings.

**Live reload:** the app watches `items/`, `files/`, `boards/`, `relations/` and `comments/` one folder at a time, because Dart's recursive watch only reports the top level on Linux. Atomic writes arrive as moves from a temp file, so a move counts when its destination matters. An agent's edits appear within about 150 ms.

**Still to come:** whiteboard canvas (phase 3), comment threads and the agent (phase 4), PDF/video/audio previews (phase 5), and undo (deletions already go to `.brainstorm/trash`).

**Dev driver:** set `BRAINSTORM_DRIVE=steps.json` to script the running app (open, tab, palette, link, wait, shot, exit; see `lib/dev/driver.dart`). Combined with `xvfb-run`, this gives headless screenshots for checking UI changes.

## Phases

1. **Core, importer and MCP server.** Done.
2. **Tree view, document view, relations panel, promotion, questions view.** Done.
3. Whiteboard: artifact cards, shapes, connectors becoming relations, nested boards.
4. Comments, `@claude` mentions, chat panel.
5. Rich media (PDF, video, audio).

## Open questions

- Connector ↔ relation policy (provisional rule above).
- Whether board edges between artifacts should appear automatically on every board where both ends are placed.
