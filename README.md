# Brainstorm

A local tool for brainstorming that doesn't flatten thinking: ideas branch into a tree, link to each other with typed relations, get parked or marked as open questions, and get promoted from a section into their own page. A local Claude Code agent works on the same files through MCP.

Design and file format: [`docs/DESIGN.md`](docs/DESIGN.md).

## Layout

- `lib/`: the Flutter app (Linux desktop).
- `packages/brainstorm_core/`: the pure Dart model, the markdown importer and the MCP server. See its [README](packages/brainstorm_core/README.md).
- `brainstorm/`: the original flat notes of the game brainstorm.

## Run

```sh
flutter run -d linux -a /path/to/project      # or: open/create a project from the home screen
```

A project is a folder with a `project.yaml`. To turn flat markdown into one:

```sh
cd packages/brainstorm_core
dart run bin/brainstorm_import.dart --project ~/brainstorm-projects/game --name "Voxel game" ../../brainstorm
```

## Test

```sh
flutter test                                   # app widget tests
(cd packages/brainstorm_core && dart test)     # model, importer, watcher
```
