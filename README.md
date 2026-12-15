# Stormcenter

**A desktop brainstorming tool that keeps up with how ideas actually grow.** Ideas branch into a tree, link to each other with typed relations, carry a status and fields from their template, get ordered on Kanbans and laid out on whiteboards that can nest. Claude works on the same files, from the app's side panel or from Claude Code through MCP, and every change shows up live.

A project is a plain folder of markdown and JSON files: readable without the app, easy to diff, and happy to live in git next to the code it is about.

![A whiteboard map: frames per topic, cards with their status, tags and fields, and typed relations between them](docs/screenshots/whiteboard.png)

<sub>The screenshots show a made-up demo project, *Tidewright*.</sub>

## What's in it

### Documents

Each document is markdown with a template's fields beside it: status, priority, milestone, whatever the project tracks. Links between documents are typed (*expands*, *depends on*, *alternative to*, *questions*...), and the side panel shows them both ways, with the boards and Kanbans the document is on. Comments thread on a page or a block; mention `@claude` in one to hand Claude a task.

<details>
<summary>Screenshot: a document, its links and its comments</summary>

![A document with its tags, a table and links in its text, and its comment threads in the side panel](docs/screenshots/document.png)

</details>

### Kanbans and views

A Kanban orders documents in columns, tied to a status, a field value or a tag, so moving a card changes the document. Every Kanban can have several views: a board grouped by any field with swimlanes for a second one, a table with values edited in place, or a list, each with its own filter and sort.

<details>
<summary>Screenshots: swimlanes by milestone, and the same Kanban as a table</summary>

![A Kanban board with a swimlane per milestone, cards showing their priority, area and estimate](docs/screenshots/kanban-swimlanes.png)

![The same Kanban as a table, grouped by status, with its view settings in the side panel](docs/screenshots/kanban-table.png)

</details>

### Templates and rules

Templates are the kinds of document in a project: their fields, the values each field takes and their colours, what a new document starts with, and the text it starts from. Rules keep things honest: which statuses can follow which, number ranges, and fields that must be filled before a status. Claude goes through the same rules, so it can't skip a step either.

<details>
<summary>Screenshots: a template and its fields, and a status workflow</summary>

![A template page with its fields, and the Priority field open in the side panel with its coloured values](docs/screenshots/template.png)

![A status workflow drawn as a diagram: drag from one status to another to add a move](docs/screenshots/template-rule.png)

</details>

### Whiteboards and diagrams

Whiteboards hold document cards, sticky notes, frames, shapes, arrows, pictures, videos, PDFs, live web pages, Kanbans and other whiteboards, which open in place. A connector between two cards is a real relation between the documents. Flowcharts come in from Mermaid source.

<details>
<summary>Screenshot: a flowchart made from Mermaid</summary>

![A flowchart made from Mermaid source: shapes, a decision diamond and labelled arrows](docs/screenshots/diagram.png)

</details>

### Search

Ctrl+K finds anything, with filters as you type: `status:favoured,decided`, `type:task`, `priority:P1`, `#tag`, `OR` and parentheses.

<details>
<summary>Screenshot: the search palette</summary>

![The search palette filtering on a word and two statuses](docs/screenshots/search.png)

</details>

### And also

- **Questions** as documents of their own, open, leaning or answered, listed in their own tab, and answers that link to the decisions they shaped.
- **Tags** with colours, descriptions and groups.
- **Undo** for every action, Claude's runs from the app included, and a trash for everything deleted.
- **Live sync**: edits made on disk, by Claude Code, git or a text editor, appear right away.

## Install

On Linux:

```sh
tool/install.sh            # release build into ~/.local/share/stormcenter, launcher in ~/.local/bin
stormcenter [project-folder]
```

Stormcenter then appears in the app menu (and through WSLg, in the Windows Start menu).

On Windows, build it with Flutter and run `build\windows\x64\runner\Release\stormcenter.exe`:

```sh
flutter build windows --release
```

The Claude features in the app use your local `claude` CLI and its login.

## Run from source

```sh
flutter run -d linux -a /path/to/project      # or -d windows; or open/create a project from the home screen
```

A project is a folder with a `project.yaml`. To turn a folder of markdown notes into one:

