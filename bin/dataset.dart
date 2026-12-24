import 'dart:io';

import 'package:exercise_player_3d/src/cli/dataset_cli.dart';

/// Pure-Dart CLI entrypoint for fetching and uploading `TTF1` datasets.
Future<void> main(List<String> args) async {
  exitCode = await runDatasetCli(args);
}
