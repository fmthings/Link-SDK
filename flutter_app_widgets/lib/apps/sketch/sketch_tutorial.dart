import 'package:material_ui/material_ui.dart';

import '../../ui/guide_prompt.dart';

enum SketchLesson {
  intro(
    'Learn Sketch',
    'Draw on the current Pattern, set its speed, and play it through the module’s CV outputs. '
        'Use the tools to create and edit your musical ideas.',
  ),
  track('Choose a track', 'Tap a CV track to open its voltage canvas.'),
  length(
    'Set the speed',
    'Choose a different Speed. At ×1, the loop takes four Sync beats. Double-click the multiplier to enter a custom speed.',
  ),
  play(
    'Play your curve',
    'With the main Sync clock running, tap Play to send your Pattern to CV Out.',
  ),
  stop('Stop playback', 'Watch the playhead, then tap Stop to release CV Out.'),
  done(
    'Ready to sketch',
    'Use Follow Sync Start/Stop to let your Sync source control playback. The trash icon clears the current Pattern.',
  );

  const SketchLesson(this.title, this.description);
  final String title, description;
}

class SketchTutorialHint extends StatelessWidget {
  const SketchTutorialHint({
    super.key,
    required this.lesson,
    required this.onSkip,
    this.onBack,
    required this.onNext,
    required this.tried,
    required this.canPlay,
    this.followSync = false,
  });

  final SketchLesson lesson;
  final VoidCallback onSkip;
  final VoidCallback? onBack, onNext;
  final bool tried, canPlay, followSync;

  @override
  Widget build(BuildContext context) => TutorialPrompt(
    inline: lesson != SketchLesson.intro,
    title: lesson.title,
    description: switch (lesson) {
      SketchLesson.play when !canPlay =>
        'Connect via USB or Bluetooth to try CV playback.',
      SketchLesson.play when followSync =>
        'Turn off Follow Sync Start/Stop to try the Play button.',
      _ => lesson.description,
    },
    onSkip: onSkip,
    onBack: onBack,
    onNext: onNext,
    tried: tried,
    finish: lesson == SketchLesson.done,
  );
}
