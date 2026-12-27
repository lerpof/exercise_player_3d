import 'dart:async';

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
// Keep example compatible with both Flutter 3.27+ and 3.50+.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

// Conditional and relative imports keep example importable from both example/ and root test/.
// ignore: always_use_package_imports
import 'src/data_source_stub.dart'
    if (dart.library.io) 'src/data_source_io.dart' as platform_data;
// Relative import keeps example importable from both example/ and root test/.
// ignore: always_use_package_imports
import 'src/exercise_browser.dart';
// Relative import keeps example importable from both example/ and root test/.
// ignore: always_use_package_imports
import 'src/exercise_filter.dart';
// Relative import keeps example importable from both example/ and root test/.
// ignore: always_use_package_imports
import 'src/exercise_thumbnail.dart';

/// Default remote CDN base URL serving the MIT-licensed TTF1 exercise dataset.
///
/// Override at build/run time with `--dart-define=EXERCISE_BASE_URL=...`, or
/// replace with your own CDN, Firebase Storage, or S3 URL resolver in production.
const defaultExerciseBaseUrl =
    'https://raw.githubusercontent.com/lerpof/exercise_player_3d_data/main/data/';

enum _WorkoutPreset {
  fullBody('Full Body', {
    'Chest': 0.95,
    'Front Delts': 0.72,
    'Triceps': 0.65,
    'Lats': 0.85,
    'Quads': 0.80,
    'Glutes': 0.60,
    'Core': 0.45,
    'Biceps': 0.50,
    'Calves': 0.35,
  }),
  push('Push', {
    'Chest': 1.0,
    'Front Delts': 0.80,
    'Side Delts': 0.55,
    'Triceps': 0.85,
    'Core': 0.35,
  }),
  pull('Pull', {
    'Lats': 1.0,
    'Upper Back': 0.85,
    'Traps': 0.65,
    'Rear Delts': 0.70,
    'Biceps': 0.80,
    'Forearms': 0.55,
    'Lower Back': 0.45,
  }),
  legs('Legs', {
    'Quads': 1.0,
    'Glutes': 0.90,
    'Hamstrings': 0.80,
    'Calves': 0.65,
    'Adductors': 0.50,
    'Abductors': 0.45,
    'Core': 0.40,
  }),
  clear('Clear', {});

  const _WorkoutPreset(this.label, this.activations);

  final String label;
  final Map<String, double> activations;
}

const _envBaseUrl = String.fromEnvironment('EXERCISE_BASE_URL');
const _envCacheDir = String.fromEnvironment('EXERCISE_CACHE_DIR');
const _envDataDir = String.fromEnvironment('EXERCISE_DATA_DIR');

/// Data source mode for the example application.
enum ExampleDataMode {
  /// Streams exercise assets from a remote HTTP/CDN base URL.
  remote,

  /// Loads exercise assets locally from bundled assets or `EXERCISE_DATA_DIR`.
  local,
}

enum _ExampleView {
  exercises,
  muscleMap,
}

/// Factory creating an [ExerciseDataSource] for the given [ExampleDataMode].
typedef ExampleDataSourceFactory = ExerciseDataSource Function(
  ExampleDataMode mode,
);

/// Creates the default [ExerciseDataSource] for [mode].
///
/// Uses `--dart-define=EXERCISE_BASE_URL=...` and `--dart-define=EXERCISE_CACHE_DIR=...`
/// in [ExampleDataMode.remote], and `--dart-define=EXERCISE_DATA_DIR=...` (on
/// non-web platforms) or bundled `assets/exercises` in [ExampleDataMode.local].
ExerciseDataSource createExampleDataSource(
  ExampleDataMode mode, {
  String baseUrl = _envBaseUrl,
  String cacheDir = _envCacheDir,
  String dataDir = _envDataDir,
}) {
  final resolvedBaseUrl = baseUrl.isEmpty ? defaultExerciseBaseUrl : baseUrl;
  return platform_data.createPlatformDataSource(
    isLocal: mode == ExampleDataMode.local,
    baseUrl: resolvedBaseUrl,
    cacheDir: cacheDir,
    dataDir: dataDir,
  );
}

