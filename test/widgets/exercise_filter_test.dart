import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:flutter_test/flutter_test.dart';

// Import from example/lib/src directly to unit-test the example filter model.
// ignore: avoid_relative_lib_imports
import '../../example/lib/src/exercise_filter.dart';

void main() {
  const bench = Exercise(
    id: 'barbell-bench-press',
    name: 'Barbell Bench Press',
    muscles: [
      ExerciseMuscle(name: 'Chest', share: 1),
      ExerciseMuscle(name: 'Front Delts', share: 0.6),
      ExerciseMuscle(name: 'Triceps', share: 0.6),
    ],
    mistakes: [],
    frames: 108,
    fps: 30,
    set: 'f_bench',
  );

  const pushUp = Exercise(
    id: 'push-up',
    name: 'Push Up',
    muscles: [
      ExerciseMuscle(name: 'Chest', share: 1),
      ExerciseMuscle(name: 'Triceps', share: 0.8),
      ExerciseMuscle(name: 'Core', share: 0.4),
    ],
    mistakes: [],
    frames: 90,
    fps: 30,
    set: 'g_push',
  );

  const curl = Exercise(
    id: 'dumbbell-curl',
    name: 'Dumbbell Curl',
    muscles: [
      ExerciseMuscle(name: 'Biceps', share: 1),
      ExerciseMuscle(name: 'Forearms', share: 0.5),
    ],
    mistakes: [],
    frames: 102,
    fps: 30,
    set: 'c_pull',
  );

  const squat = Exercise(
    id: 'back-squat',
    name: 'Back Squat',
    muscles: [
      ExerciseMuscle(name: 'Quads', share: 1),
      ExerciseMuscle(name: 'Glutes', share: 0.8),
    ],
    mistakes: [],
    frames: 120,
    fps: 30,
    set: 'a_squat',
  );

  const mobility = Exercise(
    id: 'thoracic-rotation',
    name: 'Thoracic Rotation',
    muscles: [
      ExerciseMuscle(name: 'Upper Back', share: 1),
    ],
    mistakes: [],
    frames: 60,
    fps: 30,
    set: 'q_mobility',
  );

  const noSetExercise = Exercise(
    id: 'custom-plank',
    name: 'Custom Plank',
    muscles: [
      ExerciseMuscle(name: 'Core', share: 1),
    ],
    mistakes: [],
    frames: 60,
    fps: 30,
  );

  final catalog = [bench, pushUp, curl, squat, mobility, noSetExercise];

  group('formatExerciseCategory', () {
    test('strips single-letter underscore prefix and title-cases words', () {
      expect(formatExerciseCategory('f_bench'), 'Bench');
      expect(formatExerciseCategory('a_squat'), 'Squat');
      expect(formatExerciseCategory('q_mobility'), 'Mobility');
      expect(formatExerciseCategory('b_upper_pull'), 'Upper Pull');
    });

    test('formats keys without single-letter prefix and handles empty', () {
      expect(formatExerciseCategory('bench_press'), 'Bench Press');
      expect(formatExerciseCategory('core'), 'Core');
      expect(formatExerciseCategory(''), '');
      expect(formatExerciseCategory('   '), '');
    });
  });

  group('ExerciseFilter', () {
    test('default filter returns full catalog and has no active filters', () {
      const filter = ExerciseFilter();
      expect(filter.hasActiveFilters, isFalse);
      expect(filter.activeFilterCount, 0);
      expect(filter.apply(catalog), catalog);
    });

    test('filters case-insensitively and trimmed by name, id, and muscle', () {
      final byName =
          const ExerciseFilter(query: '  BENCH PRESS  ').apply(catalog);
      expect(byName, [bench]);

      final byId = const ExerciseFilter(query: 'dumbbell-curl').apply(catalog);
      expect(byId, [curl]);

      final byMuscle = const ExerciseFilter(query: 'triceps').apply(catalog);
      expect(byMuscle, [bench, pushUp]);
    });

    test('filters by muscle and respects primaryMuscleOnly', () {
      final allCore = const ExerciseFilter(muscle: 'Core').apply(catalog);
      expect(allCore, [pushUp, noSetExercise]);

      final primaryCore = const ExerciseFilter(
        muscle: 'Core',
        primaryMuscleOnly: true,
      ).apply(catalog);
      expect(primaryCore, [noSetExercise]);
    });

    test('filters by category matching Exercise.set', () {
      final benchSet = const ExerciseFilter(category: 'f_bench').apply(catalog);
      expect(benchSet, [bench]);
    });

    test('combines query, muscle, and category filters and reports counts', () {
      const filter = ExerciseFilter(
        query: 'push',
        muscle: 'Chest',
        primaryMuscleOnly: true,
        category: 'g_push',
      );
      expect(filter.hasActiveFilters, isTrue);
      expect(filter.activeFilterCount, 3);
      expect(filter.apply(catalog), [pushUp]);

      final empty = filter.copyWith(category: 'f_bench').apply(catalog);
      expect(empty, isEmpty);
    });

    test('copyWith clears nullable muscle and category and clear resets all',
        () {
      const filter = ExerciseFilter(
        query: 'press',
        muscle: 'Chest',
        primaryMuscleOnly: true,
        category: 'f_bench',
      );

      final clearedMuscle = filter.copyWith(muscle: null);
      expect(clearedMuscle.muscle, isNull);
      expect(clearedMuscle.primaryMuscleOnly, isFalse);
      expect(clearedMuscle.query, 'press');
      expect(clearedMuscle.category, 'f_bench');

      final clearedCategory = clearedMuscle.copyWith(category: null);
      expect(clearedCategory.category, isNull);
      expect(clearedCategory.activeFilterCount, 1);

      final reset = filter.clear();
      expect(reset, const ExerciseFilter());
      expect(reset.hasActiveFilters, isFalse);
      expect(reset.activeFilterCount, 0);
    });

    test('availableMuscles and availableCategories return sorted unique values',
        () {
      expect(
        ExerciseFilter.availableMuscles(catalog),
        [
          'Biceps',
          'Chest',
          'Core',
          'Forearms',
          'Front Delts',
          'Glutes',
          'Quads',
          'Triceps',
          'Upper Back',
        ],
      );
      expect(
        ExerciseFilter.availableCategories(catalog),
        ['a_squat', 'c_pull', 'f_bench', 'g_push', 'q_mobility'],
      );
    });
  });
}
