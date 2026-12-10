import 'dart:io';

import 'package:args/args.dart';
import 'package:stormcenter_core/stormcenter_core.dart';

void main(List<String> arguments) {
  final parser = ArgParser()
    ..addOption(
      'project',
      abbr: 'p',
      help: 'Project folder (created if missing).',
      mandatory: true,
    )
    ..addOption('name', help: 'Project name when creating it.')
    ..addOption(
      'parent',
      help: 'Artifact id to import under (default: top level).',
    )
    ..addOption(
      'split-depth',
      help: 'Deepest heading level split into its own artifact.',
      defaultsTo: '3',
    )
    ..addFlag('help', abbr: 'h', negatable: false);
  final ArgResults args;
  try {
    args = parser.parse(arguments);
  } on FormatException catch (e) {
    _usage(parser, e.message);
  }
  if (args.flag('help') || args.rest.isEmpty) _usage(parser, null);

  final root = args.option('project')!;
  final files = [
    for (final path in args.rest)
      if (FileSystemEntity.isDirectorySync(path))
        ...(Directory(path)
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.md'))
            .map((f) => f.path)
            .toList()
          ..sort())
      else
        path,
  ];

  try {
    final project = Project.isProject(root)
        ? Project.open(root)
        : Project.create(
            root,
            name:
                args.option('name') ??
                Directory(root).uri.pathSegments
                    .where((s) => s.isNotEmpty)
                    .last,
          );
    final report = importMarkdownFiles(
      project,
      files,
      parent: args.option('parent'),
      splitDepth: int.parse(args.option('split-depth')!),
    );
    stdout.writeln(
      'Imported ${files.length} file(s): ${report.created.length} artifacts, '
      '${report.relations.length} "highlights" relations.',
    );
    if (report.unmatched.isNotEmpty) {
      stdout.writeln('Favourites not matched to a block:');
      for (final u in report.unmatched) {
        stdout.writeln('  - $u');
      }
    }
  } on ProjectException catch (e) {
    stderr.writeln(e.message);
    exit(1);
  }
}

Never _usage(ArgParser parser, String? error) {
  if (error != null) stderr.writeln('$error\n');
  stderr.writeln(
    'Usage: stormcenter_import --project <dir> [--name <name>] <file.md|dir>...\n${parser.usage}',
  );
  exit(error == null ? 0 : 64);
}
