import 'dart:convert';
import 'dart:io';

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:flutter_test/flutter_test.dart';

import 'eval/eval_config.dart';
import 'eval/eval_sweep.dart';

/// Flutter test runner invoked by `tool/eval.dart` so `dart:ui` and
/// `CanvasExerciseRenderer` are available during headless evaluation.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final configPath = Platform.environment['EXERCISE_EVAL_CONFIG'];
  final exitFilePath = Platform.environment['EXERCISE_EVAL_EXIT_FILE'];

  test(
    'runs headless animation evaluation sweep',
    timeout: Timeout.none,
    skip: configPath == null || configPath.isEmpty
        ? 'EXERCISE_EVAL_CONFIG not set. Run via: fvm dart run tool/eval.dart --help'
        : false,
    () async {
      // Allow RemoteExerciseDataSource to fetch real assets under test binding.
      HttpOverrides.global = null;

      final rawJson = await File(configPath!).readAsString();
      final config = EvalConfig.fromJson(
        jsonDecode(rawJson) as Map<String, Object?>,
      );

      final dataSource = RemoteExerciseDataSource.baseUrl(
        Uri.parse(config.baseUrl),
        cacheDir: Directory(config.cacheDir),
      );

      final EvalSweepResult result;
      try {
        result = await EvalSweep(
          dataSource: dataSource,
          config: config,
          log: stdout.writeln,
        ).run();
      } finally {
        dataSource.dispose();
      }

      final report = result.report;
      stdout
        ..writeln()
        ..writeln(
          'Eval complete: ${report.totalClips} clips '
          '(${report.passedClips} passed, '
          '${report.warningClips} warnings, '
          '${report.errorClips} errors, '
          '${report.loadErrors} load errors)',
        )
        ..writeln('Markdown report: ${result.reportMarkdownPath}')
        ..writeln('JSON report:     ${result.reportJsonPath}');
      if (result.renderedSheets.isNotEmpty) {
        stdout.writeln(
          'Contact sheets (${result.renderedSheets.length}): '
          '${result.renderedSheets.join(', ')}',
        );
      }

      if (exitFilePath != null && exitFilePath.isNotEmpty) {
        await File(exitFilePath)
            .writeAsString('${result.exitCode}', flush: true);
      } else if (result.exitCode != 0) {
        fail(
          'Evaluation failed with ${report.errorClips} errors, '
          '${report.loadErrors} load errors, and '
          '${report.warningClips} warnings.',
        );
      }
    },
  );
}