void main() {
  runApp(const ExercisePlayerExampleApp());
}

/// Example application demonstrating [ExercisePlayer3D].
class ExercisePlayerExampleApp extends StatelessWidget {
  /// Creates the example app.
  const ExercisePlayerExampleApp({
    this.dataSourceFactory,
    this.initialMode = ExampleDataMode.remote,
    super.key,
  });

  /// Optional factory used to create data sources when switching modes.
  final ExampleDataSourceFactory? dataSourceFactory;

  /// Initial data source mode shown at startup.
  final ExampleDataMode initialMode;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'exercise_player_3d Example',
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFFFF5A4E),
        useMaterial3: true,
      ),
      home: _ExercisePlayerDemoPage(
        dataSourceFactory: dataSourceFactory ?? createExampleDataSource,
        initialMode: initialMode,
      ),
    );
  }
}

class _ExercisePlayerDemoPage extends StatefulWidget {
  const _ExercisePlayerDemoPage({
    required this.dataSourceFactory,
    required this.initialMode,
  });

  final ExampleDataSourceFactory dataSourceFactory;
  final ExampleDataMode initialMode;

  @override
  State<_ExercisePlayerDemoPage> createState() =>
      _ExercisePlayerDemoPageState();
}

class _ExercisePlayerDemoPageState extends State<_ExercisePlayerDemoPage> {
  late ExampleDataMode _mode;
  late ExerciseDataSource _dataSource;
  late ExerciseThumbnailCache _thumbnailCache;
  late final ExercisePlayerController _controller;
  late final MuscleMapController _muscleMapController;
  final ValueNotifier<ExerciseFilter> _filterNotifier =
      ValueNotifier<ExerciseFilter>(const ExerciseFilter());

