import 'dart:io';

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:path/path.dart' as p;

import 'animation_validator.dart';
import 'contact_sheet_renderer.dart';
import 'eval_config.dart';
import 'eval_report.dart';

/// Output summary produced by [EvalSweep.run].
class EvalSweepResult {
  /// Creates an [EvalSweepResult].
  const EvalSweepResult({
    required this.report,
    required this.reportJsonPath,
    required this.reportMarkdownPath,
    required this.renderedSheets,
    required this.exitCode,
  });

  /// Aggregated Layer 1 validation report.
  final EvalReport report;

  /// Path to the written `report.json` file.
  final String reportJsonPath;

  /// Path to the written `report.md` file.
  final String reportMarkdownPath;

  /// Paths of PNG contact sheets written during the sweep.
  final List<String> renderedSheets;

  /// Exit code (`1` on errors/load errors or warnings with `--fail-on-warning`,
  /// otherwise `0`).
  final int exitCode;
}

/// Orchestrates Layer 1 (`AnimationValidator`) and Layer 2
/// (`ContactSheetRenderer`) across a configured subset of exercises.
class EvalSweep {
  /// Creates an [EvalSweep].
  const EvalSweep({
    required this.dataSource,
    required this.config,
    this.validator = const AnimationValidator(),
    this.renderer = const ContactSheetRenderer(),
    this.log,
  });

  /// Source used to fetch or read catalog, clip, rig, equipment, and skin data.
  final ExerciseDataSource dataSource;

  /// Parsed CLI configuration controlling selection, rendering, and output paths.
  final EvalConfig config;

  /// Layer 1 geometry and kinematics validator.
  final AnimationValidator validator;

  /// Layer 2 headless PNG contact-sheet renderer.
  final ContactSheetRenderer renderer;

  /// Optional progress logger receiving concise status lines.
  final void Function(String message)? log;

  /// Executes the configured sweep, writes `report.json` and `report.md`,
  /// renders selected PNG contact sheets, and returns [EvalSweepResult].
  Future<EvalSweepResult> run() async {
    final sexes = _resolveSexes(config.sexFilter);
    final exerciseById = <String, Exercise>{};
    final List<String> targetIds;

    switch (config.selectionMode) {
      case EvalSelectionMode.all:
      case EvalSelectionMode.rigSample:
        final catalog = await dataSource.loadCatalog();
        for (final ex in catalog) {
          exerciseById[ex.id] = ex;
        }
        targetIds = [for (final ex in catalog) ex.id];
      case EvalSelectionMode.exercise:
        try {
          final catalog = await dataSource.loadCatalog();
          for (final ex in catalog) {
            exerciseById[ex.id] = ex;
          }
        } on Exception {
          // Proceed without catalog metadata when checking explicit IDs offline.
        }
        targetIds = config.exerciseIds;
    }

    final outDir = Directory(config.outDir);
    await outDir.create(recursive: true);
    final sheetsDir = Directory(p.join(outDir.path, 'sheets'));

    final results = <ClipAuditResult>[];
    final renderedSheets = <String>[];
    final seenRigs = <String>{};

    for (final exerciseId in targetIds) {
      for (final sex in sexes) {
        final loaded = await _loadTargetClip(
          exerciseId: exerciseId,
          sex: sex,
          seenRigs: config.selectionMode == EvalSelectionMode.rigSample
              ? seenRigs
              : null,
        );

        if (loaded.skipped) {
          continue;
        }
        if (loaded.errorResult != null) {
          results.add(loaded.errorResult!);
          log?.call(
            'FAIL $exerciseId (${sex.key}): ${loaded.errorResult!.loadError}',
          );
          continue;
        }

        final assets = loaded.assets!;
        final ClipAuditResult clipResult;
        try {
          final skin = SkinningEngine(clip: assets.clip, rig: assets.rig);
          clipResult = validator.validate(
            skin,
            exerciseId: exerciseId,
            sex: sex.key,
            includeMistakes: config.modesFilter == EvalModesFilter.all,
            frameStride: config.frameStride,
          );
        } on Object catch (e) {
          final errorResult = _loadErrorResult(
            exerciseId: exerciseId,
            sex: sex,
            rigName: assets.clip.header.rig,
            frameCount: assets.clip.frameCount,
            error: e,
          );
          results.add(errorResult);
          log?.call('FAIL $exerciseId (${sex.key}): ${errorResult.loadError}');
          continue;
        }
        results.add(clipResult);

        final status = clipResult.hasErrors
            ? 'ERROR'
            : clipResult.hasWarnings
                ? 'WARN'
                : 'PASS';
        log?.call(
          '$status $exerciseId (${sex.key}) [${clipResult.rigName}]',
        );

        if (config.renderMode != EvalRenderMode.none &&
            assets.clip.frameCount > 0) {
          final modesToRender = <ModeAuditResult>[
            for (final modeResult in clipResult.modes.values)
              if (config.renderMode == EvalRenderMode.all || !modeResult.passed)
                modeResult,
          ];
          if (modesToRender.isNotEmpty) {
            await sheetsDir.create(recursive: true);
            for (final modeResult in modesToRender) {
              try {
                final pngBytes = await renderer.render(
                  assets: assets,
                  exerciseId: exerciseId,
                  sex: sex,
                  mode: modeResult.mode,
                  exercise: exerciseById[exerciseId],
                  highlightFrame: modeResult.worstFrame,
                  anomalySummary: modeResult.anomalies.isEmpty
                      ? null
                      : _formatAnomalySummary(modeResult),
                );
                final fileName =
                    '${_safeFileSegment(exerciseId)}-${sex.key}-${_safeFileSegment(modeResult.mode)}.png';
                final sheetPath = p.join(sheetsDir.path, fileName);
                await File(sheetPath).writeAsBytes(pngBytes, flush: true);
                renderedSheets.add(sheetPath);
              } on Object catch (e) {
                log?.call(
                  'RENDER FAIL $exerciseId (${sex.key}) [${modeResult.mode}]: $e',
                );
              }
            }
          }
        }
      }
    }

    final report = EvalReport(
      results: results,
      thresholds: validator.thresholds,
    );

    final reportJsonPath = p.join(outDir.path, 'report.json');
    final reportMarkdownPath = p.join(outDir.path, 'report.md');
    await File(reportJsonPath)
        .writeAsString(report.toPrettyJson(), flush: true);
    await File(reportMarkdownPath)
        .writeAsString(report.toMarkdown(), flush: true);

    final hasErrors = report.errorClips > 0 || report.loadErrors > 0;
    final hasWarnings = report.warningClips > 0;
    final exitCode =
        (hasErrors || (config.failOnWarning && hasWarnings)) ? 1 : 0;

    return EvalSweepResult(
      report: report,
      reportJsonPath: reportJsonPath,
      reportMarkdownPath: reportMarkdownPath,
      renderedSheets: List<String>.unmodifiable(renderedSheets),
      exitCode: exitCode,
    );
  }

