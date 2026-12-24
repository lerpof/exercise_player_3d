import 'package:exercise_player_3d/exercise_player_3d.dart';

/// Creates the platform-appropriate [ExerciseDataSource] for Web targets.
ExerciseDataSource createPlatformDataSource({
  required bool isLocal,
  required String baseUrl,
  required String cacheDir,
  required String dataDir,
}) {
  if (isLocal) {
    return AssetExerciseDataSource();
  }
  return RemoteExerciseDataSource.baseUrl(Uri.parse(baseUrl));
}
