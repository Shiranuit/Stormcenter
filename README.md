# Stormcenter

A local tool for brainstorming that doesn't flatten thinking: ideas branch into a tree, link to each other with typed relations, get parked or marked as open questions, get promoted from a section into their own page, and get laid out on whiteboards that can nest. A local Claude Code agent works on the same files through MCP: mention `@claude` in a comment or chat with it in the side panel.

Design and file format: [`docs/DESIGN.md`](docs/DESIGN.md).

## Layout

- `lib/`: the Flutter app (Linux desktop).
- `packages/stormcenter_core/`: the pure Dart model, the markdown importer and the MCP server. See its [README](packages/stormcenter_core/README.md).
- `tool/install.sh`: builds and installs the app for the current user.
- `brainstorm/`: the original flat notes of the game brainstorm.

## Install

```sh
tool/install.sh            # release build into ~/.local/share/stormcenter, launcher in ~/.local/bin
stormcenter [project-folder]
```

Stormcenter also appears in the app menu (and through WSLg, in the Windows Start menu). The Claude features use your local `claude` CLI and its login.

## Run from source

```sh
flutter run -d linux -a /path/to/project      # or: open/create a project from the home screen
```

A project is a folder with a `project.yaml`. To turn flat markdown into one:

```sh
cd packages/stormcenter_core
dart run bin/stormcenter_import.dart --project ~/stormcenter-projects/game --name "Voxel game" ../../brainstorm
```

## Use

- **Open a project** from the home screen, or pass its folder on the command line. A project is a plain folder of markdown and JSON files, so it can live in git next to your code.
- **The tree** on the left holds folders, documents, whiteboards and Kanbans. Drag to file things; right-click for more. The tabs above it list open questions, parked ideas, tags (with their groups) and templates.
- **New** makes a folder, a document from a template, a whiteboard (also from Mermaid), a Kanban, a web page or a question. Files and pictures dropped into a document or onto a whiteboard are copied into the project. **Ctrl+K** searches everything, with filters such as `type:idea` or `status:draft,done`.
- **A document** has fields from its template (status, priority, and so on), a markdown body, and buttons to tag it, ask a question about it, or link it to another document with a typed relation.
- **Templates** (the Templates tab) define the types of document: their fields, the values each field takes and their colours, what new documents start with, and rules: which moves between statuses are allowed, and which fields must be filled before a status. Click a field to edit it in the side panel.
- **Kanbans** order documents in columns, and each one can have several views: a board grouped by any field with swimlanes, a table, or a list, each with its own filter and sort (*View settings*).
- **Whiteboards** lay out documents, notes, shapes, arrows, pictures and live web pages. A whiteboard can sit inside another one.
- **The side panel** on the right shows a document's links, its comments, the settings of a view, and a chat with Claude. Mention `@claude` in a comment to hand it a task.
- **Undo** with Ctrl+Z and redo with Ctrl+Y. Changes made on disk (by Claude Code, git or an editor) show up live.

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
   - "Make a Kanban of the combat ideas by priority, with a swimlane per milestone."
   - "Lay out a whiteboard map of the world generation section."

   The server's `guide` tool explains each of its tools. Nothing it deletes is lost: deletions go to the project's trash (project menu, *Trash*). Undo in the app covers Claude runs started from the app (the side panel or `@claude`), not edits made from Claude Code.

After you update Stormcenter, rebuild the server and put it where `command` points. On Windows, if the old `.exe` is in use, rename it aside first. Then replace the skill: delete the old `stormcenter` skill folder before copying, or `cp -r` puts the new one inside it.

## Test

```sh
flutter test                                   # app widget tests
(cd packages/stormcenter_core && dart test)     # model, importer, watcher
```
