import 'dart:io';

import 'package:args/args.dart';
import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:stormcenter_core/mcp.dart';
import 'package:dart_mcp/stdio.dart';

void main(List<String> arguments) {
  final parser = ArgParser()
    ..addOption('project', abbr: 'p', help: 'Project folder.', mandatory: true);
  final ArgResults args;
  try {
    args = parser.parse(arguments);
  } on FormatException catch (e) {
    stderr.writeln(
      '${e.message}\n\nUsage: stormcenter_mcp --project <dir>\n${parser.usage}',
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
  StormcenterMcpServer(stdioChannel(input: stdin, output: stdout), project);
}
