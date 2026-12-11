enum EuclideanLesson {
  intro(
    'Build rhythms in circles',
    'Each ring sends a Gate rhythm to a CV output. Pulses are spaced as evenly as possible around the ring.',
  ),
  track(
    'Choose a track',
    'Tap a numbered arc to edit. CV 1 is the innermost ring and CV 8 is the outermost.',
  ),
  steps(
    'Set the steps',
    'Drag an arc left or right to change its steps. The center shows the step count.',
  ),
  pulses(
    'Set the pulses',
    'Drag a numbered arc up or down to add or remove evenly spaced Gate pulses.',
  ),
  rotation(
    'Rotate the rhythm',
    'Drag along the selected ring to shift its pulses. Tap empty space to deselect.',
  ),
  play(
    'Play the rhythm',
    'Tap Play at the bottom right to arm all eight Gate outputs. With MIDI Sync, Start and Stop control playback.',
  );

  const EuclideanLesson(this.title, this.description);

  final String title, description;
}
