import 'dart:convert';
import 'dart:typed_data';

import 'package:exercise_player_3d/src/models/exercise_clip.dart';
import 'package:vector_math/vector_math_64.dart';

/// Exception thrown when a `TTF1` clip, rig, equipment, or catalog payload is malformed.
class Ttf1FormatException extends FormatException {
  /// Creates a [Ttf1FormatException] with [message].
  const Ttf1FormatException(super.message);
}

/// Parser for little-endian `TTF1` binary exercise clips.
///
/// Binary layout:
/// - Bytes `0..3`: ASCII `TTF1` (`0x54 0x54 0x46 0x31`)
/// - Bytes `4..7`: `uint32` little-endian payload offset (multiple of 16)
/// - Bytes `8..payloadOffset`: space-padded UTF-8 JSON header
/// - Bytes `payloadOffset..end`: binary typed-array payload
abstract final class Ttf1Parser {
  /// Magic bytes `'TTF1'` in ASCII.
  static const List<int> magicBytes = <int>[0x54, 0x54, 0x46, 0x31];

  /// Parses only the JSON [ClipHeader] from [bytes] without validating the payload.
  ///
  /// Useful for lazy remote loaders that inspect `rig`, `rigHash`, and equipment
  /// names immediately after downloading a clip.
  static ClipHeader parseHeader(Uint8List bytes) {
    final payloadOffset = _readPayloadOffset(bytes, requirePayload: false);
    if (payloadOffset > bytes.lengthInBytes) {
      throw Ttf1FormatException(
        'TTF1 header truncated: need $payloadOffset bytes, got ${bytes.lengthInBytes}',
      );
    }
    final headerBytes = Uint8List.sublistView(bytes, 8, payloadOffset);
    final rawJson = utf8.decode(headerBytes).trim();
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException catch (e) {
      throw Ttf1FormatException('Invalid TTF1 JSON header: ${e.message}');
    }
    if (decoded is! Map<String, Object?>) {
      throw const Ttf1FormatException('TTF1 JSON header must be a JSON object');
    }
    return parseHeaderJson(decoded);
  }

  /// Parses a complete [ExerciseClip] from [bytes].
  static ExerciseClip parseClip(Uint8List bytes) {
    final payloadOffset = _readPayloadOffset(bytes, requirePayload: true);
    final header = parseHeader(Uint8List.sublistView(bytes, 0, payloadOffset));
    final payload = Uint8List.sublistView(bytes, payloadOffset);
    return ExerciseClip(header: header, payload: payload);
  }

