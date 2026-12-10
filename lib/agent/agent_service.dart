import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

enum ChatRole { user, assistant, tool, error, info }

class ChatEntry {
  ChatEntry(this.role, this.text, {this.detail, DateTime? at}) : at = at ?? DateTime.now();

  final ChatRole role;
  String text;

  /// Tool input or error details, shown collapsed.
  final String? detail;
  final DateTime at;

  factory ChatEntry.fromJson(Map<String, Object?> json) => ChatEntry(
    ChatRole.values.byName(json['role'] as String),
    json['text'] as String? ?? '',
    detail: json['detail'] as String?,
    at: DateTime.tryParse(json['at'] as String? ?? ''),
  );

  Map<String, Object?> toJson() => {
    'role': role.name,
    'text': text,
    if (detail != null) 'detail': detail,
    'at': at.toIso8601String(),
  };
}

class AgentException implements Exception {
  AgentException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Runs the local Claude Code CLI against the project through the
/// Stormcenter MCP server: a resumable chat, and replies to comment threads
/// that mention `@claude`.
class AgentService extends ChangeNotifier {
  AgentService(this.project) {
    _loadChat();
  }

  final Project project;

  /// Called after an agent run's changes were recorded as an undo step.
  VoidCallback? onRecorded;

  final chat = <ChatEntry>[];
  String? _sessionId;
  Process? _chatProcess;
  bool get chatRunning => _chatProcess != null || _preparing;
  bool _preparing = false;
  String? status;

  /// Threads Claude is currently replying to.
  final threadRuns = <String>{};
  final _threadProcesses = <String, Process>{};

  String get _agentDir => p.join(project.root, Project.stateDir, 'agent');

  static final mentionPattern = RegExp(r'(^|\s)@claude\b', caseSensitive: false);

  // ------------------------------------------------------------------ chat

  Future<void> send(String message, {Artifact? viewing}) async {
    if (chatRunning || message.trim().isEmpty) return;
    chat.add(ChatEntry(ChatRole.user, message.trim()));
    _preparing = true;
    notifyListeners();

    final context = viewing == null
        ? ''
        : '[The user is looking at "${viewing.title}" [${viewing.id}] (${viewing.kind.name}).]\n\n';
    final before = project.snapshot();
    final mark = project.undoMark;
    try {
      final process = await _start('$context${message.trim()}', resume: _sessionId);
      _chatProcess = process;
      _preparing = false;
      status = 'Thinking…';
      notifyListeners();
      final ok = await _consume(
        process,
        onSession: (id) => _sessionId = id,
        onEntry: (e) {
          chat.add(e);
          status = e.role == ChatRole.tool ? 'Working…' : 'Thinking…';
          notifyListeners();
        },
      );
      if (!ok && _chatProcess == null) chat.add(ChatEntry(ChatRole.info, 'Stopped.'));
    } on AgentException catch (e) {
      chat.add(ChatEntry(ChatRole.error, e.message));
    } finally {
      _chatProcess = null;
      _preparing = false;
      status = null;
      _record('Claude: ${_short(message)}', before, mark);
      _saveChat();
      notifyListeners();
    }
  }

  /// Makes whatever the run changed one undoable step.
  void _record(String label, Map<String, Uint8List> before, int mark) {
    project.refresh();
    if (project.recordSince(label, before, mark: mark) > 0) onRecorded?.call();
  }

  static String _short(String text) {
    final line = text.trim().split('\n').first;
    return line.length > 40 ? '${line.substring(0, 39)}…' : line;
  }

  void stop() {
    final process = _chatProcess;
    _chatProcess = null;
    process?.kill();
    notifyListeners();
  }

  void newConversation() {
    if (chatRunning) return;
    chat.clear();
    _sessionId = null;
    _saveChat();
    notifyListeners();
  }

  // --------------------------------------------------------------- threads

