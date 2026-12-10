# stormcenter_core

The file-backed data model behind Stormcenter, plus two CLIs. The format and the reasons behind it are in [`docs/DESIGN.md`](../../docs/DESIGN.md).

The library is pure Dart (`package:stormcenter_core/stormcenter_core.dart`), so the Flutter app can use it directly. The MCP server lives in a separate library (`package:stormcenter_core/mcp.dart`), so the app doesn't depend on `dart_mcp`.

## Import flat markdown

```sh
dart run bin/stormcenter_import.dart --project ~/stormcenter-projects/game --name "Voxel game" ../../brainstorm
```

Creates the project if it doesn't exist. Each `.md` file becomes a tree split at `##`/`###`, and "favourites" sections are linked to the blocks they pick.

## MCP server

```sh
dart compile exe bin/stormcenter_mcp.dart -o build/stormcenter_mcp
claude mcp add stormcenter -- "$PWD/build/stormcenter_mcp" --project ~/stormcenter-projects/game
```

A stdio server with 23 tools: navigation, editing, promotion, relations, comments and whiteboards. Before every call it reloads only the files that changed on disk.

## Tests

```sh
dart test
```