  /// Parses a [ClipHeader] from an already-decoded JSON map.
  static ClipHeader parseHeaderJson(Map<String, Object?> json) {
    final rig = json['rig'];
    final rigHash = json['rigHash'];
    final fps = json['fps'];
    if (rig is! String || rigHash is! String || fps is! num) {
      throw const Ttf1FormatException(
        'TTF1 header missing required rig, rigHash, or fps fields',
      );
    }

    final layout = parseLayoutMap(json['layout']);
    final counts = parseIntList(json['counts'], 'counts');
    final colors = parseIntList(json['colors'], 'colors');

    final rawSteps = json['steps'];
    final steps = <List<int>>[];
    if (rawSteps is List<Object?>) {
      for (final group in rawSteps) {
        if (group is List<Object?>) {
          steps.add(
            List<int>.unmodifiable(
              group.map((v) => _expectNum(v, 'steps').toInt()),
            ),
          );
        }
      }
    }

    final paths = _parseStringMap(json['paths'], 'paths');
    final timings = json['timings'] == null
        ? const <String, String>{}
        : _parseStringMap(json['timings'], 'timings');
    final offsets = json['offsets'] == null
        ? const <String>[]
        : parseStringList(json['offsets'], 'offsets');
    final propJoints = json['propJoints'] == null
        ? const <String>[]
        : parseStringList(json['propJoints'], 'propJoints');
    final rigid = json['rigid'] == null
        ? const <String>[]
        : parseStringList(json['rigid'], 'rigid');

    final pieces = <ClipPiece>[];
    final rawPieces = json['pieces'];
    if (rawPieces is List<Object?>) {
      for (final item in rawPieces) {
        if (item is! List<Object?> || item.length < 8 || item[0] is! String) {
          throw const Ttf1FormatException('Invalid piece entry in TTF1 header');
        }
        pieces.add(
          ClipPiece(
            name: item[0]! as String,
            position: Vector3(
              _expectNum(item[1], 'piece.x').toDouble(),
              _expectNum(item[2], 'piece.y').toDouble(),
              _expectNum(item[3], 'piece.z').toDouble(),
            ),
            rotation: Quaternion(
              _expectNum(item[4], 'piece.qx').toDouble(),
              _expectNum(item[5], 'piece.qy').toDouble(),
              _expectNum(item[6], 'piece.qz').toDouble(),
              _expectNum(item[7], 'piece.qw').toDouble(),
            ),
          ),
        );
      }
    }

    final parts = <ClipPart>[];
    final rawParts = json['parts'];
    if (rawParts is List<Object?>) {
      for (final item in rawParts) {
        if (item is! List<Object?> || item.length < 4) {
          throw const Ttf1FormatException('Invalid part entry in TTF1 header');
        }
        final shape =
            ClipPartShape.fromCode(_expectNum(item[0], 'part.shape').toInt());
        final width = _expectNum(item[1], 'part.width').toDouble();
        final depth = _expectNum(item[2], 'part.depth').toDouble();
        final color = _expectNum(item[3], 'part.color').toInt();
        Vector3? start;
        Vector3? end;
        if (item.length >= 10) {
          start = Vector3(
            _expectNum(item[4], 'part.x0').toDouble(),
            _expectNum(item[5], 'part.y0').toDouble(),
            _expectNum(item[6], 'part.z0').toDouble(),
          );
          end = Vector3(
            _expectNum(item[7], 'part.x1').toDouble(),
            _expectNum(item[8], 'part.y1').toDouble(),
            _expectNum(item[9], 'part.z1').toDouble(),
          );
        }
        parts.add(
          ClipPart(
            shape: shape,
            width: width,
            depth: depth,
            color: color,
            fixedStart: start,
            fixedEnd: end,
          ),
        );
      }
    }

    final shadows = <ClipShadow>[];
    final rawShadows = json['shadows'];
    if (rawShadows is List<Object?>) {
      for (final item in rawShadows) {
        if (item is! List<Object?> || item.length < 4) {
          throw const Ttf1FormatException(
            'Invalid shadow entry in TTF1 header',
          );
        }
        shadows.add(
          ClipShadow(
            x: _expectNum(item[0], 'shadow.x').toDouble(),
            z: _expectNum(item[1], 'shadow.z').toDouble(),
            radius: _expectNum(item[2], 'shadow.radius').toDouble(),
            opacity: _expectNum(item[3], 'shadow.opacity').toDouble(),
          ),
        );
      }
    }

    ClipBounds? bounds;
    final rawBounds = json['bounds'];
    if (rawBounds is List<Object?> && rawBounds.length >= 2) {
      bounds = ClipBounds(
        min: _parseVec3(rawBounds[0], 'bounds.min'),
        max: _parseVec3(rawBounds[1], 'bounds.max'),
      );
    }

    final camera =
        json['camera'] == null ? null : _parseFraming(json['camera'], 'camera');

    final guides = <String, ClipFraming>{};
    final rawGuides = json['guides'];
    if (rawGuides is Map<String, Object?>) {
      for (final entry in rawGuides.entries) {
        guides[entry.key] = _parseFraming(entry.value, 'guides.${entry.key}');
      }
    }

    final rawWater = json['water'];

    return ClipHeader(
      rig: rig,
      rigHash: rigHash,
      fps: fps.toDouble(),
      steps: List<List<int>>.unmodifiable(steps),
      paths: Map<String, String>.unmodifiable(paths),
      offsets: List<String>.unmodifiable(offsets),
      timings: Map<String, String>.unmodifiable(timings),
      overheadSwitch: json['overheadSwitch'] as String?,
      counts: List<int>.unmodifiable(counts),
      colors: List<int>.unmodifiable(colors),
      prop: json['prop'] as String?,
      propJoints: List<String>.unmodifiable(propJoints),
      stationary: json['stationary'] as String?,
      pieces: List<ClipPiece>.unmodifiable(pieces),
      rigid: List<String>.unmodifiable(rigid),
      parts: List<ClipPart>.unmodifiable(parts),
      water: rawWater is num ? rawWater.toDouble() : null,
      shadows: List<ClipShadow>.unmodifiable(shadows),
      bounds: bounds,
      camera: camera,
      guides: Map<String, ClipFraming>.unmodifiable(guides),
      layout: Map<String, ByteSlice>.unmodifiable(layout),
    );
  }