  /// Asks Claude to answer [thread] (it replies with the `comment` tool).
  Future<void> replyInThread(CommentThread thread) async {
    if (threadRuns.contains(thread.id)) return;
    final artifact = project.artifact(thread.artifact);
    if (artifact == null) return;
    threadRuns.add(thread.id);
    notifyListeners();

    final b = StringBuffer()
      ..writeln('You were mentioned (@claude) in comment thread ${thread.id} on "${artifact.title}" [${artifact.id}].');
    if (thread.anchor != null) {
      final doc = MarkdownDoc(artifact.body);
      final block = doc.blockByAnchor(thread.anchor!);
      if (block != null) {
        b
          ..writeln('The thread is attached to this block (^${thread.anchor}):')
          ..writeln('> ${stripAnchor(doc.blockText(block)).trim().replaceAll('\n', '\n> ')}');
      }
      if (thread.quote != null) {
        b.writeln('The comment is about these words in it: "${thread.quote!.replaceAll('\n', ' ')}"');
      }
    }
    if (artifact.kind == ArtifactKind.board) {
      b.writeln(
        thread.pin == null
            ? 'It is a whiteboard: call read_board first to see what is on it.'
            : 'It is a whiteboard and the thread is pinned on ${project.describePin(thread)}. '
                  'Call read_board first to see what is on and around it.',
      );
    }
    b.writeln('\nThread so far:');
    for (final c in thread.comments) {
      b.writeln('- ${c.author}: ${c.body}');
    }
    b.writeln(
      '\nDo what the latest comment asks using the Stormcenter tools (read the '
      'artifact and its neighbours first if you need context). Then reply in '
      'the thread with the `comment` tool (thread: ${thread.id}): a short answer, '
      'and say what you changed, linking artifacts as [[id|Title]].',
    );

    final before = project.snapshot();
    final mark = project.undoMark;
    try {
      final process = await _start(b.toString());
      _threadProcesses[thread.id] = process;
      final errors = <String>[];
      final ok = await _consume(
        process,
        onEntry: (e) {
          if (e.role == ChatRole.error) errors.add(e.text);
        },
      );
      if (!ok && errors.isNotEmpty) {
        project.refresh();
        project.comment(
          threadId: thread.id,
          author: 'claude',
          body: 'I could not finish: ${errors.last}',
        );
      }
    } on AgentException catch (e) {
      project.refresh();
      project.comment(threadId: thread.id, author: 'claude', body: 'I could not start: ${e.message}');
    } finally {
      _threadProcesses.remove(thread.id);
      threadRuns.remove(thread.id);
      _record('Claude: thread on ${_short(artifact.title)}', before, mark);
      notifyListeners();
    }
  }

  void stopThread(String threadId) {
    _threadProcesses.remove(threadId)?.kill();
    threadRuns.remove(threadId);
    notifyListeners();
  }

  // ------------------------------------------------------------- process

  Future<Process> _start(String prompt, {String? resume}) async {
    final mcp = await _mcpConfig();
    final claude = _claudeBinary();
    final model = Platform.environment['STORMCENTER_AGENT_MODEL'];
    final args = [
      '-p',
      prompt,
      '--output-format',
      'stream-json',
      '--verbose',
      '--mcp-config',
      mcp,
      '--strict-mcp-config',
      '--allowedTools',
      'mcp__stormcenter',
      // Changes go through the MCP tools so the app's model stays consistent.
      '--disallowedTools',
      'Bash',
      'Edit',
      'Write',
      'NotebookEdit',
      '--append-system-prompt',
      _systemPrompt(),
      if (model != null && model.isNotEmpty) ...['--model', model],
      if (resume != null) ...['--resume', resume],
    ];
    try {
      final process = await Process.start(claude, args, workingDirectory: project.root);
      // The CLI otherwise waits for piped input.
      unawaited(process.stdin.close());
      return process;
    } on ProcessException catch (e) {
      throw AgentException('Could not run Claude Code ($claude): ${e.message}');
    }
  }

