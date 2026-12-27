import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:exercise_player_3d/src/models/body_anatomy.dart';

/// Pure-Dart parser, encoder, and clip-derivation helper for `anatomy/<sex>.{json,bin}` assets.
abstract final class AnatomyParser {
  static final RegExp _safeRigPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');

  /// Validates that [rig] is a single safe identifier path segment without traversal.
  ///
  /// Throws a [FormatException] if [rig] is empty, contains `'..'`, or includes
  /// characters outside `[A-Za-z0-9._-]`.
  static String validateRigName(String rig) {
    if (rig.isEmpty || rig.contains('..') || !_safeRigPattern.hasMatch(rig)) {
      throw FormatException(
        'Invalid anatomy rig name "$rig": must be a single safe identifier segment',
      );
    }
    return rig;
  }

  /// Parses a [BodyAnatomy] from its [headerJson] metadata and [binary] faces payload.
  ///
  /// Throws a [FormatException] if the JSON structure, rig identifier,
  /// muscle/count invariants, or binary slice bounds are invalid.
  static BodyAnatomy parse({
    required String headerJson,
    required Uint8List binary,
  }) {
    final Object? decoded;
    try {
      decoded = jsonDecode(headerJson);
    } on FormatException catch (e) {
      throw FormatException('Invalid anatomy JSON: ${e.message}');
    }
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Anatomy JSON must be an object');
    }

    final rig = decoded['rig'];
    if (rig is! String) {
      throw const FormatException(
        'Anatomy header missing non-empty string "rig"',
      );
    }
    validateRigName(rig);

    final muscles = _parseMuscles(decoded['muscles']);
    final counts = _parseCounts(decoded['counts']);
    if (counts.length != muscles.length) {
      throw FormatException(
        'Anatomy counts length (${counts.length}) must match muscles length (${muscles.length})',
      );
    }

    final slice = _parseFacesSlice(decoded['layout'], binary.lengthInBytes);
    final faces = _readUint16Slice(binary, slice.offset, slice.byteLength);

    var totalCounts = 0;
    for (final count in counts) {
      totalCounts += count;
    }
    if (totalCounts != faces.length) {
      throw FormatException(
        'Sum of anatomy counts ($totalCounts) does not match faces length (${faces.length})',
      );
    }