  static int _readPayloadOffset(
    Uint8List bytes, {
    required bool requirePayload,
  }) {
    if (bytes.lengthInBytes < 16) {
      throw Ttf1FormatException(
        'TTF1 buffer too short (${bytes.lengthInBytes} bytes)',
      );
    }
    for (var i = 0; i < 4; i++) {
      if (bytes[i] != magicBytes[i]) {
        throw const Ttf1FormatException('Invalid TTF1 magic bytes');
      }
    }
    final data = ByteData.sublistView(bytes, 4, 8);
    final payloadOffset = data.getUint32(0, Endian.little);
    if (payloadOffset < 16 || payloadOffset % 16 != 0) {
      throw Ttf1FormatException(
        'Invalid TTF1 payload offset: $payloadOffset (must be >= 16 and multiple of 16)',
      );
    }
    if (requirePayload && payloadOffset >= bytes.lengthInBytes) {
      throw Ttf1FormatException(
        'TTF1 payload offset $payloadOffset exceeds buffer length ${bytes.lengthInBytes}',
      );
    }
    return payloadOffset;
  }
}

/// Parses a JSON `layout` object (`{name: [offset, length]}`).
Map<String, ByteSlice> parseLayoutMap(Object? value) {
  if (value is! Map<String, Object?>) {
    throw const Ttf1FormatException('Missing or invalid layout map');
  }
  final out = <String, ByteSlice>{};
  for (final entry in value.entries) {
    final span = entry.value;
    if (span is! List<Object?> || span.length < 2) {
      throw Ttf1FormatException('Invalid layout slice for "${entry.key}"');
    }
    final offset = _expectNum(span[0], '${entry.key}.offset').toInt();
    final length = _expectNum(span[1], '${entry.key}.length').toInt();
    if (offset < 0 || length < 0) {
      throw Ttf1FormatException('Negative layout slice for "${entry.key}"');
    }
    out[entry.key] = ByteSlice(offset: offset, length: length);
  }
  return out;
}

/// Parses a JSON array of integers.
List<int> parseIntList(Object? value, String field) {
  if (value is! List<Object?>) {
    throw Ttf1FormatException('Expected int list for "$field"');
  }
  return value.map((v) => _expectNum(v, field).toInt()).toList();
}

/// Parses a JSON array of strings.
List<String> parseStringList(Object? value, String field) {
  if (value is! List<Object?>) {
    throw Ttf1FormatException('Expected string list for "$field"');
  }
  return value.map((v) {
    if (v is! String) {
      throw Ttf1FormatException('Expected string element in "$field"');
    }
    return v;
  }).toList();
}

