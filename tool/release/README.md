# Stormcenter

A desktop brainstorming tool: a tree of documents, typed links, whiteboards, Kanbans and comments, in a plain folder of files that Claude Code can work on through an MCP server.

## What's in this folder

| | |
|---|---|
| `app/` | The app. Run `stormcenter.exe` (Windows), `stormcenter` (Linux) or `stormcenter.app` (macOS). |
| `stormcenter_mcp` (`stormcenter_mcp.exe` on Windows) | The MCP server that lets Claude Code read and edit a Stormcenter project. |
| `skills/stormcenter/` | The Claude Code skill: how to organise a project well (Kanbans, whiteboard layouts, glossaries...). |
| `LICENSE` | MIT. |

Keep the folder somewhere stable, for example `C:\Tools\Stormcenter`, `~/.local/share/stormcenter` or `~/Applications/Stormcenter`: Claude Code configs will point into it.

## Run the app

- **Windows:** run `app\stormcenter.exe`. If SmartScreen warns about an unknown publisher, pick *More info*, then *Run anyway*.
- **Linux:** run `app/stormcenter [project-folder]`. It needs GTK 3 (installed on most desktops).
- **macOS:** the app isn't signed. Before the first run, clear the download quarantine, then open `app/stormcenter.app`:

  ```sh
  xattr -dr com.apple.quarantine /path/to/Stormcenter
  ```

Open or create a project from the home screen. A project is a folder with a `project.yaml`.

## Use it from Claude Code

Claude Code works in a project through the MCP server, from any folder: for instance the repository of the game the project is about. The app doesn't need to be running, but if it is, it shows the changes as they happen. Comments you leave in the app are read by Claude through the server, and its replies appear in the same threads.

1. **Add a `.mcp.json`** at the root of the folder you start Claude Code in. `command` is the full path to the server in this folder; `--project` is the Stormcenter project folder, absolute or relative to that root.

   ```json
   {
     "mcpServers": {
       "stormcenter": {
         "type": "stdio",
         "command": "C:/Tools/Stormcenter/stormcenter_mcp.exe",
         "args": ["--project", "./docs/stormcenter/my-project"]
       }
     }
   }
   ```

   On Windows, write the path with forward slashes, as above. On Linux and macOS: `"command": "/home/you/.local/share/stormcenter/stormcenter_mcp"`.

   For yourself only, without a file in the repository:

   ```sh
   claude mcp add stormcenter -- /path/to/Stormcenter/stormcenter_mcp --project /path/to/project
   ```

2. **Install the skill.** Copy `skills/stormcenter` into a skills folder:
   - `~/.claude/skills/stormcenter` (on Windows `%USERPROFILE%\.claude\skills\stormcenter`) for every project;
   - or `.claude/skills/stormcenter` in a repository, for that repository only.

3. **Start Claude Code** in that folder and approve the `stormcenter` server when it asks (`/mcp` shows its state). Then ask in plain words:
   - "Give me an overview of the Stormcenter project."
   - "Turn these notes into ideas and open questions, filed by topic."
   - "Make a Kanban of the tasks by status, with a swimlane per milestone."
   - "Go through the open comment threads and answer them."

   The server's `guide` tool explains each of its tools. Nothing it deletes is lost: deletions go to the project's trash (project menu, *Trash*).

## Updating

Replace this folder with the new release, then restart Claude Code so it starts the new server. On Windows, if `stormcenter_mcp.exe` is in use, close the Claude Code sessions using it (or rename the old file aside) first. Replace the skill too: delete the old `stormcenter` skill folder before copying the new one, or the copy lands inside it.
