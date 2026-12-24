import 'dart:async';

import 'package:exercise_player_3d/exercise_player_3d.dart';
// Keep example compatible with both Flutter 3.27+ and 3.50+.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Default remote CDN base URL serving the MIT-licensed TTF1 exercise dataset.
///
/// Replace with your own CDN, Firebase Storage, or S3 URL resolver in production.
const _defaultBaseUrl =
    'https://raw.githubusercontent.com/cihataykas/talktofit-3d-exercises/main/data/';

void main() {
  runApp(const ExercisePlayerExampleApp());
}

/// Example application demonstrating [ExercisePlayer3D].
class ExercisePlayerExampleApp extends StatelessWidget {
  /// Creates the example app.
  const ExercisePlayerExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'exercise_player_3d Example',
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFFFF5A4E),
        useMaterial3: true,
      ),
      home: const _ExercisePlayerDemoPage(),
    );
  }
}

class _ExercisePlayerDemoPage extends StatefulWidget {
  const _ExercisePlayerDemoPage();

  @override
  State<_ExercisePlayerDemoPage> createState() =>
      _ExercisePlayerDemoPageState();
}

class _ExercisePlayerDemoPageState extends State<_ExercisePlayerDemoPage> {
  late final RemoteExerciseDataSource _dataSource;
  late final ExercisePlayerController _controller;

  List<Exercise> _catalog = const [];
  Exercise? _selectedExercise;
  ExerciseSex _sex = ExerciseSex.male;
  ExerciseTheme _theme = ExerciseTheme.softBlue;
  bool _catalogLoading = true;
  Object? _catalogError;

  @override
  void initState() {
    super.initState();
    _dataSource = RemoteExerciseDataSource.baseUrl(Uri.parse(_defaultBaseUrl));
    _controller = ExercisePlayerController();
    unawaited(_loadCatalog());
  }

  @override
  void dispose() {
    _controller.dispose();
    _dataSource.dispose();
    super.dispose();
  }

  Future<void> _loadCatalog() async {
    try {
      final list = await _dataSource.loadCatalog();
      if (!mounted) return;
      final initial = list.firstWhere(
        (e) => e.id == 'barbell-bench-press',
        orElse: () => list.first,
      );
      setState(() {
        _catalog = list;
        _selectedExercise = initial;
        _catalogLoading = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _catalogError = e;
        _catalogLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final exercise = _selectedExercise;
    return Scaffold(
      appBar: AppBar(
        title: const Text('exercise_player_3d'),
        actions: [
          IconButton(
            tooltip: 'Reset camera',
            icon: const Icon(Icons.center_focus_strong),
            onPressed: _controller.resetCamera,
          ),
          PopupMenuButton<ExerciseTheme>(
            tooltip: 'Theme',
            icon: const Icon(Icons.palette_outlined),
            onSelected: (value) => setState(() => _theme = value),
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: ExerciseTheme.softBlue,
                child: Text('Soft Blue'),
              ),
              PopupMenuItem(
                value: ExerciseTheme.warmSand,
                child: Text('Warm Sand'),
              ),
              PopupMenuItem(
                value: ExerciseTheme.studioLight,
                child: Text('Studio Light'),
              ),
              PopupMenuItem(
                value: ExerciseTheme.slateDark,
                child: Text('Slate Dark'),
              ),
            ],
          ),
        ],
      ),
      body: _catalogLoading
          ? const Center(child: CircularProgressIndicator.adaptive())
          : _catalogError != null || exercise == null
              ? Center(child: Text('Failed to load catalog: $_catalogError'))
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: DropdownButton<Exercise>(
                              isExpanded: true,
                              value: exercise,
                              items: _catalog
                                  .map(
                                    (e) => DropdownMenuItem(
                                      value: e,
                                      child: Text(
                                        e.name,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (value) {
                                if (value == null) return;
                                _controller
                                  ..setMistake(null)
                                  ..selectMuscle(0);
                                setState(() => _selectedExercise = value);
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          SegmentedButton<ExerciseSex>(
                            segments: const [
                              ButtonSegment(
                                value: ExerciseSex.male,
                                label: Text('M'),
                              ),
                              ButtonSegment(
                                value: ExerciseSex.female,
                                label: Text('F'),
                              ),
                            ],
                            selected: {_sex},
                            onSelectionChanged: (s) =>
                                setState(() => _sex = s.first),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ExercisePlayer3D(
                        dataSource: _dataSource,
                        exercise: exercise,
                        sex: _sex,
                        controller: _controller,
                        theme: _theme,
                        onMuscle: (idx) {
                          final next =
                              idx == _controller.selectedMuscle ? 0 : idx;
                          _controller.selectMuscle(next);
                        },
                      ),
                    ),
                    ListenableBuilder(
                      listenable: _controller,
                      builder: (context, _) => _ControlsPanel(
                        exercise: exercise,
                        controller: _controller,
                      ),
                    ),
                  ],
                ),
    );
  }
}

class _ControlsPanel extends StatelessWidget {
  const _ControlsPanel({
    required this.exercise,
    required this.controller,
  });

  final Exercise exercise;
  final ExercisePlayerController controller;

  @override
  Widget build(BuildContext context) {
    final maxFrame =
        controller.frameCount > 1 ? (controller.frameCount - 1).toDouble() : 1.0;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                IconButton.filledTonal(
                  icon: Icon(
                    controller.isPlaying ? Icons.pause : Icons.play_arrow,
                  ),
                  onPressed: controller.togglePlay,
                ),
                Expanded(
                  child: Slider(
                    value: controller.frame.toDouble().clamp(0, maxFrame),
                    max: maxFrame,
                    onChanged: (v) => controller.seek(v.round()),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    final next = switch (controller.speed) {
                      0.5 => 1.0,
                      1.0 => 1.5,
                      _ => 0.5,
                    };
                    controller.setSpeed(next);
                  },
                  child: Text('${controller.speed}×'),
                ),
              ],
            ),
            if (exercise.muscles.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ChoiceChip(
                      label: const Text('All muscles'),
                      selected: controller.selectedMuscle == 0,
                      onSelected: (_) => controller.selectMuscle(0),
                    ),
                    for (var i = 0; i < exercise.muscles.length; i++) ...[
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: Text(exercise.muscles[i].name),
                        selected: controller.selectedMuscle == i + 1,
                        onSelected: (_) => controller.selectMuscle(i + 1),
                      ),
                    ],
                  ],
                ),
              ),
            if (exercise.mistakes.isNotEmpty) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ChoiceChip(
                      label: const Text('Good form'),
                      selected: controller.mistake == null,
                      onSelected: (_) => controller.setMistake(null),
                    ),
                    for (final m in exercise.mistakes) ...[
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: Text(m.label),
                        selected: controller.mistake?.id == m.id,
                        onSelected: (_) => controller.setMistake(m),
                      ),
                    ],
                    if (controller.mistake != null) ...[
                      const SizedBox(width: 8),
                      FilterChip(
                        label: Text(
                          controller.wrong ? 'Showing mistake' : 'Showing good',
                        ),
                        selected: controller.wrong,
                        onSelected: (wrong) => controller.setMistake(
                          controller.mistake,
                          wrong: wrong,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
