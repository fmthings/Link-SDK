import 'package:material_ui/material_ui.dart';

const primaryActionColor = Color(0xff183353);

final actionButtonStyle = FilledButton.styleFrom(
  backgroundColor: primaryActionColor,
  foregroundColor: Colors.white,
  elevation: 0,
  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
);
