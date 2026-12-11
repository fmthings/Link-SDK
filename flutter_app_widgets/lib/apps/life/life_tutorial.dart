enum LifeLesson {
  intro(
    'Turn a living grid into music',
    'A cell is alive or dead.\n'
        'A live cell survives with two or three neighbors.\n'
        'An empty cell comes alive with exactly three.\n'
        'Those rules create patterns that move and change.',
  ),
  draw(
    'Draw a pattern',
    'Tap or drag across the grid to add cells. Try a different brush or use Random to replace the board.',
  ),
  timing(
    'Set the two speeds',
    'Evolution controls how often cells update. Set it to Freeze to keep the current shape. '
        'Speed controls how fast the playhead scans the grid. At ×1, a scan takes 16 Sync beats.',
  ),
  tuning(
    'Choose the pitches',
    'Choose a Scale. On the piano, drag the top handle to set the highest note, '
        'or the bottom handle to set the lowest note and scale root.',
  ),
  play(
    'Play the pattern',
    'With Sync running, tap Play. Each highlighted column can send up to four notes, '
        'highest to lowest, through the color-matched Pitch/Gate pairs.',
  );

  const LifeLesson(this.title, this.description);

  final String title, description;
}
