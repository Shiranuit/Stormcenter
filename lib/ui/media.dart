import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:video_player/video_player.dart';

/// Full PDF viewer (scrolls and zooms on its own).
class PdfFullView extends StatelessWidget {
  const PdfFullView({super.key, required this.path});
  final String path;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainer,
    child: PdfViewer.file(
      path,
      params: PdfViewerParams(
        backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
      ),
    ),
  );
}

/// First page of a PDF, for cards and embeds.
class PdfThumbnail extends StatelessWidget {
  const PdfThumbnail({super.key, required this.path, this.page = 1});
  final String path;
  final int page;

  @override
  Widget build(BuildContext context) => PdfDocumentViewBuilder.file(
    path,
    builder: (context, document) => document == null
        ? const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
        : PdfPageView(
            document: document,
            pageNumber: page.clamp(1, document.pages.length),
            maximumDpi: 110,
            backgroundColor: Colors.white,
          ),
    errorBuilder: (context, error, stack) => Center(
      child: Icon(Icons.picture_as_pdf_outlined, color: Theme.of(context).colorScheme.error),
    ),
  );
}

/// Video or audio player with play/pause, seek, time and volume. Audio
/// files show just the controls.
class MediaPlayer extends StatefulWidget {
  const MediaPlayer({
    super.key,
    required this.path,
    required this.audioOnly,
    this.controls = true,
    this.fill = false,
    this.wrapBar,
  });

  final String path;
  final bool audioOnly;

  /// The control bar under the picture; without, a play button over it
  /// and a thin bar for how far it has played.
  final bool controls;

  /// Fills the box it is given (a whiteboard card): the picture takes what
  /// the control bar leaves.
  final bool fill;

  /// Wraps the control bar (a whiteboard lets presses through to it).
  final Widget Function(Widget bar)? wrapBar;

  @override
  State<MediaPlayer> createState() => _MediaPlayerState();
}

class _MediaPlayerState extends State<MediaPlayer> {
  late final VideoPlayerController _controller = VideoPlayerController.file(File(widget.path));
  Object? _error;

  /// The volume set (0 to 1), and whether it is muted.
  double _volume = 1;
  bool _muted = false;

  void _setVolume(double volume, {required bool muted}) {
    setState(() {
      _volume = volume;
      _muted = muted;
    });
    _controller.setVolume(muted ? 0 : volume);
  }

  @override
  void initState() {
    super.initState();
    _controller.initialize().then((_) {
      // Decode a first frame so a paused video is not a black box.
      _controller.seekTo(const Duration(milliseconds: 1));
      if (mounted) setState(() {});
    }, onError: (Object e) {
      if (mounted) setState(() => _error = e);
    });
    _controller.addListener(_tick);
  }

  void _toggle() {
    final value = _controller.value;
    if (!value.isInitialized) return;
    if (value.isPlaying) {
      _controller.pause();
    } else {
      if (value.position >= value.duration) _controller.seekTo(Duration.zero);
      _controller.play();
    }
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_tick);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Text('Cannot play this file: $_error', style: TextStyle(color: scheme.error, fontSize: 12.5)),
      );
    }
    final value = _controller.value;
    final ready = value.isInitialized;

    final toggle = _toggle;

    final silent = _muted || _volume == 0;
    final mute = IconButton(
      tooltip: silent ? 'Unmute' : 'Mute',
      onPressed: () => _setVolume(_volume == 0 ? 1 : _volume, muted: !silent),
      icon: Icon(
        silent
            ? Icons.volume_off_rounded
            : _volume < 0.5
            ? Icons.volume_down_rounded
            : Icons.volume_up_rounded,
      ),
    );
    final Widget controls = LayoutBuilder(
      builder: (context, box) => Row(
        children: [
          IconButton(
            tooltip: value.isPlaying ? 'Pause' : 'Play',
            onPressed: !ready ? null : toggle,
            icon: Icon(value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
          ),
          Text(_fmt(value.position), style: const TextStyle(fontSize: 12, fontFeatures: [FontFeature.tabularFigures()])),
          Expanded(
            child: Slider(
              value: ready && value.duration.inMilliseconds > 0
                  ? (value.position.inMilliseconds / value.duration.inMilliseconds).clamp(0.0, 1.0)
                  : 0,
              onChanged: !ready
                  ? null
                  : (v) => _controller.seekTo(
                      Duration(milliseconds: (v * value.duration.inMilliseconds).round()),
                    ),
            ),
          ),
          Text(_fmt(value.duration), style: const TextStyle(fontSize: 12, fontFeatures: [FontFeature.tabularFigures()])),
          const SizedBox(width: 4),
          mute,
          // The volume, when there is room for it.
          if (box.maxWidth >= 380)
            SizedBox(
              width: 90,
              child: Tooltip(
                message: 'Volume',
                child: Slider(
                  value: silent ? 0 : _volume,
                  onChanged: (v) => _setVolume(v, muted: false),
                ),
              ),
            ),
          const SizedBox(width: 4),
        ],
      ),
    );
    final bar = widget.wrapBar?.call(controls) ?? controls;

    if (widget.audioOnly) {
      return Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Row(
          children: [
            const SizedBox(width: 12),
            Icon(Icons.graphic_eq_rounded, color: scheme.primary),
            Expanded(child: bar),
          ],
        ),
      );
    }

    final video = ready
        ? AspectRatio(aspectRatio: value.aspectRatio, child: VideoPlayer(_controller))
        : const AspectRatio(
            aspectRatio: 16 / 9,
            child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
          );
    if (!widget.controls) {
      // Small (a card): the picture, a play/pause button over it, and a thin
      // bar for how far it has played.
      final played = ready && value.duration.inMilliseconds > 0
          ? (value.position.inMilliseconds / value.duration.inMilliseconds).clamp(0.0, 1.0)
          : 0.0;
      return ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(child: video),
            Center(
              child: IconButton(
                tooltip: value.isPlaying ? 'Pause' : 'Play',
                iconSize: 48,
                color: Colors.white.withValues(alpha: value.isPlaying ? 0.3 : 0.85),
                onPressed: ready ? toggle : null,
                icon: Icon(value.isPlaying ? Icons.pause_circle_outline_rounded : Icons.play_circle_outline_rounded),
              ),
            ),
            if (played > 0)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: LinearProgressIndicator(value: played, minHeight: 3, color: scheme.primary, backgroundColor: Colors.white24),
              ),
          ],
        ),
      );
    }
    if (widget.fill) {
      return ColoredBox(
        color: scheme.surfaceContainerLow,
        child: Column(
          children: [
            Expanded(
              child: ColoredBox(color: Colors.black, child: Center(child: video)),
            ),
            bar,
          ],
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: ColoredBox(
        color: scheme.surfaceContainerLow,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ColoredBox(color: Colors.black, child: Center(child: video)),
            bar,
          ],
        ),
      ),
    );
  }

  static String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}
