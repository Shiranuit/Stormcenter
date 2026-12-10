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

## Test

```sh
flutter test                                   # app widget tests
(cd packages/stormcenter_core && dart test)     # model, importer, watcher
```