  Future<
      ({
        ExerciseSceneAssets? assets,
        ClipAuditResult? errorResult,
        bool skipped
      })> _loadTargetClip({
    required String exerciseId,
    required ExerciseSex sex,
    required Set<String>? seenRigs,
  }) async {
    if (seenRigs == null) {
      try {
        final assets = await dataSource.loadScene(exerciseId, sex);
        return (assets: assets, errorResult: null, skipped: false);
      } on Object catch (e) {
        return (
          assets: null,
          errorResult: _loadErrorResult(
            exerciseId: exerciseId,
            sex: sex,
            error: e,
          ),
          skipped: false,
        );
      }
    }

    // For --rig-sample, inspect ClipHeader.rig first so duplicate rigs skip
    // downloading rig, equipment, and skin assets.
    final ExerciseClip clip;
    try {
      clip = await dataSource.loadClip(exerciseId, sex);
    } on Object catch (e) {
      return (
        assets: null,
        errorResult: _loadErrorResult(
          exerciseId: exerciseId,
          sex: sex,
          error: e,
        ),
        skipped: false,
      );
    }

    final rigName = clip.header.rig;
    if (seenRigs.contains(rigName)) {
      return (assets: null, errorResult: null, skipped: true);
    }

    try {
      final assets = await _loadSceneFromClip(clip, sex);
      seenRigs.add(rigName);
      return (assets: assets, errorResult: null, skipped: false);
    } on Object catch (e) {
      return (
        assets: null,
        errorResult: _loadErrorResult(
          exerciseId: exerciseId,
          sex: sex,
          rigName: rigName,
          frameCount: clip.frameCount,
          error: e,
        ),
        skipped: false,
      );
    }
  }

  Future<ExerciseSceneAssets> _loadSceneFromClip(
    ExerciseClip clip,
    ExerciseSex sex,
  ) async {
    final header = clip.header;
    final equipmentNames = header.requiredEquipmentNames.toList();

    final rigFuture = dataSource.loadRig(
      header.rig,
      expectedSha256: header.rigHash,
    );
    final skinFuture = dataSource.loadSkin(sex);
    final equipmentFutures = <Future<MapEntry<String, ExerciseEquipment>>>[
      for (final name in equipmentNames)
        dataSource.loadEquipment(name).then((eq) => MapEntry(name, eq)),
    ];

    final rig = await rigFuture;
    final skinBytes = await skinFuture;
    final equipmentEntries = await Future.wait(equipmentFutures);

    return ExerciseSceneAssets(
      clip: clip,
      rig: rig,
      equipment: Map<String, ExerciseEquipment>.unmodifiable(
        Map<String, ExerciseEquipment>.fromEntries(equipmentEntries),
      ),
      skinBytes: skinBytes,
    );
  }

  static List<ExerciseSex> _resolveSexes(EvalSexFilter filter) {
    switch (filter) {
      case EvalSexFilter.male:
        return const <ExerciseSex>[ExerciseSex.male];
      case EvalSexFilter.female:
        return const <ExerciseSex>[ExerciseSex.female];
      case EvalSexFilter.both:
        return const <ExerciseSex>[ExerciseSex.male, ExerciseSex.female];
    }
  }

  static String _formatAnomalySummary(ModeAuditResult modeResult) {
    final top = modeResult.anomalies.take(2).map((a) {
      return '[${a.severity.name}] ${a.kind.name} @ frame ${a.frame}: ${a.detail}';
    });
    return top.join(' | ');
  }

  static ClipAuditResult _loadErrorResult({
    required String exerciseId,
    required ExerciseSex sex,
    required Object error,
    String rigName = 'unknown',
    int frameCount = 0,
  }) =>
      ClipAuditResult(
        exerciseId: exerciseId,
        sex: sex.key,
        rigName: rigName,
        frameCount: frameCount,
        modes: const <String, ModeAuditResult>{},
        loadError: error.toString(),
      );

  static String _safeFileSegment(String raw) =>
      raw.replaceAll(RegExp('[^a-zA-Z0-9._-]'), '_');
}