/// Reads a validated little-endian `Float32List` slice from [bytes].
Float32List readFloat32Slice(
  Uint8List bytes,
  Map<String, ByteSlice> layout,
  String key,
) {
  final slice = _requireBinarySlice(bytes, layout, key, 4);
  final byteOffset = bytes.offsetInBytes + slice.offset;
  final count = slice.length ~/ 4;
  if (Endian.host == Endian.little && byteOffset % 4 == 0) {
    return Float32List.view(bytes.buffer, byteOffset, count);
  }
  final data =
      ByteData.sublistView(bytes, slice.offset, slice.offset + slice.length);
  final out = Float32List(count);
  for (var i = 0; i < count; i++) {
    out[i] = data.getFloat32(i * 4, Endian.little);
  }
  return out;
}

/// Reads a validated little-endian `Uint16List` slice from [bytes].
Uint16List readUint16Slice(
  Uint8List bytes,
  Map<String, ByteSlice> layout,
  String key,
) {
  final slice = _requireBinarySlice(bytes, layout, key, 2);
  final byteOffset = bytes.offsetInBytes + slice.offset;
  final count = slice.length ~/ 2;
  if (Endian.host == Endian.little && byteOffset.isEven) {
    return Uint16List.view(bytes.buffer, byteOffset, count);
  }
  final data =
      ByteData.sublistView(bytes, slice.offset, slice.offset + slice.length);
  final out = Uint16List(count);
  for (var i = 0; i < count; i++) {
    out[i] = data.getUint16(i * 2, Endian.little);
  }
  return out;
}

/// Reads a validated `Uint8List` slice from [bytes].
Uint8List readUint8Slice(
  Uint8List bytes,
  Map<String, ByteSlice> layout,
  String key,
) {
  final slice = _requireBinarySlice(bytes, layout, key, 1);
  return Uint8List.sublistView(
    bytes,
    slice.offset,
    slice.offset + slice.length,
  );
}

ByteSlice _requireBinarySlice(
  Uint8List bytes,
  Map<String, ByteSlice> layout,
  String key,
  int elementSize,
) {
  final slice = layout[key];
  if (slice == null) {
    throw Ttf1FormatException('Missing binary section "$key"');
  }
  if (slice.offset + slice.length > bytes.lengthInBytes ||
      slice.length % elementSize != 0) {
    throw Ttf1FormatException(
      'Damaged binary section "$key" '
      '(offset=${slice.offset}, length=${slice.length}, total=${bytes.lengthInBytes})',
    );
  }
  return slice;
}

Map<String, String> _parseStringMap(Object? value, String field) {
  if (value is! Map<String, Object?>) {
    throw Ttf1FormatException('Expected string map for "$field"');
  }
  final out = <String, String>{};
  for (final entry in value.entries) {
    final v = entry.value;
    if (v is! String) {
      throw Ttf1FormatException(
        'Expected string value in "$field.${entry.key}"',
      );
    }
    out[entry.key] = v;
  }
  return out;
}

ClipFraming _parseFraming(Object? value, String field) {
  if (value is! Map<String, Object?>) {
    throw Ttf1FormatException('Expected framing object for "$field"');
  }
  final radius = value['radius'];
  return ClipFraming(
    center: _parseVec3(value['center'], '$field.center'),
    from: _parseVec3(value['from'], '$field.from'),
    height: _expectNum(value['height'], '$field.height').toDouble(),
    width: _expectNum(value['width'], '$field.width').toDouble(),
    radius: radius is num ? radius.toDouble() : null,
  );
}

Vector3 _parseVec3(Object? value, String field) {
  if (value is! List<Object?> || value.length < 3) {
    throw Ttf1FormatException('Expected 3-element vector for "$field"');
  }
  return Vector3(
    _expectNum(value[0], '$field[0]').toDouble(),
    _expectNum(value[1], '$field[1]').toDouble(),
    _expectNum(value[2], '$field[2]').toDouble(),
  );
}

num _expectNum(Object? value, String field) {
  if (value is num) return value;
  throw Ttf1FormatException('Expected number for "$field"');
}
