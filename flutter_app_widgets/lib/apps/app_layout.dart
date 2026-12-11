import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../ui/guide_prompt.dart';

class AppLayout extends StatelessWidget {
  const AppLayout({
    super.key,
    required this.title,
    required this.body,
    this.subtitle,
    this.onTutorial,
    this.tutorialKey,
    this.centerTitle,
    this.extendBodyBehindAppBar = false,
    this.floatingActionButton,
  });

  static const _toolbarHeight = 35.0;

  final String title;
  final Widget body;
  final Widget? subtitle, floatingActionButton;
  final VoidCallback? onTutorial;
  final Key? tutorialKey;
  final bool? centerTitle;
  final bool extendBodyBehindAppBar;

  @override
  Widget build(BuildContext context) => Scaffold(
    extendBodyBehindAppBar: extendBodyBehindAppBar,
    floatingActionButton: floatingActionButton,
    appBar: AppBar(
      toolbarHeight: subtitle == null
          ? _toolbarHeight
          : math.max(
              _toolbarHeight,
              MediaQuery.textScalerOf(context).scale(_toolbarHeight),
            ),
      forceMaterialTransparency: extendBodyBehindAppBar,
      centerTitle: centerTitle,
      title: subtitle == null
          ? Text(title)
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: const TextStyle(height: 1)),
                ?subtitle,
              ],
            ),
      actionsPadding: tutorialActionsPadding,
      actions: [
        if (onTutorial != null)
          IconButton(
            key: tutorialKey,
            tooltip: '$title tutorial',
            icon: const Icon(tutorialIcon),
            onPressed: onTutorial,
          ),
      ],
    ),
    body: body,
  );
}

class CompactAppControls extends StatelessWidget {
  const CompactAppControls({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  static const controlHeight = 36.0;

  static const _style = ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size(40, controlHeight)),
    padding: WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    ),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.standard,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        textButtonTheme: TextButtonThemeData(
          style: _style.merge(theme.textButtonTheme.style),
        ),
        iconButtonTheme: IconButtonThemeData(
          style: _style.merge(theme.iconButtonTheme.style),
        ),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}