  int _catalogLoadGeneration = 0;
  List<Exercise> _catalog = const [];
  Exercise? _selectedExercise;
  _ExampleView _view = _ExampleView.exercises;
  _WorkoutPreset? _workoutPreset = _WorkoutPreset.fullBody;
  Map<String, double> _muscleActivations =
      Map<String, double>.unmodifiable(_WorkoutPreset.fullBody.activations);
  ExerciseSex _sex = ExerciseSex.male;
  ExerciseTheme _theme = ExerciseTheme.softBlue;
  bool _catalogLoading = true;
  Object? _catalogError;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _dataSource = widget.dataSourceFactory(_mode);
    _thumbnailCache = ExerciseThumbnailCache(dataSource: _dataSource);
    _controller = ExercisePlayerController();
    _muscleMapController = MuscleMapController();
    unawaited(_loadCatalog());
  }

  @override
  void dispose() {
    _filterNotifier.dispose();
    _controller.dispose();
    _muscleMapController.dispose();
    _thumbnailCache.dispose();
    _dataSource.dispose();
    super.dispose();
  }

  void _switchMode(ExampleDataMode nextMode) {
    if (nextMode == _mode) return;
    final previousSource = _dataSource;
    final previousCache = _thumbnailCache;
    final nextSource = widget.dataSourceFactory(nextMode);
    final nextCache = ExerciseThumbnailCache(dataSource: nextSource);
    _controller
      ..setMistake(null)
      ..selectMuscle(0);
    _muscleMapController.selectMuscle(null);
    _filterNotifier.value = const ExerciseFilter();
    setState(() {
      _mode = nextMode;
      _dataSource = nextSource;
      _thumbnailCache = nextCache;
      _catalog = const [];
      _selectedExercise = null;
      _catalogError = null;
      _catalogLoading = true;
    });
    previousCache.dispose();
    previousSource.dispose();
    unawaited(_loadCatalog());
  }

  void _selectExercise(Exercise value) {
    if (value.id == _selectedExercise?.id) return;
    _controller
      ..setMistake(null)
      ..selectMuscle(0);
    setState(() => _selectedExercise = value);
  }

  Future<void> _openExerciseSheet(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
          ),
          child: FractionallySizedBox(
            heightFactor: 0.85,
            child: ValueListenableBuilder<ExerciseFilter>(
              valueListenable: _filterNotifier,
              builder: (context, filter, _) => ExerciseBrowser(
                catalog: _catalog,
                filter: filter,
                onFilterChanged: (next) => _filterNotifier.value = next,
                selectedExercise: _selectedExercise,
                thumbnailCache: _thumbnailCache,
                sex: _sex,
                theme: _theme,
                onSelectExercise: (value) {
                  _selectExercise(value);
                  Navigator.of(sheetContext).pop();
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPlayerPane(Exercise exercise) {
    return Column(
      children: [
        Expanded(
          child: ExercisePlayer3D(
            dataSource: _dataSource,
            exercise: exercise,
            sex: _sex,
            controller: _controller,
            theme: _theme,
            onMuscle: (idx) {
              final next = idx == _controller.selectedMuscle ? 0 : idx;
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
    );
  }

  void _selectWorkoutPreset(_WorkoutPreset preset) {
    _muscleMapController.selectMuscle(null);
    setState(() {
      _workoutPreset = preset;
      _muscleActivations = Map<String, double>.unmodifiable(preset.activations);
    });
  }

  void _updateSelectedMuscleIntensity(String muscle, double value) {
    final next = Map<String, double>.from(_muscleActivations);
    if (value <= 0.0) {
      next.remove(muscle);
    } else {
      next[muscle] = value.clamp(0.0, 1.0);
    }
    setState(() {
      _workoutPreset = null;
      _muscleActivations = Map<String, double>.unmodifiable(next);
    });
  }

  Widget _buildMuscleMapPane() {
    return Column(
      children: [
        Expanded(
          child: MuscleMap3D(
            dataSource: _dataSource,
            muscleActivations: _muscleActivations,
            sex: _sex,
            controller: _muscleMapController,
            theme: _theme,
            onMuscleSelected: (muscle) {
              final next =
                  muscle == _muscleMapController.selectedMuscle ? null : muscle;
              _muscleMapController.selectMuscle(next);
            },
          ),
        ),
        ListenableBuilder(
          listenable: _muscleMapController,
          builder: (context, _) => _MuscleMapControlsPanel(
            controller: _muscleMapController,
            activations: _muscleActivations,
            activePreset: _workoutPreset,
            onSelectPreset: _selectWorkoutPreset,
            onIntensityChanged: _updateSelectedMuscleIntensity,
          ),
        ),
      ],
    );
  }

  void _retryCatalogLoad() {
    setState(() {
      _catalogError = null;
      _catalogLoading = true;
    });
    unawaited(_loadCatalog());
  }

  Future<void> _loadCatalog() async {
    final generation = ++_catalogLoadGeneration;
    try {
      final list = await _dataSource.loadCatalog();
      if (!mounted || generation != _catalogLoadGeneration) return;
      if (list.isEmpty) {
        setState(() {
          _catalog = const [];
          _selectedExercise = null;
          _catalogError = const ExerciseDataException('Catalog is empty.');
          _catalogLoading = false;
        });
        return;
      }
      final initial = list.firstWhere(
        (e) => e.id == 'barbell-bench-press',
        orElse: () => list.first,
      );
      setState(() {
        _catalog = list;
        _selectedExercise = initial;
        _catalogError = null;
        _catalogLoading = false;
      });
    } on Object catch (e) {
      if (!mounted || generation != _catalogLoadGeneration) return;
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
            onPressed: _view == _ExampleView.muscleMap
                ? _muscleMapController.resetCamera
                : _controller.resetCamera,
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
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SegmentedButton<_ExampleView>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: _ExampleView.exercises,
                        label: Text('Exercises'),
                      ),
                      ButtonSegment(
                        value: _ExampleView.muscleMap,
                        label: Text('Muscle Map'),
                      ),
                    ],
                    selected: {_view},
                    onSelectionChanged: (s) => setState(() => _view = s.first),
                  ),
                  SegmentedButton<ExampleDataMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: ExampleDataMode.remote,
                        label: Text('Remote'),
                      ),
                      ButtonSegment(
                        value: ExampleDataMode.local,
                        label: Text('Local'),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: (s) => _switchMode(s.first),
                  ),
                  SegmentedButton<ExerciseSex>(
                    showSelectedIcon: false,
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
                    onSelectionChanged: (s) => setState(() => _sex = s.first),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: _view == _ExampleView.muscleMap
                ? _buildMuscleMapPane()
                : _catalogLoading
                    ? const Center(child: CircularProgressIndicator.adaptive())
                    : _catalogError != null || exercise == null
                        ? _CatalogErrorView(
                            mode: _mode,
                            error: _catalogError,
                            onRetry: _retryCatalogLoad,
                          )
                        : LayoutBuilder(
                            builder: (context, constraints) {
                              if (constraints.maxWidth >= 840) {
                                return Row(
                                  children: [
                                    SizedBox(
                                      width: 320,
                                      child: ValueListenableBuilder<
                                          ExerciseFilter>(
                                        valueListenable: _filterNotifier,
                                        builder: (context, filter, _) =>
                                            ExerciseBrowser(
                                          catalog: _catalog,
                                          filter: filter,
                                          onFilterChanged: (next) =>
                                              _filterNotifier.value = next,
                                          selectedExercise: exercise,
                                          thumbnailCache: _thumbnailCache,
                                          sex: _sex,
                                          theme: _theme,
                                          onSelectExercise: _selectExercise,
                                        ),
                                      ),
                                    ),
                                    const VerticalDivider(width: 1),
                                    Expanded(child: _buildPlayerPane(exercise)),
                                  ],
                                );
                              }
                              return Column(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 4,
                                    ),
                                    child:
                                        ValueListenableBuilder<ExerciseFilter>(
                                      valueListenable: _filterNotifier,
                                      builder: (context, filter, _) =>
                                          _CompactExerciseSelector(
                                        exercise: exercise,
                                        thumbnailCache: _thumbnailCache,
                                        sex: _sex,
                                        theme: _theme,
                                        activeFilterCount:
                                            filter.activeFilterCount,
                                        onTap: () =>
                                            _openExerciseSheet(context),
                                      ),
                                    ),
                                  ),
                                  Expanded(child: _buildPlayerPane(exercise)),
                                ],
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}

class _CompactExerciseSelector extends StatelessWidget {
  const _CompactExerciseSelector({
    required this.exercise,
    required this.thumbnailCache,
    required this.sex,
    required this.theme,
    required this.activeFilterCount,
    required this.onTap,
  });

  final Exercise exercise;
  final ExerciseThumbnailCache thumbnailCache;
  final ExerciseSex sex;
  final ExerciseTheme theme;
  final int activeFilterCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final filterSuffix = activeFilterCount > 0
        ? ', $activeFilterCount ${activeFilterCount == 1 ? 'filter' : 'filters'} active'
        : '';
    return Semantics(
      button: true,
      label: '${exercise.name}. Browse or change exercise$filterSuffix',
      onTap: onTap,
      excludeSemantics: true,
      child: OutlinedButton(
        key: const Key('exercise_selector_bar'),
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        child: Row(
          children: [
            ExerciseThumbnailPreview(
              cache: thumbnailCache,
              exercise: exercise,
              sex: sex,
              theme: theme,
              size: 32,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                exercise.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (activeFilterCount > 0) ...[
              const SizedBox(width: 8),
              Container(
                key: const Key('active_filter_badge'),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$activeFilterCount',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colorScheme.onPrimaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
            ],
            const SizedBox(width: 4),
            const Icon(Icons.arrow_drop_down),
          ],
        ),
      ),
    );
  }
}

class _CatalogErrorView extends StatelessWidget {
  const _CatalogErrorView({
    required this.mode,
    required this.error,
    required this.onRetry,
  });

  final ExampleDataMode mode;
  final Object? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final hint = switch (mode) {
      ExampleDataMode.local when !kIsWeb && _envDataDir.isNotEmpty =>
        'Verify EXERCISE_DATA_DIR="$_envDataDir" contains catalog.json, '
            'clips/, rigs/, equipment/, and skins/.',
      ExampleDataMode.local =>
        'Local assets are unavailable. Run from the package root:\n'
            'dart run exercise_player_3d:dataset fetch '
            '--exercises barbell-bench-press,push-up,dumbbell-curl '
            '--out example/assets/exercises',
      ExampleDataMode.remote =>
        'Check network connectivity or switch to Local mode.',
    };

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Failed to load catalog: $error',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Text(
              hint,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            FilledButton.tonal(
              onPressed: onRetry,
              child: const Text('Retry'),
            ),
          ],
        ),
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
    final maxFrame = controller.frameCount > 1
        ? (controller.frameCount - 1).toDouble()
        : 1.0;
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

class _MuscleMapControlsPanel extends StatelessWidget {
  const _MuscleMapControlsPanel({
    required this.controller,
    required this.activations,
    required this.activePreset,
    required this.onSelectPreset,
    required this.onIntensityChanged,
  });

  final MuscleMapController controller;
  final Map<String, double> activations;
  final _WorkoutPreset? activePreset;
  final ValueChanged<_WorkoutPreset> onSelectPreset;
  final void Function(String muscle, double value) onIntensityChanged;

  @override
  Widget build(BuildContext context) {
    final selected = controller.selectedMuscle;
    final selectedValue =
        selected == null ? 0.0 : (activations[selected] ?? 0.0).clamp(0.0, 1.0);
    final readout = selected == null
        ? 'Tap a muscle or chip to inspect'
        : 'Selected: $selected (${(selectedValue * 100).round()}%)';

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: double.infinity,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    readout,
                    key: const Key('muscle_map_readout'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                  ),
                  Wrap(
                    spacing: 6,
                    children: [
                      OutlinedButton(
                        onPressed: controller.showFront,
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('Front'),
                      ),
                      OutlinedButton(
                        onPressed: controller.showBack,
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('Back'),
                      ),
                      OutlinedButton(
                        onPressed: controller.resetCamera,
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('Reset'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (selected != null) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  Text(
                    'Intensity',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  Expanded(
                    child: Slider(
                      key: const Key('muscle_intensity_slider'),
                      value: selectedValue,
                      divisions: 20,
                      label: '${(selectedValue * 100).round()}%',
                      onChanged: (v) => onIntensityChanged(selected, v),
                    ),
                  ),
                  SizedBox(
                    width: 40,
                    child: Text(
                      '${(selectedValue * 100).round()}%',
                      textAlign: TextAlign.end,
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final preset in _WorkoutPreset.values) ...[
                    if (preset != _WorkoutPreset.values.first)
                      const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text(preset.label),
                      selected: activePreset == preset,
                      onSelected: (_) => onSelectPreset(preset),
                    ),
                  ],
                ],
              ),
            ),
            if (activations.isNotEmpty) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final entry in activations.entries) ...[
                      if (entry.key != activations.keys.first)
                        const SizedBox(width: 8),
                      ChoiceChip(
                        label: Text(
                          '${entry.key} ${(entry.value * 100).round()}%',
                        ),
                        selected: selected == entry.key,
                        onSelected: (_) => controller.selectMuscle(
                          selected == entry.key ? null : entry.key,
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
