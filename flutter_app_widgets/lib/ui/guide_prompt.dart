import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'overlay_style.dart';
import 'port_glow.dart';

const tutorialIcon = Icons.menu_book_outlined;
const tutorialActionsPadding = EdgeInsetsDirectional.only(end: 12);

class GuidePreference {
  GuidePreference(this.key);

  final String key;
  bool? _choice;

  Future<bool> read() async {
    if (_choice case final choice?) return choice;
    try {
      final stored = await SharedPreferencesAsync().getBool(key);
      return _choice ?? stored ?? false;
    } on PlatformException {
      return _choice ?? false;
    } on MissingPluginException {
      return _choice ?? false;
    } on StateError {
      return _choice ?? false;
    }
  }

  Future<void> write(bool value) async {
    _choice = value;
    try {
      final preferences = SharedPreferencesAsync();
      if (value) {
        await preferences.setBool(key, true);
      } else {
        await preferences.remove(key);
      }
    } on PlatformException {
      // The in-session choice still applies.
    } on MissingPluginException {
      // Headless sessions may have no platform store.
    } on StateError {
      // Headless sessions may have no preference platform registered.
    }
  }
}

Widget guideFade(BuildContext context, Widget? child) =>
    PanelTransition.fade(duration: overlayFadeDuration(context), child: child);

Widget guideIntro(BuildContext context, Widget? prompt) =>
    guideFade(context, prompt == null ? null : guideIntroLayer(prompt));

Widget guideIntroLayer(Widget prompt) => Stack(
  fit: StackFit.expand,
  children: [
    const ModalBarrier(color: GuidePrompt.scrim, dismissible: false),
    Center(child: prompt),
  ],
);

/// The three-page instrument guide advances by tapping the backdrop or using arrow keys.
Widget instrumentTutorial(
  BuildContext context, {
  required int step,
  required ValueChanged<int> onStep,
  required VoidCallback onDismiss,
  required String title,
  required String introduction,
  required String artworkLabel,
  required Widget artwork,
}) => CallbackShortcuts(
  bindings: {
    const SingleActivator(LogicalKeyboardKey.escape): onDismiss,
    const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
        onStep(step == 0 ? 0 : step - 1),
    const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
        onStep(step + 1),
  },
  child: Focus(
    autofocus: true,
    child: Stack(
      fit: StackFit.expand,
      children: [
        ModalBarrier(
          color: step == 0
              ? GuidePrompt.scrim
              : Color.alphaBlend(
                  GuidePrompt.scrim,
                  Theme.of(context).scaffoldBackgroundColor,
                ),
          onDismiss: () => onStep(step + 1),
          semanticsLabel: step == 2
              ? MaterialLocalizations.of(context).closeButtonLabel
              : 'Next tutorial page',
          semanticsOnTapHint: step == 2 ? 'Finish tutorial' : 'Continue',
        ),
        SafeArea(
          top: false,
          minimum: const EdgeInsets.all(12),
          child: Center(
            child: Listener(
              behavior: HitTestBehavior.opaque,
              child: step == 0
                  ? SizedBox(
                      width: 460,
                      child: GuidePrompt(
                        inline: true,
                        title: title,
                        actions: const [],
                        onDismiss: onDismiss,
                        content: Padding(
                          padding: const EdgeInsets.only(top: 8, bottom: 12),
                          child: Text(introduction),
                        ),
                      ),
                    )
                  : Semantics(
                      image: true,
                      liveRegion: true,
                      label: artworkLabel,
                      child: artwork,
                    ),
            ),
          ),
        ),
      ],
    ),
  ),
);

class GuidePrompt extends StatelessWidget {
  const GuidePrompt({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    required this.onDismiss,
    this.inline = false,
    this.dialogTitleMark,
    this.titleSpan,
  });

  static const scrim = Colors.black54;
  final String title;
  final TextSpan? titleSpan;
  final Widget? content;
  final List<Widget> actions;
  final VoidCallback onDismiss;
  final bool inline;
  final Widget? dialogTitleMark;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): onDismiss},
    child: FocusScope(
      autofocus: !inline,
      child: Semantics(
        container: true,
        liveRegion: true,
        child: inline
            ? _inlinePrompt(context)
            : AlertDialog(
                scrollable: true,
                title: dialogTitleMark == null
                    ? _titleText()
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(child: _titleText()),
                          dialogTitleMark!,
                        ],
                      ),
                contentPadding: const EdgeInsets.fromLTRB(24, 10, 24, 12),
                content: content,
                actions: actions,
              ),
      ),
    ),
  );

  Widget _titleText([TextStyle? style]) => titleSpan == null
      ? Text(title, style: style)
      : Text.rich(titleSpan!, style: style);

  Widget _inlinePrompt(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(12),
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _titleText(theme.textTheme.titleMedium),
            ?content,
            OverflowBar(alignment: MainAxisAlignment.end, children: actions),
          ],
        ),
      ),
    );
  }
}

class TutorialPrompt extends StatelessWidget {
  const TutorialPrompt({
    super.key,
    required this.title,
    required this.description,
    required this.onSkip,
    this.onBack,
    required this.onNext,
    required this.tried,
    this.finish = false,
    this.inline = true,
    this.dialogTitleMark,
    this.nextLabel,
    this.formatText,
    this.descriptionStyle,
  });

  final String title, description;
  final VoidCallback onSkip;
  final VoidCallback? onBack, onNext;
  final bool inline, tried, finish;
  final Widget? dialogTitleMark;
  final String? nextLabel;
  final TextSpan Function(String)? formatText;
  final TextStyle? descriptionStyle;

  @override
  Widget build(BuildContext context) => GuidePrompt(
    inline: inline,
    title: title,
    titleSpan: formatText?.call(title),
    dialogTitleMark: dialogTitleMark,
    onDismiss: onSkip,
    content: formatText == null
        ? Text(description, style: descriptionStyle)
        : Text.rich(formatText!(description), style: descriptionStyle),
    actions: [
      TextButton(onPressed: onSkip, child: const Text('Skip')),
      if (onBack != null)
        TextButton(onPressed: onBack, child: const Text('Back')),
      TutorialActionButton(
        label:
            nextLabel ??
            (!inline
                ? 'Start'
                : finish
                ? 'Finish'
                : tried
                ? 'Continue'
                : 'Next'),
        onPressed: onNext,
      ),
    ],
  );
}

class TutorialActionButton extends StatelessWidget {
  const TutorialActionButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        backgroundColor: colors.primary,
        foregroundColor: colors.onPrimary,
        disabledBackgroundColor: colors.onSurface.withValues(alpha: .08),
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: Text(label),
    );
  }
}

Widget tutorialHighlight(bool active, Widget child) => CustomPaint(
  foregroundPainter: active ? const PortGlow(PortGlow.cvBlue, radius: 8) : null,
  child: child,
);
