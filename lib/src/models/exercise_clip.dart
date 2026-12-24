import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:vector_math/vector_math_64.dart';

/// A byte range `[offset, offset + length)` inside a binary payload.
@immutable
class ByteSlice {
  /// Creates a byte slice.
  const ByteSlice({required this.offset, required this.length});

  /// Byte offset relative to the start of the payload.
  final int offset;

  /// Byte length of the section.
  final int length;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ByteSlice && other.offset == offset && other.length == length;

  @override
  int get hashCode => Object.hash(offset, length);

  @override
  String toString() => 'ByteSlice(offset: $offset, length: $length)';
}

/// Camera framing parameters for the whole exercise or a mistake guide.
@immutable
class ClipFraming {
  /// Creates a camera framing specification.
  const ClipFraming({
    required this.center,
    required this.from,
    required this.height,
    required this.width,
    this.radius,
  });

  /// Look-at target in world metres.
  final Vector3 center;

  /// Unit (or directional) vector from [center] toward the camera eye.
  final Vector3 from;

  /// Vertical framing span in metres.
  final double height;

  /// Horizontal framing span in metres.
  final double width;

  /// Optional geodesic highlight radius in metres (used by mistake guides).
  final double? radius;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ClipFraming &&
          other.center == center &&
          other.from == from &&
          other.height == height &&
          other.width == width &&
          other.radius == radius;

  @override
  int get hashCode => Object.hash(center, from, height, width, radius);
}

/// Axis-aligned bounding box of an exercise in world metres.
@immutable
class ClipBounds {
  /// Creates a bounding box.
  const ClipBounds({required this.min, required this.max});

  /// Minimum corner `(x, y, z)`.
  final Vector3 min;

  /// Maximum corner `(x, y, z)`.
  final Vector3 max;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ClipBounds && other.min == min && other.max == max;

  @override
  int get hashCode => Object.hash(min, max);
}

/// A soft circular shadow spot on the floor (`y = 0`).
@immutable
class ClipShadow {
  /// Creates a floor shadow spot.
  const ClipShadow({
    required this.x,
    required this.z,
    required this.radius,
    required this.opacity,
  });

  /// X position on the floor in metres.
  final double x;

  /// Z position on the floor in metres.
  final double z;

  /// Radius of the soft spot in metres.
  final double radius;

  /// Peak opacity in `[0, 1]`.
  final double opacity;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ClipShadow &&
          other.x == x &&
          other.z == z &&
          other.radius == radius &&
          other.opacity == opacity;

  @override
  int get hashCode => Object.hash(x, z, radius, opacity);
}

/// A stationary machine or equipment piece placed with a world transform.
@immutable
class ClipPiece {
  /// Creates a stationary piece placement.
  const ClipPiece({
    required this.name,
    required this.position,
    required this.rotation,
  });

  /// Equipment asset name (matches `equipment/<name>.{json,bin}`).
  final String name;

  /// World-space translation in metres.
  final Vector3 position;

  /// World-space orientation quaternion `(qx, qy, qz, qw)`.
  final Quaternion rotation;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ClipPiece &&
          other.name == name &&
          other.position == position &&
          other.rotation == rotation;

  @override
  int get hashCode => Object.hash(name, position, rotation);
}

/// Primitive geometry kind for procedural `parts` in a clip.
enum ClipPartShape {
  /// Cylinder between two endpoints (code `0`).
  cylinder(0),

  /// Box between two endpoints (code `1`).
  box(1),

  /// Sphere at an endpoint/midpoint (code `2`).
  ball(2);

  const ClipPartShape(this.code);

  /// Integer code stored in `ClipHeader.parts`.
  final int code;

  /// Resolves a [ClipPartShape] from its wire [code].
  static ClipPartShape fromCode(int code) {
    return switch (code) {
      0 => ClipPartShape.cylinder,
      1 => ClipPartShape.box,
      2 => ClipPartShape.ball,
      _ => throw FormatException('Unknown ClipPartShape code: $code'),
    };
  }
}

/// A procedural primitive part (e.g. cable, band, strap, bar segment).
@immutable
class ClipPart {
  /// Creates a procedural part.
  const ClipPart({
    required this.shape,
    required this.width,
    required this.depth,
    required this.color,
    this.fixedStart,
    this.fixedEnd,
  });

  /// Primitive shape type.
  final ClipPartShape shape;

  /// Cross-section width in metres.
  final double width;

  /// Cross-section depth in metres.
  final double depth;

  /// 24-bit RGB color (`0xRRGGBB`).
  final int color;

  /// Fixed start endpoint in metres, or `null` if driven by `<path>Parts`.
  final Vector3? fixedStart;

  /// Fixed end endpoint in metres, or `null` if driven by `<path>Parts`.
  final Vector3? fixedEnd;

  /// Whether this part moves per pose (endpoints come from `<path>Parts`).
  bool get isMoving => fixedStart == null || fixedEnd == null;
}

/// Parsed JSON header of a `TTF1` exercise clip.
@immutable
class ClipHeader {
  /// Creates a clip header.
  const ClipHeader({
    required this.rig,
    required this.rigHash,
    required this.fps,
    required this.steps,
    required this.paths,
    required this.counts,
    required this.colors,
    required this.layout,
    this.offsets = const [],
    this.timings = const {},
    this.overheadSwitch,
    this.prop,
    this.propJoints = const [],
    this.stationary,
    this.pieces = const [],
    this.rigid = const [],
    this.parts = const [],
    this.water,
    this.shadows = const [],
    this.bounds,
    this.camera,
    this.guides = const {},
  });

  /// Shared rig name (matches `rigs/<rig>.{json,bin}`).
  final String rig;