    return BodyAnatomy(
      rig: rig,
      muscles: muscles,
      counts: counts,
      faces: faces,
    );
  }

  /// Encodes [anatomy] into a JSON header and little-endian `uint16` binary payload.
  ///
  /// Throws a [FormatException] if [anatomy] violates header or face-count invariants.
  static ({String headerJson, Uint8List binary}) encode(BodyAnatomy anatomy) {
    validateRigName(anatomy.rig);
    if (anatomy.counts.length != anatomy.muscles.length) {
      throw FormatException(
        'Anatomy counts length (${anatomy.counts.length}) must match muscles length (${anatomy.muscles.length})',
      );
    }

    final seen = <String>{};
    for (final name in anatomy.muscles) {
      if (name.trim().isEmpty) {
        throw const FormatException('Anatomy muscle name must not be empty');
      }
      if (!seen.add(name)) {
        throw FormatException('Duplicate anatomy muscle name "$name"');
      }
    }

    var totalCounts = 0;
    for (final count in anatomy.counts) {
      if (count < 0) {
        throw FormatException('Negative anatomy face count: $count');
      }
      totalCounts += count;
    }
    if (totalCounts != anatomy.faces.length) {
      throw FormatException(
        'Sum of anatomy counts ($totalCounts) does not match faces length (${anatomy.faces.length})',
      );
    }

    final byteLength = anatomy.faces.length * 2;
    final binary = Uint8List(byteLength);
    final data = ByteData.sublistView(binary);
    for (var i = 0; i < anatomy.faces.length; i++) {
      data.setUint16(i * 2, anatomy.faces[i], Endian.little);
    }

    final headerJson = jsonEncode({
      'rig': anatomy.rig,
      'muscles': anatomy.muscles,
      'counts': anatomy.counts,
      'layout': {
        'faces': [0, byteLength],
      },
    });

    return (headerJson: headerJson, binary: binary);
  }

  /// Derives a deterministic [BodyAnatomy] by merging per-clip muscle face groups.
  ///
  /// For each clip, index `0` in `counts` (rest-of-body) is skipped, and groups
  /// `1..N` read `counts[g] ~/ 3` triangle indices from `faces` for
  /// `muscleNames[g - 1]`. Boundary overlaps across muscles are preserved, and
  /// muscles and per-muscle triangle indices are sorted canonically.
  static BodyAnatomy deriveFromFaceGroups({
    required String rig,
    required Iterable<
            ({List<String> muscleNames, List<int> counts, Uint16List faces})>
        clips,
  }) {
    validateRigName(rig);

    final byMuscle = <String, Set<int>>{};

    for (final clip in clips) {
      if (clip.counts.length <= 1 || clip.muscleNames.isEmpty) {
        continue;
      }

      var faceOffset = 0;
      for (var g = 1; g < clip.counts.length; g++) {
        final vertexCount = clip.counts[g];
        if (vertexCount < 0) {
          throw FormatException(
            'Negative clip face count ($vertexCount) at group $g',
          );
        }
        final triCount = vertexCount ~/ 3;
        final muscleIndex = g - 1;
        final start = math.min(faceOffset, clip.faces.length);
        final end = math.min(faceOffset + triCount, clip.faces.length);
        faceOffset += triCount;

        if (muscleIndex >= clip.muscleNames.length || start >= end) {
          continue;
        }
        final muscleName = clip.muscleNames[muscleIndex];
        if (muscleName.trim().isEmpty) {
          continue;
        }
        final target = byMuscle.putIfAbsent(muscleName, () => <int>{});
        for (var i = start; i < end; i++) {
          target.add(clip.faces[i]);
        }
      }
    }

    final sortedMuscles = byMuscle.keys.toList()..sort();
    final counts = <int>[];
    var totalFaces = 0;
    final sortedPerMuscle = <List<int>>[];
    for (final muscle in sortedMuscles) {
      final sortedFaces = byMuscle[muscle]!.toList()..sort();
      sortedPerMuscle.add(sortedFaces);
      counts.add(sortedFaces.length);
      totalFaces += sortedFaces.length;
    }

    final faces = Uint16List(totalFaces);
    var offset = 0;
    for (final group in sortedPerMuscle) {
      for (final tri in group) {
        faces[offset++] = tri;
      }
    }

    return BodyAnatomy(
      rig: rig,
      muscles: sortedMuscles,
      counts: counts,
      faces: faces,
    );
  }

  static List<String> _parseMuscles(Object? value) {
    if (value is! List<Object?>) {
      throw const FormatException('Expected string list for "muscles"');
    }
    final muscles = <String>[];
    final seen = <String>{};
    for (final item in value) {
      if (item is! String || item.trim().isEmpty) {
        throw const FormatException(
          'Each entry in "muscles" must be a non-empty string',
        );
      }
      if (!seen.add(item)) {
        throw FormatException('Duplicate muscle name "$item" in "muscles"');
      }
      muscles.add(item);
    }
    return muscles;
  }

  static List<int> _parseCounts(Object? value) {
    if (value is! List<Object?>) {
      throw const FormatException('Expected integer list for "counts"');
    }
    final counts = <int>[];
    for (final item in value) {
      if (item is! int || item < 0) {
        throw const FormatException(
          'Each entry in "counts" must be a non-negative integer',
        );
      }
      counts.add(item);
    }
    return counts;
  }

  static ({int offset, int byteLength}) _parseFacesSlice(
    Object? layoutValue,
    int binaryLength,
  ) {
    if (layoutValue is! Map<String, Object?>) {
      throw const FormatException('Missing or invalid "layout" map');
    }
    final facesValue = layoutValue['faces'];
    if (facesValue is! List<Object?> || facesValue.length != 2) {
      throw const FormatException(
        'Anatomy layout missing [offset, byteLength] for "faces"',
      );
    }
    final offset = facesValue[0];
    final byteLength = facesValue[1];
    if (offset is! int || byteLength is! int || offset < 0 || byteLength < 0) {
      throw const FormatException(
        'Anatomy "layout.faces" values must be non-negative integers',
      );
    }
    if (byteLength.isOdd) {
      throw FormatException(
        'Anatomy "layout.faces" byteLength ($byteLength) must be aligned to 2 bytes',
      );
    }
    if (offset > binaryLength || byteLength > binaryLength - offset) {
      throw FormatException(
        'Anatomy "layout.faces" [$offset, $byteLength] exceeds binary length ($binaryLength)',
      );
    }
    return (offset: offset, byteLength: byteLength);
  }

  static Uint16List _readUint16Slice(
    Uint8List binary,
    int offset,
    int byteLength,
  ) {
    final count = byteLength ~/ 2;
    if (count == 0) {
      return Uint16List(0);
    }
    final byteOffset = binary.offsetInBytes + offset;
    if (Endian.host == Endian.little && byteOffset.isEven) {
      return Uint16List.view(binary.buffer, byteOffset, count);
    }
    final data = ByteData.sublistView(binary, offset, offset + byteLength);
    final out = Uint16List(count);
    for (var i = 0; i < count; i++) {
      out[i] = data.getUint16(i * 2, Endian.little);
    }
    return out;
  }
}
