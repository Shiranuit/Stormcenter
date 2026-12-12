import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Text cut to [maxLines] with an ellipsis that, when it is cut, shows
/// the whole of it as a tooltip on hover. For titles and names: a
/// column's, a card's, a row in the tree, a tag group.
///
/// Whether it is cut is read from the laid-out text when the pointer
/// comes over it, so it fits anywhere a [Text] does (no layout builder).
class ClippedText extends StatefulWidget {
  const ClippedText(this.text, {super.key, this.maxLines = 1, this.style, this.textAlign});

  final String text;
  final int maxLines;
  final TextStyle? style;
  final TextAlign? textAlign;

  @override
  State<ClippedText> createState() => _ClippedTextState();
}

class _ClippedTextState extends State<ClippedText> {
  final _text = GlobalKey();
  bool _cut = false;

  void _check() {
    final box = _text.currentContext?.findRenderObject();
    final cut = box is RenderParagraph && box.didExceedMaxLines;
    if (cut != _cut) setState(() => _cut = cut);
  }

  @override
  Widget build(BuildContext context) {
    final shown = Text(
      widget.text,
      key: _text,
      maxLines: widget.maxLines,
      overflow: TextOverflow.ellipsis,
      style: widget.style,
      textAlign: widget.textAlign,
    );
    return MouseRegion(
      onEnter: (_) => _check(),
      child: _cut
          // Manual: hover alone shows it; no gesture that would compete
          // with dragging a card.
          ? Tooltip(
              message: widget.text,
              triggerMode: TooltipTriggerMode.manual,
              waitDuration: const Duration(milliseconds: 400),
              child: shown,
            )
          : shown,
    );
  }
}