```sh
cd packages/stormcenter_core
dart run bin/stormcenter_import.dart --project ~/stormcenter-projects/game --name "My game" path/to/notes
```

## Use

- **Open a project** from the home screen, or pass its folder on the command line.
- **The tree** on the left holds folders, documents, whiteboards and Kanbans. Drag to file things; right-click for more. The tabs above it list open questions, parked ideas, tags (with their groups) and templates.
- **New** makes a folder, a document from a template, a whiteboard (also from Mermaid), a Kanban, a web page or a question. Files and pictures dropped into a document or onto a whiteboard are copied into the project.
- **A document** has a button bar to tag it, ask a question about it, or link it to another document with a typed relation. Its fields are in the side panel.
- **Templates** (the Templates tab): click a field to edit it, with its values, in the side panel. A template's rules are listed under it in the tree.
- **Kanbans**: tabs for the views, *View settings* for grouping, swimlanes, sorting, filtering and what cards show.
- **Whiteboards**: the toolbar adds cards, notes, frames, shapes and lines; double-click a card to open it or to work inside a nested board; right-click the board to tidy it up or arrange it.
- **The side panel** on the right shows a document's fields and links, its comments, the settings of a view, and a chat with Claude.
- **Ctrl+K** searches, **Ctrl+Z** undoes and **Ctrl+Y** redoes.

## Claude Code

Claude Code can work in a project through the Stormcenter MCP server, from any folder, for instance the repository of the game the project is about. The app doesn't need to be running, but if it is, it shows the changes as they happen.

1. **Build the server.** `tool/install.sh` puts it in `~/.local/share/stormcenter/bin/stormcenter_mcp`. Or build it yourself:

   ```sh
   cd packages/stormcenter_core
   dart compile exe bin/stormcenter_mcp.dart -o build/stormcenter_mcp     # stormcenter_mcp.exe on Windows
   ```

2. **Add a `.mcp.json`** at the root of the folder you start Claude Code in. `command` is the full path to the server, and `--project` the project folder, either absolute or relative to that root.

   ```json
   {
     "mcpServers": {
       "stormcenter": {
         "type": "stdio",
         "command": "/home/you/.local/share/stormcenter/bin/stormcenter_mcp",
         "args": ["--project", "./docs/stormcenter/my-project"]
       }
     }
   }
   ```

   On Windows, write the path with forward slashes: `"command": "C:/Users/you/AppData/Local/Stormcenter/bin/stormcenter_mcp.exe"`.

   For yourself only, without a file in the repository: `claude mcp add stormcenter -- /path/to/stormcenter_mcp --project /path/to/project`.

3. **Install the skill**, which teaches Claude how to organise a project well: Kanbans, whiteboard layouts, glossaries and so on.

   ```sh
   cp -r docs/skill/stormcenter ~/.claude/skills/stormcenter      # for every project
   cp -r docs/skill/stormcenter .claude/skills/stormcenter        # or for this repository only
   ```

4. **Start Claude Code** in that folder and approve the `stormcenter` server when it asks (`/mcp` shows its state). Then ask in plain words, for example:
   - "Give me an overview of the Stormcenter project."
   - "Turn these notes into ideas and open questions, filed by topic."
   - "Make a Kanban of the tasks by status, with a swimlane per milestone."
   - "Lay out a whiteboard map of the world section, a frame per topic."

   The server's `guide` tool explains each of its tools. Nothing it deletes is lost: deletions go to the project's trash (project menu, *Trash*). Undo in the app covers Claude runs started from the app (the side panel or `@claude`), not edits made from Claude Code.

After you update Stormcenter, rebuild the server and put it where `command` points. On Windows, if the old `.exe` is in use, rename it aside first. Then replace the skill: delete the old `stormcenter` skill folder before copying, or `cp -r` puts the new one inside it.

## Repository

- `lib/`: the Flutter app.
- `packages/stormcenter_core/`: the pure Dart model, file format, undo journal, markdown importer and MCP server. See its [README](packages/stormcenter_core/README.md).
- `docs/DESIGN.md`: the design and the file format.
- `docs/skill/stormcenter/`: the Claude Code skill.
- `tool/install.sh`: builds and installs the app for the current user (Linux).

## Test

```sh
flutter test                                   # app widget tests
(cd packages/stormcenter_core && dart test)     # model, importer, MCP server, watcher
```