  /// Expected lowercase hex SHA-256 hash of `rigs/<rig>.bin`.
  final String rigHash;

  /// Nominal playback frame rate in frames per second.
  final double fps;

  /// Phase start frames grouped by movement phase.
  final List<List<int>> steps;

  /// Map from form ID (e.g. `good`, `flare`) to pose path section name.
  final Map<String, String> paths;

  /// Forms that add a fixed offset to the base pose.
  final List<String> offsets;

  /// Map from form ID to timing array section name that replaces `depth`.
  final Map<String, String> timings;

  /// Optional form ID where the bar switches to the other side of the head.
  final String? overheadSwitch;

  /// Index count per group: index `0` is rest-of-body, `1..N` are muscles.
  final List<int> counts;

  /// 24-bit RGB colors (`0xRRGGBB`) per group matching [counts].
  final List<int> colors;

  /// Optional moving prop equipment name.
  final String? prop;

  /// Joint names holding [prop]. If empty, [prop] follows `<path>Bar`.
  final List<String> propJoints;

  /// Optional stationary equipment name at the world origin.
  final String? stationary;

  /// Stationary equipment pieces with explicit world transforms.
  final List<ClipPiece> pieces;

  /// Names of rigid equipment parts whose transforms come from `<path>Rigid`.
  final List<String> rigid;

  /// Procedural primitive parts (moving or fixed).
  final List<ClipPart> parts;

  /// Optional water surface height in metres.
  final double? water;

  /// Floor shadow spots.
  final List<ClipShadow> shadows;

  /// Optional world-space bounding box of the exercise.
  final ClipBounds? bounds;

  /// Default overview camera framing.
  final ClipFraming? camera;

  /// Mistake guide camera framings keyed by mistake ID.
  final Map<String, ClipFraming> guides;

  /// Payload section map (`name -> ByteSlice`).
  final Map<String, ByteSlice> layout;

  /// Set of all unique equipment asset names required to render this clip.
  Set<String> get requiredEquipmentNames {
    final names = <String>{};
    if (prop != null && prop!.isNotEmpty) names.add(prop!);
    if (stationary != null && stationary!.isNotEmpty) names.add(stationary!);
    for (final piece in pieces) {
      names.add(piece.name);
    }
    names.addAll(rigid);
    return names;
  }
}

/// A parsed `TTF1` exercise clip containing its [header] and typed payload views.
class ExerciseClip {
  /// Creates an [ExerciseClip] from a parsed [header] and raw [payload] bytes.
  ExerciseClip({
    required this.header,
    required Uint8List payload,
  }) : _payload = payload;

  /// Parsed clip metadata header.
  final ClipHeader header;

  final Uint8List _payload;

  /// Whether [section] exists in [header] layout.
  bool hasSection(String section) => header.layout.containsKey(section);

  /// Reads a `float32` little-endian array for [section].
  Float32List float32Section(String section) {
    final slice = _requireSlice(section, 4);
    final byteOffset = _payload.offsetInBytes + slice.offset;
    final count = slice.length ~/ 4;
    if (Endian.host == Endian.little && byteOffset % 4 == 0) {
      return Float32List.view(_payload.buffer, byteOffset, count);
    }
    final data = ByteData.sublistView(
      _payload,
      slice.offset,
      slice.offset + slice.length,
    );
    final out = Float32List(count);
    for (var i = 0; i < count; i++) {
      out[i] = data.getFloat32(i * 4, Endian.little);
    }
    return out;
  }

  /// Reads a `uint16` little-endian array for [section].
  Uint16List uint16Section(String section) {
    final slice = _requireSlice(section, 2);
    final byteOffset = _payload.offsetInBytes + slice.offset;
    final count = slice.length ~/ 2;
    if (Endian.host == Endian.little && byteOffset.isEven) {
      return Uint16List.view(_payload.buffer, byteOffset, count);
    }
    final data = ByteData.sublistView(
      _payload,
      slice.offset,
      slice.offset + slice.length,
    );
    final out = Uint16List(count);
    for (var i = 0; i < count; i++) {
      out[i] = data.getUint16(i * 2, Endian.little);
    }
    return out;
  }

  /// Reads a `uint8` array for [section].
  Uint8List uint8Section(String section) {
    final slice = _requireSlice(section, 1);
    return Uint8List.sublistView(
      _payload,
      slice.offset,
      slice.offset + slice.length,
    );
  }

  /// Normalized movement progression (`[0, 1]`) per frame.
  late final Float32List depth = float32Section('depth');

  /// Triangle vertex indices ordered by muscle group (`header.counts`).
  late final Uint16List? faces =
      hasSection('faces') ? uint16Section('faces') : null;

  /// Number of frames in this clip.
  int get frameCount => depth.length;

  /// Returns skin vertex indices for a mistake [region] (`<region>L` and `<region>R`).
  List<int> regionVertices(String region) {
    final result = <int>[];
    for (final side in const ['L', 'R']) {
      final key = '$region$side';
      if (hasSection(key)) {
        result.addAll(uint16Section(key));
      }
    }
    return result;
  }

  ByteSlice _requireSlice(String section, int elementSize) {
    final slice = header.layout[section];
    if (slice == null) {
      throw FormatException('Missing TTF1 section "$section"');
    }
    if (slice.offset < 0 ||
        slice.length < 0 ||
        slice.offset + slice.length > _payload.lengthInBytes ||
        slice.length % elementSize != 0) {
      throw FormatException(
        'Invalid TTF1 section "$section" '
        '(offset=${slice.offset}, length=${slice.length}, '
        'payload=${_payload.lengthInBytes})',
      );
    }
    return slice;
  }
}
