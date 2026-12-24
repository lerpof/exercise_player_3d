import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// Visual backdrop and lighting theme for `ExercisePlayer3D`.
@immutable
class ExerciseTheme {
  /// Creates a custom [ExerciseTheme].
  const ExerciseTheme({
    required this.halo,
    required this.middle,
    required this.edge,
    required this.rimLight,
    this.shadowColor = const Color(0xFF000000),
    this.bodyBaseColor,
  });

  /// Soft blue studio theme (default).
  static const ExerciseTheme softBlue = ExerciseTheme(
    halo: Color(0xFFEAF2FB),
    middle: Color(0xFFD2E2F4),
    edge: Color(0xFFB5CBE6),
    rimLight: Color(0xFFD8E8FF),
  );

  /// Warm neutral sand studio theme.
  static const ExerciseTheme warmSand = ExerciseTheme(
    halo: Color(0xFFF7F2EA),
    middle: Color(0xFFE9DFD1),
    edge: Color(0xFFD6C7B3),
    rimLight: Color(0xFFFFEFE0),
  );

  /// High-contrast dark slate studio theme.
  static const ExerciseTheme slateDark = ExerciseTheme(
    halo: Color(0xFF283244),
    middle: Color(0xFF1B2331),
    edge: Color(0xFF111722),
    rimLight: Color(0xFF8AB4F8),
  );

  /// Clean light neutral studio theme.
  static const ExerciseTheme studioLight = ExerciseTheme(
    halo: Color(0xFFFAFAFC),
    middle: Color(0xFFEFEFF4),
    edge: Color(0xFFDFE1E8),
    rimLight: Color(0xFFFFFFFF),
  );

  /// Center glow color behind the figure.
  final Color halo;

  /// Mid-radius backdrop color.
  final Color middle;

  /// Outer edge vignette color.
  final Color edge;

  /// Rim light tint color applied to the 3D lighting model.
  final Color rimLight;

  /// Base color for floor contact shadows.
  final Color shadowColor;

  /// Optional override for the base body skin color (defaults to clip header color).
  final Color? bodyBaseColor;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ExerciseTheme &&
          other.halo == halo &&
          other.middle == middle &&
          other.edge == edge &&
          other.rimLight == rimLight &&
          other.shadowColor == shadowColor &&
          other.bodyBaseColor == bodyBaseColor;

  @override
  int get hashCode => Object.hash(
        halo,
        middle,
        edge,
        rimLight,
        shadowColor,
        bodyBaseColor,
      );
}
