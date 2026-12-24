import 'package:flutter/foundation.dart';

/// Anatomical body variant for an exercise clip.
enum ExerciseSex {
  /// Male body rig and skin texture.
  male('male'),

  /// Female body rig and skin texture.
  female('female');

  const ExerciseSex(this.key);

  /// Wire/file suffix used in `clips/<id>-<key>.bin` and `skins/<key>.jpg`.
  final String key;
}

/// A muscle group targeted by an [Exercise].
@immutable
class ExerciseMuscle {
  /// Creates a targeted muscle entry.
  const ExerciseMuscle({
    required this.name,
    required this.share,
  });

  /// Parses an [ExerciseMuscle] from a `catalog.json` object.
  factory ExerciseMuscle.fromJson(Map<String, Object?> json) {
    final name = json['name'];
    final share = json['share'];
    if (name is! String || share is! num) {
      throw const FormatException('Invalid ExerciseMuscle JSON');
    }
    return ExerciseMuscle(name: name, share: share.toDouble());
  }

  /// Display name of the muscle group (e.g. `Chest`, `Quads`).
  final String name;

  /// Relative activation share in `(0, 1]`; the primary mover has `1.0`.
  final double share;

  /// Converts this muscle entry back to a JSON map.
  Map<String, Object?> toJson() => {'name': name, 'share': share};

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ExerciseMuscle &&
          other.name == name &&
          other.share == share;

  @override
  int get hashCode => Object.hash(name, share);

  @override
  String toString() => 'ExerciseMuscle(name: $name, share: $share)';
}

/// A common coaching mistake available for an [Exercise].
@immutable
class ExerciseMistake {
  /// Creates a coaching mistake entry.
  const ExerciseMistake({
    required this.id,
    required this.region,
    required this.label,
  });

  /// Parses an [ExerciseMistake] from a `catalog.json` object.
  factory ExerciseMistake.fromJson(Map<String, Object?> json) {
    final id = json['id'];
    final region = json['region'];
    final label = json['label'];
    if (id is! String || region is! String || label is! String) {
      throw const FormatException('Invalid ExerciseMistake JSON');
    }
    return ExerciseMistake(id: id, region: region, label: label);
  }

  /// Form identifier matching a key in the clip's `paths`/`timings`/`offsets`.
  final String id;

  /// Anatomical region key highlighted on the mesh (e.g. `elbows`, `knees`).
  final String region;

  /// Human-readable coaching label describing the mistake.
  final String label;

  /// Converts this mistake entry back to a JSON map.
  Map<String, Object?> toJson() => {
        'id': id,
        'region': region,
        'label': label,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ExerciseMistake &&
          other.id == id &&
          other.region == region &&
          other.label == label;

  @override
  int get hashCode => Object.hash(id, region, label);

  @override
  String toString() =>
      'ExerciseMistake(id: $id, region: $region, label: $label)';
}

/// Metadata for a single exercise from `catalog.json`.
@immutable
class Exercise {
  /// Creates an exercise catalog entry.
  const Exercise({
    required this.id,
    required this.name,
    required this.muscles,
    required this.mistakes,
    required this.frames,
    required this.fps,
    this.set,
  });

  /// Parses an [Exercise] from a `catalog.json` object.
  factory Exercise.fromJson(Map<String, Object?> json) {
    final id = json['id'];
    final name = json['name'];
    final rawMuscles = json['muscles'];
    final rawMistakes = json['mistakes'];
    final frames = json['frames'];
    final fps = json['fps'];
    final set = json['set'];

    if (id is! String ||
        name is! String ||
        rawMuscles is! List<Object?> ||
        rawMistakes is! List<Object?> ||
        frames is! num ||
        fps is! num) {
      throw const FormatException('Invalid Exercise JSON');
    }

    return Exercise(
      id: id,
      name: name,
      muscles: List<ExerciseMuscle>.unmodifiable(
        rawMuscles.map(
          (e) => ExerciseMuscle.fromJson(_expectMap(e, 'muscle')),
        ),
      ),
      mistakes: List<ExerciseMistake>.unmodifiable(
        rawMistakes.map(
          (e) => ExerciseMistake.fromJson(_expectMap(e, 'mistake')),
        ),
      ),
      frames: frames.toInt(),
      fps: fps.toDouble(),
      set: set is String ? set : null,
    );
  }

  /// Unique exercise slug (e.g. `barbell-bench-press`).
  final String id;

  /// Human-readable exercise name.
  final String name;

  /// Targeted muscles in the same order as clip muscle groups (index 1..N).
  final List<ExerciseMuscle> muscles;

  /// Available coaching mistakes for form comparison.
  final List<ExerciseMistake> mistakes;

  /// Number of frames in one movement cycle.
  final int frames;

  /// Nominal playback frame rate in frames per second.
  final double fps;

  /// Optional motion set identifier from the source generator.
  final String? set;

  /// Converts this exercise back to a JSON map.
  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'muscles': muscles.map((m) => m.toJson()).toList(),
        'mistakes': mistakes.map((m) => m.toJson()).toList(),
        'frames': frames,
        'fps': fps,
        if (set != null) 'set': set,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Exercise &&
          other.id == id &&
          other.name == name &&
          listEquals(other.muscles, muscles) &&
          listEquals(other.mistakes, mistakes) &&
          other.frames == frames &&
          other.fps == fps &&
          other.set == set;

  @override
  int get hashCode => Object.hash(
        id,
        name,
        Object.hashAll(muscles),
        Object.hashAll(mistakes),
        frames,
        fps,
        set,
      );

  @override
  String toString() => 'Exercise(id: $id, name: $name, frames: $frames)';
}

Map<String, Object?> _expectMap(Object? value, String field) {
  if (value is Map<String, Object?>) return value;
  throw FormatException('Expected object for $field');
}