  /// Streams events into [onEntry]. Returns whether the run succeeded.
  Future<bool> _consume(
    Process process, {
    void Function(String sessionId)? onSession,
    required void Function(ChatEntry entry) onEntry,
  }) async {
    final logDir = Directory(p.join(_agentDir, 'logs'))..createSync(recursive: true);
    final log = File(
      p.join(logDir.path, '${DateTime.now().toIso8601String().replaceAll(':', '-')}.jsonl'),
    ).openWrite();
    final stderrText = StringBuffer();
    final stderrDone = process.stderr.transform(utf8.decoder).forEach(stderrText.write);
    var success = false;
    String? resultError;

    await for (final line in process.stdout.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.trim().isEmpty) continue;
      log.writeln(line);
      final Map<String, Object?> event;
      try {
        event = (jsonDecode(line) as Map).cast();
      } catch (_) {
        continue;
      }
      switch (event['type']) {
        case 'system' when event['subtype'] == 'init':
          if (event['session_id'] case final String id) onSession?.call(id);
        case 'assistant':
          if (event['parent_tool_use_id'] != null) break;
          final content = (event['message'] as Map?)?['content'] as List? ?? const [];
          for (final c in content.cast<Map>()) {
            if (c['type'] == 'text' && (c['text'] as String).trim().isNotEmpty) {
              onEntry(ChatEntry(ChatRole.assistant, (c['text'] as String).trim()));
            } else if (c['type'] == 'tool_use' && c['name'] != 'ToolSearch') {
              // ToolSearch is the CLI loading tool schemas: not the user's concern.
              onEntry(
                ChatEntry(
                  ChatRole.tool,
                  _toolLabel(c['name'] as String? ?? 'tool', (c['input'] as Map?)?.cast() ?? const {}),
                  detail: const JsonEncoder.withIndent('  ').convert(c['input']),
                ),
              );
            }
          }
        case 'result':
          success = event['is_error'] != true && event['subtype'] == 'success';
          if (!success) resultError = event['result'] as String? ?? event['subtype'] as String?;
      }
    }
    final code = await process.exitCode;
    await stderrDone;
    await log.close();
    if (!success) {
      final message = resultError ?? (stderrText.isEmpty ? 'Claude Code exited with code $code' : stderrText.toString().trim());
      if (code != -15 && code != 143) onEntry(ChatEntry(ChatRole.error, message));
    }
    return success;
  }

  static String _toolLabel(String name, Map<String, Object?> input) {
    final short = name.replaceFirst('mcp__stormcenter__', '');
    final subject = input['title'] ?? input['query'] ?? input['heading'] ?? input['snippet'] ?? input['type'] ?? input['id'] ?? input['board'];
    final verb = switch (short) {
      'project_overview' => 'Looked at the project',
      'get_tree' => 'Read the tree',
      'search' => 'Searched',
      'read_artifact' => 'Read',
      'create_artifact' => 'Created',
      'update_artifact' => 'Updated',
      'edit_body' => 'Edited',
      'move_artifact' => 'Moved',
      'delete_artifact' => 'Deleted',
      'promote' => 'Promoted',
      'link' => 'Linked',
      'unlink' => 'Unlinked',
      'comment' => 'Commented',
      'place_on_board' => 'Placed on a board',
      'connect_on_board' => 'Connected on a board',
      'read_kanban' => 'Read a Kanban',
      'place_on_kanban' => 'Moved a card',
      'remove_from_kanban' => 'Removed a card',
      'set_kanban_columns' => 'Changed Kanban columns',
      _ => short.replaceAll('_', ' '),
    };
    return subject == null ? verb : '$verb: $subject';
  }

  String _systemPrompt() =>
      'You are the Stormcenter assistant, working inside the user\'s Stormcenter desktop app on the '
      'project "${project.name}". Everything lives behind the Stormcenter MCP tools: use them to read '
      'and change the project, never edit its files directly. The user sees your changes live. '
      'Keep replies short; the app already lists your tool calls. Put new documents in the folder they belong in '
      '(only folders hold things; relate documents with links), record unanswered questions as documents tagged question (linked to what they are about) and '
      'deferred ideas tagged parked. Mention artifacts as [[id|Title]]: the app renders those as links.';

  // ------------------------------------------------------------ binaries

  String _claudeBinary() {
    final env = Platform.environment['STORMCENTER_CLAUDE'];
    if (env != null && env.isNotEmpty) return env;
    final home = Platform.environment['HOME'] ?? '';
    final local = p.join(home, '.local', 'bin', 'claude');
    return File(local).existsSync() ? local : 'claude';
  }

