import 'package:material_ui/material_ui.dart';

import '../theme/action_colors.dart';

const deleteSweepDuration = Duration(milliseconds: 240);

class DeleteIconButton extends StatelessWidget {
  const DeleteIconButton({
    super.key,
    required this.tooltip,
    required this.onPressed,
  });

  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    style: IconButton.styleFrom(foregroundColor: destructiveActionColor),
    icon: const Icon(Icons.delete_outline),
    onPressed: onPressed,
  );
}

class DeleteSweep extends CustomPainter {
  DeleteSweep(this.progress) : super(repaint: progress);

  final Animation<double> progress;

  static final _gradient = LinearGradient(
    colors: [
      destructiveActionColor.withValues(alpha: 0),
      destructiveActionColor.withValues(alpha: 0.10),
      destructiveActionColor.withValues(alpha: 0),
    ],
  );

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final width = size.width * 0.55;
    final left = (size.width + width) * progress.value - width;
    final stripe = Rect.fromLTWH(left, 0, width, size.height);
    canvas.save();
    canvas.clipRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(8)),
    );
    canvas.drawRect(stripe, Paint()..shader = _gradient.createShader(stripe));
    canvas.restore();
  }

  @override
  bool shouldRepaint(DeleteSweep oldDelegate) =>
      oldDelegate.progress != progress;
}
