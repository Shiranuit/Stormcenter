import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:webview_windows/webview_windows.dart';

import '../state/workspace.dart';
import 'clipped_text.dart';
import 'dialogs.dart' show defaultPlace;
import 'toast.dart';

/// Whether [path] is a web page (.html, .htm): shown live, as a link is.
bool isHtmlFile(String? path) {
  final lower = path?.toLowerCase() ?? '';
  return lower.endsWith('.html') || lower.endsWith('.htm');
}

/// The address of the file at [path], for a [WebPageView].
String fileAddress(String path) => Uri.file(path).toString();

/// Opens [url] in the system's browser.
Future<void> openInBrowser(String url) async {
  try {
    if (Platform.isWindows) {
      await Process.run('rundll32', ['url.dll,FileProtocolHandler', url]);
    } else if (Platform.isMacOS) {
      await Process.run('open', [url]);
    } else {
      await Process.run('xdg-open', [url]);
    }
  } on Object {
    // No browser to hand: nothing to do.
  }
}

/// Whether pages can be shown live here: Windows with the WebView2
/// runtime. Asked once.
Future<bool> get liveWebAvailable => _available ??= () async {
  if (!Platform.isWindows || Platform.environment.containsKey('FLUTTER_TEST')) return false;
  try {
    return await WebviewController.getWebViewVersion() != null;
  } on Object {
    return false;
  }
}();
Future<bool>? _available;

/// Live pages shown at once, at most: each is a browser of its own.
const _maxLive = 12;
var _live = 0;

/// Web page [url]: live where the platform can show it (WebView2 on
/// Windows), else (or when it fails) a card that opens it in the browser.
/// Not [interactive], it shows the page without taking the mouse.
class WebPageView extends StatefulWidget {
  const WebPageView({
    super.key,
    required this.url,
    this.title,
    this.interactive = true,
    this.controllerReady,
    this.onEscape,
  });
  final String url;
  final String? title;
  final bool interactive;

  /// Esc pressed in the page (which holds the keyboard while it is used).
  final VoidCallback? onEscape;

  /// Called with the live page's controller, once it shows the page.
  final void Function(WebviewController controller)? controllerReady;

  @override
  State<WebPageView> createState() => _WebPageViewState();
}

const _escapeMessage = 'stormcenter:escape';
const _escapeScript =
    "document.addEventListener('keydown', function (e) {"
    " if (e.key === 'Escape' && window.chrome && window.chrome.webview)"
    " window.chrome.webview.postMessage('$_escapeMessage'); }, true);";

class _WebPageViewState extends State<WebPageView> {
  WebviewController? _controller;
  StreamSubscription<dynamic>? _messages;
  bool _failed = false;
  bool _counted = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    if (!await liveWebAvailable || _live >= _maxLive) {
      if (mounted) setState(() => _failed = true);
      return;
    }
    _live++;
    _counted = true;
    final c = WebviewController();
    try {
      await c.initialize();
      await c.setPopupWindowPolicy(WebviewPopupWindowPolicy.sameWindow);
      // The page holds the keyboard: it tells when Esc is pressed.
      await c.addScriptToExecuteOnDocumentCreated(_escapeScript);
      _messages = c.webMessage.listen(
        (m) {
          if (m == _escapeMessage) widget.onEscape?.call();
        },
        // The page's own messages are none of ours.
        onError: (Object _) {},
      );
      await c.loadUrl(widget.url);
    } on Object {
      unawaited(c.dispose());
      if (mounted) setState(() => _failed = true);
      return;
    }
    if (!mounted) {
      unawaited(c.dispose());
      return;
    }
    setState(() => _controller = c);
    widget.controllerReady?.call(c);
  }

  @override
  void didUpdateWidget(WebPageView old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _controller?.loadUrl(widget.url);
  }

  @override
  void dispose() {
    if (_counted) _live--;
    _messages?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    if (_failed) return WebLinkCard(url: widget.url, title: widget.title);
    if (c == null) {
      return ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        child: const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }
    final view = Webview(c);
    // The same tree either way, so the page stays as it is when it starts
    // or stops taking the mouse.
    return IgnorePointer(ignoring: !widget.interactive, child: view);
  }
}

/// A web page as a card: its title and address, and a button that opens it
/// in the browser.
class WebLinkCard extends StatelessWidget {
  const WebLinkCard({super.key, required this.url, this.title});
  final String url;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final host = Uri.tryParse(url)?.host ?? url;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          Icon(Icons.public_rounded, size: 28, color: scheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClippedText(title ?? host, maxLines: 2, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                ClippedText(url, maxLines: 1, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            onPressed: () => openInBrowser(url),
            icon: const Icon(Icons.open_in_new_rounded, size: 16),
            label: const Text('Open in browser'),
          ),
        ],
      ),
    );
  }
}

/// A web page artifact opened: back, forward, reload, its address (edit it
/// to go elsewhere; *Keep this address* makes where you are its address),
/// then the page.
class WebBrowser extends StatefulWidget {
  const WebBrowser({super.key, required this.artifact});
  final Artifact artifact;

  @override
  State<WebBrowser> createState() => _WebBrowserState();
}