  Future<String> _mcpConfig() async {
    final binary = await _mcpBinary();
    final file = File(p.join(project.root, Project.stateDir, 'mcp.json'));
    final config = {
      'mcpServers': {
        'stormcenter': {
          'type': 'stdio',
          'command': binary,
          'args': ['--project', project.root],
        },
      },
    };
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(config));
    return file.path;
  }

  /// The compiled MCP server: `$STORMCENTER_MCP`, or one built from this
  /// repository's sources into `~/.local/share/stormcenter/bin`, rebuilt
  /// when the sources are newer.
  Future<String> _mcpBinary() async {
    final env = Platform.environment;
    final override = env['STORMCENTER_MCP'];
    if (override != null && File(override).existsSync()) return override;

    final dataHome = env['XDG_DATA_HOME'] ?? p.join(env['HOME'] ?? '', '.local', 'share');
    final target = File(p.join(dataHome, 'stormcenter', 'bin', 'stormcenter_mcp'));
    final source = _coreSources();
    if (target.existsSync() && (source == null || !_newerThan(source, target.lastModifiedSync()))) {
      return target.path;
    }
    if (source == null) {
      throw AgentException(
        'Cannot find the Stormcenter MCP server. Set STORMCENTER_MCP to the path of a compiled stormcenter_mcp.',
      );
    }
    status = 'Building the Stormcenter tools for Claude…';
    notifyListeners();
    target.parent.createSync(recursive: true);
    final dart = env['STORMCENTER_DART'] ?? 'dart';
    final ProcessResult result;
    try {
      result = await Process.run(
        dart,
        ['compile', 'exe', 'bin/stormcenter_mcp.dart', '-o', target.path],
        workingDirectory: source,
      );
    } on ProcessException catch (e) {
      throw AgentException('Could not build the MCP server with "$dart": ${e.message}');
    }
    if (result.exitCode != 0) {
      throw AgentException('Building the MCP server failed:\n${result.stderr}${result.stdout}');
    }
    return target.path;
  }

  /// `packages/stormcenter_core`, found from the running app or the cwd.
  static String? _coreSources() {
    final starts = [p.dirname(Platform.resolvedExecutable), Directory.current.path];
    for (final start in starts) {
      var dir = start;
      for (var i = 0; i < 8; i++) {
        final candidate = p.join(dir, 'packages', 'stormcenter_core');
        if (File(p.join(candidate, 'bin', 'stormcenter_mcp.dart')).existsSync()) return candidate;
        final parent = p.dirname(dir);
        if (parent == dir) break;
        dir = parent;
      }
    }
    return null;
  }

  static bool _newerThan(String source, DateTime built) {
    for (final sub in ['lib', 'bin', 'pubspec.yaml']) {
      final entity = FileSystemEntity.typeSync(p.join(source, sub));
      if (entity == FileSystemEntityType.file) {
        if (File(p.join(source, sub)).lastModifiedSync().isAfter(built)) return true;
      } else if (entity == FileSystemEntityType.directory) {
        for (final f in Directory(p.join(source, sub)).listSync(recursive: true).whereType<File>()) {
          if (f.lastModifiedSync().isAfter(built)) return true;
        }
      }
    }
    return false;
  }

  // --------------------------------------------------------- persistence

  File get _chatFile => File(p.join(_agentDir, 'chat.json'));

  void _loadChat() {
    try {
      final json = jsonDecode(_chatFile.readAsStringSync()) as Map;
      _sessionId = json['session'] as String?;
      chat.addAll([
        for (final e in (json['entries'] as List? ?? const [])) ChatEntry.fromJson((e as Map).cast()),
      ]);
    } catch (_) {
      // No conversation yet.
    }
  }

  void _saveChat() {
    try {
      _chatFile.parent.createSync(recursive: true);
      _chatFile.writeAsStringSync(
        jsonEncode({
          'session': _sessionId,
          'entries': [for (final e in chat.length > 300 ? chat.sublist(chat.length - 300) : chat) e.toJson()],
        }),
      );
    } on FileSystemException {
      // Chat history is a convenience.
    }
  }

  @override
  void dispose() {
    _chatProcess?.kill();
    for (final process in _threadProcesses.values) {
      process.kill();
    }
    super.dispose();
  }
}
