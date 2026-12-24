import 'dart:io';

import 'package:exercise_player_3d/exercise_player_3d.dart';

/// Creates the platform-appropriate [ExerciseDataSource] for `dart:io` targets.
ExerciseDataSource createPlatformDataSource({
  required bool isLocal,
  required String baseUrl,
  required String cacheDir,
  required String dataDir,
}) {
  if (isLocal) {
    if (dataDir.isNotEmpty) {
      return FileExerciseDataSource(Directory(dataDir));
    }
    return AssetExerciseDataSource();
  }
  return RemoteExerciseDataSource.baseUrl(
    Uri.parse(baseUrl),
    cacheDir: cacheDir.isEmpty ? null : Directory(cacheDir),
  );
}
