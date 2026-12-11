import 'package:flutter/foundation.dart';
import 'package:fmlink_apps/fmlink_apps.dart';
import 'package:fmlink_instrument_inputs/fmlink_instrument_inputs.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/menu_layout.dart';

import 'orbit/orbit_page.dart';
import 'euclidean/euclidean_page.dart';
import 'flute/flute_page.dart';
import 'life/life_page.dart';
import 'shaker/shaker_page.dart';
import 'sketch/sketch_page.dart';
import 'theremin/theremin_page.dart';

/// Edits retained for the lifetime of an app host.
class AppDrafts {
  final _sketch = SketchPattern();
  final _euclidean = EuclideanPattern();
  final _shaker = ShakerWeights();
  late final _supportedApps = InstrumentInputs.available();

  void dispose() => _sketch.dispose();
}

class AppsCatalog extends StatelessWidget {
  const AppsCatalog({
    super.key,
    required this.session,
    required this.drafts,
    required this.canWrite,
  });

  final CvStreamSession? session;
  final AppDrafts drafts;
  final bool canWrite;

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform != TargetPlatform.iOS &&
        defaultTargetPlatform != TargetPlatform.android) {
      return _grid();
    }
    return FutureBuilder<Set<InstrumentInput>>(
      initialData: defaultTargetPlatform == TargetPlatform.iOS
          ? const {
              InstrumentInput.flute,
              InstrumentInput.orbit,
              InstrumentInput.shaker,
            }
          : const {},
      future: drafts._supportedApps,
      builder: (_, support) => _grid(support.data ?? const {}),
    );
  }

  Widget _grid([Set<InstrumentInput> inputs = const {}]) {
    final session = this.session;
    final apps = [
      (
        name: 'Sketch',
        description: 'Draw voltage curves for eight CV outputs.',
        page: (CvStreamSession session) => SketchPage(
          session: session,
          pattern: drafts._sketch,
          canWrite: canWrite,
        ),
      ),
      (
        name: 'Life',
        description:
            'Draw cells on a grid that evolves using Conway’s Game of Life.',
        page: (CvStreamSession session) =>
            LifePage(session: session, canWrite: canWrite),
      ),
      (
        name: 'Euclidean',
        description: 'Distribute rhythm pulses across eight Gate outputs.',
        page: (CvStreamSession session) => EuclideanPage(
          session: session,
          pattern: drafts._euclidean,
          canWrite: canWrite,
        ),
      ),
      if (inputs.contains(InstrumentInput.flute))
        (
          name: 'Flute',
          description: 'Play four fingerholes and shape CV with your breath.',
          page: (CvStreamSession session) =>
              FlutePage(session: session, canWrite: canWrite),
        ),
      if (inputs.contains(InstrumentInput.theremin))
        (
          name: 'Theremin',
          description:
              'Play pitch with front camera depth and modulate CV with touch.',
          page: (CvStreamSession session) =>
              ThereminPage(session: session, canWrite: canWrite),
        ),
      if (inputs.contains(InstrumentInput.orbit))
        (
          name: 'Orbit',
          description:
              'Tilt to modulate CV 1–6. Press and hold for Gate on CV 7/8.',
          page: (CvStreamSession session) =>
              OrbitPage(session: session, canWrite: canWrite),
        ),
      if (inputs.contains(InstrumentInput.shaker))
        (
          name: 'Shaker',
          description: 'Shake to trigger Gates on CV 1–8. Resize the colors to set their draw odds.',
          page: (CvStreamSession session) => ShakerPage(
            session: session,
            canWrite: canWrite,
            weights: drafts._shaker,
          ),
        ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final theme = Theme.of(context);
        final cardShape = RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: theme.colorScheme.outlineVariant),
        );
        const gap = 12.0;
        final width = (constraints.maxWidth - gap) / 2;
        return Wrap(
          key: const ValueKey('app-grid'),
          spacing: gap,
          runSpacing: menuSectionGap,
          children: [
            for (final app in apps)
              SizedBox(
                width: width,
                child: Card(
                  key: ValueKey('app-card-${app.name}'),
                  margin: EdgeInsets.zero,
                  elevation: 0,
                  color: theme.colorScheme.surfaceContainerLow,
                  shape: cardShape,
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: session == null
                        ? null
                        : () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => app.page(session),
                            ),
                          ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        MenuSettingRow(
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(
                              start: 12,
                              end: 4,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    app.name,
                                    style: theme.textTheme.titleMedium,
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'About ${app.name}',
                                  icon: const Icon(
                                    Icons.help_outline,
                                    size: 20,
                                  ),
                                  onPressed: () => showDialog<void>(
                                    context: context,
                                    builder: (context) => AlertDialog(
                                      title: Text(app.name),
                                      content: Text(app.description),
                                      scrollable: true,
                                      actions: [
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.of(context).pop(),
                                          child: const Text('Close'),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const Divider(height: 1),
                        AspectRatio(
                          aspectRatio: 5 / 3,
                          child: Ink.image(
                            image: AssetImage(
                              'assets/previews/${app.name.toLowerCase()}.webp',
                              package: 'fmlink_app_widgets',
                            ),
                            fit: BoxFit.cover,
                            alignment: Alignment.bottomCenter,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
