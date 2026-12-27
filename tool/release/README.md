# Stormcenter

A desktop brainstorming tool: a tree of documents, typed links, whiteboards, Kanbans and comments, in a plain folder of files that AI agents (Claude Code, Codex, Antigravity, any MCP client) work on through an MCP server.

## What's in this folder

| | |
|---|---|
| `app/` | The app. Run `stormcenter.exe` (Windows), `stormcenter` (Linux) or `stormcenter.app` (macOS). |
| `stormcenter_mcp` (`stormcenter_mcp.exe` on Windows) | The MCP server that lets an AI agent read and edit a Stormcenter project. |
| `skills/stormcenter/` | The agent skill (Claude Code, Codex, Antigravity): how to organise a project well (Kanbans, whiteboard layouts, glossaries...). |
| `LICENSE` | MIT. |

Keep the folder somewhere stable, for example `C:\Tools\Stormcenter`, `~/.local/share/stormcenter` or `~/Applications/Stormcenter`: agent configs will point into it.

## Run the app

- **Windows:** run `app\stormcenter.exe`. If SmartScreen warns about an unknown publisher, pick *More info*, then *Run anyway*.
- **Linux:** run `app/stormcenter [project-folder]`. It needs GTK 3 (installed on most desktops).
- **macOS:** the app isn't signed. Before the first run, clear the download quarantine, then open `app/stormcenter.app`:

  ```sh
  xattr -dr com.apple.quarantine /path/to/Stormcenter
  ```

Open or create a project from the home screen. A project is a folder with a `project.yaml`.

## Use it from an AI agent

Any agent that speaks MCP can work in a project through the Stormcenter MCP server: Claude Code, OpenAI Codex, Google Antigravity, or another MCP client. It works from any folder, for instance the repository of the game the project is about. The app doesn't need to be running, but if it is, it shows the changes as they happen. Comments are how you hand the agent work: leave them in the app, on a page, a block or a spot on a whiteboard, and the agent reads the threads through the server and answers in them.

1. **Get the server.** It is `stormcenter_mcp` (`stormcenter_mcp.exe` on Windows) in this folder.

2. **Connect your agent** to it, as below. Every agent runs the same command: the full path to the server, then `--project` and the project folder. Use absolute paths unless the agent's section says otherwise, and forward slashes on Windows (`C:/Tools/Stormcenter/stormcenter_mcp.exe`).

3. **Install the skill**, which teaches the agent how to organise a project well: Kanbans, whiteboard layouts, glossaries and so on. It is the `skills/stormcenter` folder here; copy it into the agent's skills folder, given below. Claude Code, Codex and Antigravity read the same skill format.

4. **Start the agent** and check that the `stormcenter` server is connected (`/mcp` in Claude Code, Codex and the Antigravity CLI). Then ask in plain words, for example:
   - "Give me an overview of the Stormcenter project."
   - "Turn these notes into ideas and open questions, filed by topic."
   - "Make a Kanban of the tasks by status, with a swimlane per milestone."
   - "Go through the open comment threads and answer them."

   The server's `guide` tool explains each of its tools. Nothing it deletes is lost: deletions go to the project's trash (project menu, *Trash*). Undo in the app covers your own edits, not the agent's.

### Claude Code

**Server:** a `.mcp.json` at the root of the folder you start Claude Code in. Here `--project` may also be relative to that root.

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

Or for yourself only, without a file in the repository: `claude mcp add stormcenter -- /path/to/stormcenter_mcp --project /path/to/project`. Claude Code asks you to approve a server from `.mcp.json` the first time.

**Skill:** `~/.claude/skills/stormcenter` for every project, or `.claude/skills/stormcenter` in a repository.

### Codex

**Server:** add it from the command line, which writes it to `~/.codex/config.toml`:

```sh
codex mcp add stormcenter -- /path/to/stormcenter_mcp --project /path/to/project
```

Or write it yourself, in `~/.codex/config.toml`, or in `.codex/config.toml` in a project you trust for that project only:

```toml
[mcp_servers.stormcenter]
command = "/home/you/Stormcenter/stormcenter_mcp"
args = ["--project", "/home/you/game/docs/stormcenter/my-project"]
```

The Codex CLI, IDE extension and desktop app share this configuration.

**Skill:** `~/.agents/skills/stormcenter` for every project, or `.agents/skills/stormcenter` in a repository.

### Antigravity

**Server:** in the IDE, open the agent panel's **…** menu, then **MCP Servers**, **Manage MCP Servers** and **View raw config**. In the app, it is under **Plugins**, **Installed**, **MCP Servers**. Either way it is an `mcp_config.json`: `~/.gemini/config/mcp_config.json` for every project, or `.agents/mcp_config.json` in a workspace.

```json
{
  "mcpServers": {
    "stormcenter": {
      "command": "/home/you/Stormcenter/stormcenter_mcp",
      "args": ["--project", "/home/you/game/docs/stormcenter/my-project"]
    }
  }
}
```

From the CLI: `agy mcp add stormcenter -- /path/to/stormcenter_mcp --project /path/to/project`, then `/mcp` reloads it.

**Skill:** `~/.gemini/config/skills/stormcenter` for every project, or `.agents/skills/stormcenter` in a workspace. A repository's `.agents/skills/stormcenter` serves Codex and Antigravity both.

### Other agents

Any MCP client that can start a local (stdio) server works: give it the server's path as the command and `--project /path/to/project` as its arguments. If it reads skills (`SKILL.md` folders), give it `skills/stormcenter`; if not, the server's own instructions and its `guide` tool still explain how a project works.

## Updating

Replace this folder with the new release, then restart your agent so it starts the new server. On Windows, if `stormcenter_mcp.exe` is in use, close the agents using it (or rename the old file aside) first. Replace the skill too: delete the old `stormcenter` skill folder before copying the new one, or the copy lands inside it.
