import 'dart:convert';
import 'dart:io';

import 'eval/eval_config.dart';

/// Pure-Dart CLI entrypoint for the headless animation evaluation pipeline.
///
/// Parses flags via [EvalConfig.parse], prints `--help` immediately without
/// launching Flutter, and otherwise delegates execution to
/// `fvm flutter test --no-pub tool/eval_runner_test.dart`.
Future<void> main(List<String> args) async {
  final EvalConfig config;
  try {
    config = EvalConfig.parse(args);
  } on FormatException catch (e) {
    stderr
      ..writeln('Error: ${e.message}')
      ..writeln()
      ..writeln(EvalConfig.usage);
    exitCode = 64;
    return;
  }

  if (config.showHelp) {
    stdout.writeln(EvalConfig.usage);
    return;
  }

  final tempDir = Directory.systemTemp.createTempSync('exercise_eval_');
  try {
    final sep = Platform.pathSeparator;
    final configFile = File('${tempDir.path}${sep}eval_config.json');
    final exitFile = File('${tempDir.path}${sep}eval_exit_code');
    await configFile.writeAsString(jsonEncode(config.toJson()), flush: true);

    final env = <String, String>{
      'EXERCISE_EVAL_CONFIG': configFile.path,
      'EXERCISE_EVAL_EXIT_FILE': exitFile.path,
    };

    Process process;
    try {
      process = await Process.start(
        'fvm',
        const <String>[
          'flutter',
          'test',
          '--no-pub',
          'tool/eval_runner_test.dart',
        ],
        environment: env,
      );
    } on ProcessException {
      process = await Process.start(
        'flutter',
        const <String>[
          'test',
          '--no-pub',
          'tool/eval_runner_test.dart',
        ],
        environment: env,
      );
    }

    await Future.wait<void>(<Future<void>>[
      stdout.addStream(process.stdout),
      stderr.addStream(process.stderr),
    ]);

    final runnerExitCode = await process.exitCode;
    if (exitFile.existsSync()) {
      final parsed = int.tryParse(exitFile.readAsStringSync().trim());
      if (parsed != null) {
        exitCode = parsed;
        return;
      }
    }
    exitCode = runnerExitCode != 0 ? runnerExitCode : 1;
  } finally {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  }
}
