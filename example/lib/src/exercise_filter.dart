import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:flutter/foundation.dart';

const Object _sentinel = Object();
final _singleLetterPrefixPattern = RegExp(r'^[a-zA-Z]$');

/// Formats a catalog `set` key (e.g. `f_bench`) into a readable category label.
///
/// Strips a leading single-letter prefix followed by an underscore if present,
/// replaces remaining underscores with spaces, and title-cases each word.
String formatExerciseCategory(String setKey) {
  var normalized = setKey.trim();
  if (normalized.isEmpty) return '';

  if (normalized.length > 2 &&
      normalized[1] == '_' &&
      _singleLetterPrefixPattern.hasMatch(normalized[0])) {
    normalized = normalized.substring(2);
  }

  return normalized
      .split('_')
      .where((word) => word.isNotEmpty)
      .map(
        (word) => '${word[0].toUpperCase()}${word.substring(1).toLowerCase()}',
      )
      .join(' ');
}

/// Immutable filter configuration for browsing an [Exercise] catalog.
@immutable
class ExerciseFilter {
  /// Creates an exercise catalog filter.
  const ExerciseFilter({
    this.query = '',
    this.muscle,
    this.primaryMuscleOnly = false,
    this.category,
  });

  /// Free-text query matched against exercise name, ID, and muscle names.
  final String query;

  /// Selected muscle group name, or `null` for all muscles.
  final String? muscle;

  /// Whether [muscle] must be a primary mover (`share >= 1.0`).
  final bool primaryMuscleOnly;

  /// Selected movement category (`Exercise.set`), or `null` for all categories.
  final String? category;

  /// Number of active filter dimensions (query, muscle, category).
  int get activeFilterCount {
    var count = 0;
    if (query.trim().isNotEmpty) count++;
    if (muscle != null) count++;
    if (category != null) count++;
    return count;
  }

  /// Whether any search query, muscle, or category filter is active.
  bool get hasActiveFilters => activeFilterCount > 0;

  /// Returns a copy of this filter with the given fields updated.
  ///
  /// Passing `null` for [muscle] or [category] explicitly clears that filter.
  ExerciseFilter copyWith({
    String? query,
    Object? muscle = _sentinel,
    bool? primaryMuscleOnly,
    Object? category = _sentinel,
  }) {
    final nextMuscle =
        identical(muscle, _sentinel) ? this.muscle : muscle as String?;
    return ExerciseFilter(
      query: query ?? this.query,
      muscle: nextMuscle,
      primaryMuscleOnly:
          nextMuscle != null && (primaryMuscleOnly ?? this.primaryMuscleOnly),
      category:
          identical(category, _sentinel) ? this.category : category as String?,
    );
  }

  /// Returns an empty [ExerciseFilter] with all criteria reset.
  ExerciseFilter clear() => const ExerciseFilter();

  /// Returns the exercises in [catalog] matching all active filter criteria.
  List<Exercise> apply(List<Exercise> catalog) {
    final trimmedQuery = query.trim().toLowerCase();
    return catalog.where((exercise) {
      if (trimmedQuery.isNotEmpty) {
        final matchesQuery =
            exercise.name.toLowerCase().contains(trimmedQuery) ||
                exercise.id.toLowerCase().contains(trimmedQuery) ||
                exercise.muscles.any(
                  (m) => m.name.toLowerCase().contains(trimmedQuery),
                );
        if (!matchesQuery) return false;
      }

      if (muscle != null) {
        final matchesMuscle = exercise.muscles.any(
          (m) => m.name == muscle && (!primaryMuscleOnly || m.share >= 1.0),
        );
        if (!matchesMuscle) return false;
      }

      if (category != null && exercise.set != category) {
        return false;
      }

      return true;
    }).toList();
  }

  /// Returns sorted unique muscle group names across [catalog].
  static List<String> availableMuscles(List<Exercise> catalog) {
    final muscles = <String>{};
    for (final exercise in catalog) {
      for (final m in exercise.muscles) {
        if (m.name.isNotEmpty) muscles.add(m.name);
      }
    }
    return muscles.toList()..sort();
  }

  /// Returns sorted unique movement category (`Exercise.set`) keys across [catalog].
  static List<String> availableCategories(List<Exercise> catalog) {
    final categories = <String>{};
    for (final exercise in catalog) {
      final setKey = exercise.set;
      if (setKey != null && setKey.isNotEmpty) categories.add(setKey);
    }
    return categories.toList()..sort();
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ExerciseFilter &&
          other.query == query &&
          other.muscle == muscle &&
          other.primaryMuscleOnly == primaryMuscleOnly &&
          other.category == category;

  @override
  int get hashCode => Object.hash(query, muscle, primaryMuscleOnly, category);
}
