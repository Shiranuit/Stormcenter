import 'dart:io';

import 'package:args/args.dart';
import 'package:brainstorm_core/brainstorm_core.dart';
import 'package:brainstorm_core/mcp.dart';
import 'package:dart_mcp/stdio.dart';

void main(List<String> arguments) {
  final parser = ArgParser()
    ..addOption('project', abbr: 'p', help: 'Project folder.', mandatory: true);
  final ArgResults args;
  try {
    args = parser.parse(arguments);
  } on FormatException catch (e) {
    stderr.writeln(
      '${e.message}\n\nUsage: brainstorm_mcp --project <dir>\n${parser.usage}',
    );
    exit(64);
  }
  final Project project;
  try {
    project = Project.open(args.option('project')!);
  } on ProjectException catch (e) {
    stderr.writeln(e.message);
    exit(66);
  }
  BrainstormMcpServer(stdioChannel(input: stdin, output: stdout), project);
}
