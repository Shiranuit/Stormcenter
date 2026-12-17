<p align="center"><img src="docs/logo/stormcenter.svg" width="128" alt="Stormcenter logo: a tornado lifting sticky notes"></p>

# Stormcenter

**A desktop brainstorming tool that keeps up with how ideas actually grow.** Ideas branch into a tree, link to each other with typed relations, carry a status and fields from their template, get ordered on Kanbans and laid out on whiteboards that can nest. Claude Code works on the same files through an MCP server, and every change shows up live.

A project is a plain folder of markdown and JSON files: readable without the app, easy to diff, and happy to live in git next to the code it is about.

![A whiteboard map: frames per topic, cards with their status, tags and fields, and typed relations between them](docs/screenshots/whiteboard.png)

<sub>The screenshots show a made-up demo project, *Tidewright*.</sub>

## What's in it

### Documents

Each document is markdown with a template's fields beside it: status, priority, milestone, whatever the project tracks. Links between documents are typed (*expands*, *depends on*, *alternative to*, *questions*...), and the side panel shows them both ways, with the boards and Kanbans the document is on. Comments thread on a page or a block, and Claude Code reads and answers them.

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
- **Undo** for every action, and a trash for everything deleted, Claude's deletions included.
- **Live sync**: edits made on disk, by Claude Code, git or a text editor, appear right away.

## Install

Download the zip for your system from the [latest release](https://github.com/Shiranuit/Stormcenter/releases/latest): Windows (x64), Linux (x64) or macOS (Apple silicon). Each holds:

- `app/`: the app;
- `stormcenter_mcp` (`.exe` on Windows): the MCP server for [Claude Code](#claude-code);
- `skills/stormcenter/`: the Claude Code skill;
- a `README.md` on running the app and setting up Claude Code.

Unzip it somewhere stable (Claude Code configs will point into it) and run `app/stormcenter` (`app\stormcenter.exe` on Windows, `app/stormcenter.app` on macOS). The builds aren't signed: on Windows, SmartScreen asks once (*More info*, *Run anyway*); on macOS, run `xattr -dr com.apple.quarantine /path/to/Stormcenter` before the first launch.

### From source

On Linux:

```sh
tool/install.sh            # release build into ~/.local/share/stormcenter, launcher in ~/.local/bin
stormcenter [project-folder]
```

Stormcenter then appears in the app menu (and through WSLg, in the Windows Start menu). On Windows or macOS, build it with Flutter (`flutter build windows --release`, or `macos`) and run `build\windows\x64\runner\Release\stormcenter.exe` (or `build/macos/Build/Products/Release/stormcenter.app`).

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
- **The side panel** on the right shows a document's fields and links, its comments, and the settings of a view.
- **Ctrl+K** searches, **Ctrl+Z** undoes and **Ctrl+Y** redoes.

## Claude Code

Claude Code works in a project through the Stormcenter MCP server, from any folder, for instance the repository of the game the project is about. The app doesn't need to be running, but if it is, it shows the changes as they happen. Comments are how you hand Claude work: leave them in the app, on a page, a block or a spot on a whiteboard, and Claude reads the threads through the server and answers in them.

1. **Get the server.** It is `stormcenter_mcp` (`stormcenter_mcp.exe` on Windows) in the [release zip](#install). From source, `tool/install.sh` puts it in `~/.local/share/stormcenter/bin/`, or build it yourself:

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
         "command": "/home/you/Stormcenter/stormcenter_mcp",
         "args": ["--project", "./docs/stormcenter/my-project"]
       }
     }
   }
   ```

   On Windows, write the path with forward slashes: `"command": "C:/Tools/Stormcenter/stormcenter_mcp.exe"`.

   For yourself only, without a file in the repository: `claude mcp add stormcenter -- /path/to/stormcenter_mcp --project /path/to/project`.

3. **Install the skill**, which teaches Claude how to organise a project well: Kanbans, whiteboard layouts, glossaries and so on. It is `skills/stormcenter` in the release zip, `docs/skill/stormcenter` in this repository.

   ```sh
   cp -r skills/stormcenter ~/.claude/skills/stormcenter      # for every project
   cp -r skills/stormcenter .claude/skills/stormcenter        # or for this repository only
   ```

4. **Start Claude Code** in that folder and approve the `stormcenter` server when it asks (`/mcp` shows its state). Then ask in plain words, for example:
   - "Give me an overview of the Stormcenter project."
   - "Turn these notes into ideas and open questions, filed by topic."
   - "Make a Kanban of the tasks by status, with a swimlane per milestone."
   - "Go through the open comment threads and answer them."

   The server's `guide` tool explains each of its tools. Nothing it deletes is lost: deletions go to the project's trash (project menu, *Trash*). Undo in the app covers your own edits, not Claude Code's.

After you update Stormcenter, put the new server where `command` points and restart Claude Code. On Windows, if the old `.exe` is in use, rename it aside first. Then replace the skill: delete the old `stormcenter` skill folder before copying, or `cp -r` puts the new one inside it.

## Repository

- `lib/`: the Flutter app.
- `packages/stormcenter_core/`: the pure Dart model, file format, undo journal, markdown importer and MCP server. See its [README](packages/stormcenter_core/README.md).
- `docs/DESIGN.md`: the design and the file format.
- `docs/skill/stormcenter/`: the Claude Code skill.
- `tool/install.sh`: builds and installs the app for the current user (Linux).
- `.github/workflows/release.yml`: on a `v*` tag, builds the Windows, Linux and macOS zips and attaches them to that release; `tool/release/README.md` is the README inside them.
- `tool/make_icons.py`: draws the logo (`docs/logo/stormcenter.svg`) and writes every app icon from it.

## Test

```sh
flutter test                                   # app widget tests
(cd packages/stormcenter_core && dart test)     # model, importer, MCP server, watcher
```

## License

[MIT](LICENSE). The bundled Inter and JetBrains Mono fonts are under the SIL Open Font License (`assets/fonts/*-OFL.txt`).