class _WebBrowserState extends State<WebBrowser> {
  final _address = TextEditingController();
  final _focus = FocusNode();
  WebviewController? _controller;
  String? _at;
  bool _canBack = false, _canForward = false;
  final _subs = <StreamSubscription<Object?>>[];

  @override
  void initState() {
    super.initState();
    _address.text = widget.artifact.url ?? '';
  }

  @override
  void didUpdateWidget(WebBrowser old) {
    super.didUpdateWidget(old);
    if (old.artifact.url != widget.artifact.url && !_focus.hasFocus) _address.text = widget.artifact.url ?? '';
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _address.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _ready(WebviewController c) {
    setState(() => _controller = c);
    _subs
      ..add(
        c.url.listen((u) {
          if (!mounted) return;
          setState(() => _at = u);
          if (!_focus.hasFocus) _address.text = u;
        }),
      )
      ..add(
        c.historyChanged.listen((h) {
          if (!mounted) return;
          setState(() {
            _canBack = h.canGoBack;
            _canForward = h.canGoForward;
          });
        }),
      );
  }

  void _go(String text) {
    final url = webAddress(text);
    if (url == null) {
      showToast(context, 'Not a web address: $text');
      return;
    }
    final c = _controller;
    if (c != null) {
      c.loadUrl(url);
    } else {
      _keep(url);
    }
  }

  void _keep(String url) {
    WorkspaceScope.read(context).mutate(label: 'Change address', (p) => p.updateArtifact(widget.artifact.id, url: url));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final saved = widget.artifact.url ?? '';
    // The browser adds a slash to a bare site; that is still the same page.
    String bare(String u) => u.endsWith('/') ? u.substring(0, u.length - 1) : u;
    final away = _at != null && bare(_at!) != bare(saved);
    final c = _controller;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(40, 4, 16, 8),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Back',
                onPressed: c != null && _canBack ? c.goBack : null,
                icon: const Icon(Icons.arrow_back_rounded, size: 18),
              ),
              IconButton(
                tooltip: 'Forward',
                onPressed: c != null && _canForward ? c.goForward : null,
                icon: const Icon(Icons.arrow_forward_rounded, size: 18),
              ),
              IconButton(
                tooltip: 'Reload',
                onPressed: c?.reload,
                icon: const Icon(Icons.refresh_rounded, size: 18),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _address,
                  focusNode: _focus,
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.public_rounded, size: 16, color: scheme.onSurfaceVariant),
                    prefixIconConstraints: const BoxConstraints(minWidth: 32),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(18)),
                  ),
                  onSubmitted: _go,
                ),
              ),
              if (away)
                TextButton(
                  onPressed: () => _keep(_at!),
                  child: const Text('Keep this address'),
                ),
              IconButton(
                tooltip: 'Open in browser',
                onPressed: () => openInBrowser(_at ?? saved),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
              ),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(40, 0, 16, 16),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: WebPageView(
                key: ValueKey('web-${widget.artifact.id}'),
                url: saved,
                title: widget.artifact.title,
                controllerReady: _ready,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Asks for a web address and a title, then makes a web page in [parent]
/// (default: where you are; [topLevel]: outside any folder) and, when
/// [open], opens it.
Future<Artifact?> newWebPageFlow(
  BuildContext context, {
  String? parent,
  bool topLevel = false,
  String? url,
  bool open = true,
}) async {
  final ws = WorkspaceScope.read(context);
  final asked = await showDialog<({String address, String title})>(
    context: context,
    builder: (_) => _AddressDialog(title: 'New web page', address: url, askTitle: true),
  );
  if (asked == null) return null;
  final text = asked.address;
  final name = asked.title.trim();
  final made = ws.mutate(
    label: 'New web page',
    (p) => p.createArtifact(
      title: name,
      kind: ArtifactKind.web,
      url: text,
      parent: topLevel ? null : parent ?? defaultPlace(p, ws.current),
    ),
  );
  if (made != null && open) ws.open(made.id);
  return made;
}

/// Asks for a web address (and nothing else), or null.
Future<String?> askWebAddress(BuildContext context) async {
  final asked = await showDialog<({String address, String title})>(
    context: context,
    builder: (_) => const _AddressDialog(title: 'Web page'),
  );
  if (asked == null) return null;
  final text = asked.address;
  final url = webAddress(text);
  if (url == null && context.mounted) showToast(context, 'Not a web address: $text');
  return url;
}

/// Asks for a web address, and a title when [askTitle]. Owns its
/// controllers, so they are disposed with the route rather than when
/// [showDialog] completes: the dialog still rebuilds during its exit
/// animation.
class _AddressDialog extends StatefulWidget {
  const _AddressDialog({required this.title, this.address, this.askTitle = false});
  final String title;
  final String? address;
  final bool askTitle;

  @override
  State<_AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<_AddressDialog> {
  late final _address = TextEditingController(text: widget.address);
  final _title = TextEditingController();

  @override
  void dispose() {
    _address.dispose();
    _title.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(context, (address: _address.text, title: _title.text));

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _address,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Address', hintText: 'https://…', isDense: true),
            onSubmitted: (_) => _done(),
          ),
          if (widget.askTitle) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _title,
              decoration: const InputDecoration(labelText: 'Title', hintText: 'Its site, if left empty', isDense: true),
              onSubmitted: (_) => _done(),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _done, child: const Text('Add')),
    ],
  );
}
