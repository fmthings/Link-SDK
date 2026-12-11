import 'package:material_ui/material_ui.dart';

Color overlayScrim(BuildContext context) =>
    Theme.of(context).scaffoldBackgroundColor.withValues(alpha: .88);

Duration overlayFadeDuration(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 240);

Widget disclosureIcon(BuildContext context, bool expanded) => AnimatedRotation(
  turns: expanded ? 0.5 : 0,
  duration: MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : const Duration(milliseconds: 180),
  curve: Curves.easeOutCubic,
  child: const Icon(Icons.expand_more),
);

/// Keeps one child mounted through reversals, then releases it at dismissal.
class PanelTransition extends StatefulWidget {
  const PanelTransition.fade({super.key, required this.duration, this.child})
    : _expand = false;
  const PanelTransition.expand({super.key, required this.duration, this.child})
    : _expand = true;

  final Duration duration;
  final Widget? child;
  final bool _expand;

  @override
  State<PanelTransition> createState() => _PanelTransitionState();
}

class _PanelTransitionState extends State<PanelTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _progress;
  Widget? _outgoing;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(
          vsync: this,
          duration: widget.duration,
          value: widget.child == null ? 0 : 1,
        )..addStatusListener((status) {
          if (status == AnimationStatus.dismissed && _outgoing != null) {
            setState(() => _outgoing = null);
          }
        });
    _progress = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
  }

  @override
  void didUpdateWidget(PanelTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    final visible = widget.child != null;
    if (visible || widget.duration == Duration.zero) {
      _outgoing = null;
    } else if (oldWidget.child != null && _controller.value > 0) {
      _outgoing = oldWidget.child;
    }
    _controller.duration = widget.duration;
    if (widget.duration == Duration.zero) {
      _controller.value = visible ? 1 : 0;
    } else if (visible != (oldWidget.child != null)) {
      if (visible) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final closing = widget.child == null;
    final content = widget.child ?? _outgoing;
    if (content == null) return const SizedBox.shrink();
    final transition = widget._expand
        ? SizeTransition(
            sizeFactor: _progress,
            alignment: Alignment.topCenter,
            child: content,
          )
        : FadeTransition(opacity: _progress, child: content);
    return ExcludeFocus(
      excluding: closing,
      child: ExcludeSemantics(
        excluding: closing,
        child: AbsorbPointer(absorbing: closing, child: transition),
      ),
    );
  }

  @override
  void dispose() {
    _progress.dispose();
    _controller.dispose();
    super.dispose();
  }
}
