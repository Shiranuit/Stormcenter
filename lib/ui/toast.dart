import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Small notices in the bottom-right corner, on the root overlay: see-through
/// until the pointer is over them, gone after [duration] (paused while
/// hovered), each with a close button. At most three show at once.
void showToast(
  BuildContext context,
  String message, {
  String? action,
  VoidCallback? onAction,
  Duration duration = const Duration(seconds: 3),
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay != null) showToastOn(overlay, message, action: action, onAction: onAction, duration: duration);
}

/// [showToast] on a given overlay, for callers without a context.
void showToastOn(
  OverlayState overlay,
  String message, {
  String? action,
  VoidCallback? onAction,
  Duration duration = const Duration(seconds: 3),
}) {
  var stack = _stacks[overlay];
  if (stack == null) {
    final created = stack = _ToastStack();
    _stacks[overlay] = created;
    overlay.insert(OverlayEntry(builder: (_) => _ToastHost(stack: created)));
  }
  stack.add(_Toast(message, action, onAction, duration));
}

final _stacks = Expando<_ToastStack>();

class _Toast {
  _Toast(this.message, this.action, this.onAction, this.duration);
  static var _next = 0;
  final id = _next++;
  final String message;
  final String? action;
  final VoidCallback? onAction;
  final Duration duration;
}

class _ToastStack extends ChangeNotifier {
  final items = <_Toast>[];

  void add(_Toast t) {
    // The same notice again (undoing several times) replaces the last one.
    if (items.isNotEmpty && items.last.message == t.message) items.removeLast();
    items.add(t);
    while (items.length > 3) {
      items.removeAt(0);
    }
    notifyListeners();
  }

  void remove(_Toast t) {
    if (items.remove(t)) notifyListeners();
  }
}

class _ToastHost extends StatelessWidget {
  const _ToastHost({required this.stack});
  final _ToastStack stack;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: stack,
    builder: (context, _) => Positioned(
      right: 16,
      // Above the whiteboard's zoom panel, which sits in that corner.
      bottom: 64,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final t in stack.items)
            Padding(
              key: ValueKey(t.id),
              padding: const EdgeInsets.only(top: 8),
              child: _ToastCard(toast: t, onClose: () => stack.remove(t)),
            ),
        ],
      ),
    ),
  );
}

class _ToastCard extends StatefulWidget {
  const _ToastCard({required this.toast, required this.onClose});
  final _Toast toast;
  final VoidCallback onClose;

  @override
  State<_ToastCard> createState() => _ToastCardState();
}

class _ToastCardState extends State<_ToastCard> {
  Timer? _timer;
  bool _hover = false;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _start(widget.toast.duration);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _shown = true);
    });
  }

  void _start(Duration d) {
    _timer?.cancel();
    _timer = Timer(d, widget.onClose);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final t = widget.toast;
    return MouseRegion(
      onEnter: (_) {
        _timer?.cancel();
        setState(() => _hover = true);
      },
      onExit: (_) {
        _start(const Duration(milliseconds: 1500));
        setState(() => _hover = false);
      },
      child: AnimatedSlide(
        offset: _shown ? Offset.zero : const Offset(0, 0.3),
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        child: AnimatedOpacity(
          opacity: !_shown
              ? 0
              : _hover
              ? 1
              : 0.65,
          duration: const Duration(milliseconds: 160),
          child: Material(
            color: dark ? const Color(0xFF2B2C34) : Colors.white,
            elevation: 6,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(color: dark ? const Color(0xFF4A4B56) : const Color(0xFFC9C9C2)),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(t.message, style: TextStyle(fontSize: 13, height: 1.4, color: scheme.onSurface)),
                      ),
                    ),
                    if (t.action != null)
                      TextButton(
                        onPressed: () {
                          widget.onClose();
                          t.onAction?.call();
                        },
                        child: Text(t.action!),
                      ),
                    IconButton(
                      tooltip: 'Close',
                      iconSize: 15,
                      visualDensity: VisualDensity.compact,
                      onPressed: widget.onClose,
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
