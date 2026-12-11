import 'package:material_ui/material_ui.dart';

const menuSectionGap = 16.0;
const menuHeadingGap = 8.0;

/// A single settings row can grow when its label wraps or text is enlarged.
class MenuSettingRow extends StatelessWidget {
  const MenuSettingRow({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
    alignment: AlignmentDirectional.centerStart,
    child: child,
  );
}
