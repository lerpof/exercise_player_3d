import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Builds a valid little-endian `TTF1` binary clip buffer from a JSON [header]
/// map and raw [payload] bytes.
Uint8List buildSyntheticTtf1({
  required Map<String, Object?> header,
  required Uint8List payload,
}) {
  final jsonBytes = utf8.encode(jsonEncode(header));
  final rawEnd = 8 + jsonBytes.length;
  final payloadOffset = ((rawEnd + 15) ~/ 16) * 16;
  final out = Uint8List(payloadOffset + payload.length);
  // Magic 'TTF1'
  out[0] = 0x54;
  out[1] = 0x54;
  out[2] = 0x46;
  out[3] = 0x31;
  ByteData.sublistView(out, 4, 8).setUint32(0, payloadOffset, Endian.little);
  out.setRange(8, 8 + jsonBytes.length, jsonBytes);
  // Pad with ASCII spaces (0x20)
  for (var i = 8 + jsonBytes.length; i < payloadOffset; i++) {
    out[i] = 0x20;
  }
  out.setRange(payloadOffset, out.length, payload);
  return out;
}

/// Builds a minimal valid rig `.json` string, `.bin` bytes, and its SHA-256 hash.
({String json, Uint8List bin, String sha256Hex}) buildSyntheticRig({
  List<String> joints = const ['pelvis', 'upperL'],
}) {
  // 3 drawn vertices, 3 seamless skin vertices, 1 triangle
  final weld = Uint16List.fromList([0, 1, 2]);
  final uv = Uint16List.fromList([0, 0, 65535, 0, 32768, 65535]);
  final indices = Uint16List.fromList([0, 1, 2]);
  final spans = Uint8List.fromList([1, 1, 1]);
  final bones = Uint8List.fromList([0, 0, if (joints.length > 1) 1 else 0]);
  final bind = Float32List.fromList([
    // v0: (0, 0, 0), w=1
    0, 0, 0, 1,
    // v1: (1, 0, 0), w=1
    1, 0, 0, 1,
    // v2: (0, 1, 0), w=1
    0, 1, 0, 1,
  ]);

  final builder = BytesBuilder();
  final layout = <String, List<int>>{};

  void addSection(String name, TypedData data, {int align = 4}) {
    final rem = builder.length % align;
    if (rem != 0) {
      builder.add(Uint8List(align - rem));
    }
    final offset = builder.length;
    final bytes =
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    builder.add(bytes);
    layout[name] = [offset, bytes.length];
  }

  addSection('weld', weld, align: 2);
  addSection('uv', uv, align: 2);
  addSection('indices', indices, align: 2);
  addSection('spans', spans, align: 1);
  addSection('bones', bones, align: 1);
  addSection('bind', bind);

  final bin = builder.toBytes();
  final hash = sha256.convert(bin).toString();
  final jsonStr = jsonEncode({
    'layout': layout,
    'joints': joints,
    'counts': [3],
    'colors': [0xBDC6C7],
  });

  return (json: jsonStr, bin: bin, sha256Hex: hash);
}

/// Builds a minimal valid equipment `.json` string and `.bin` bytes.
({String json, Uint8List bin}) buildSyntheticEquipment() {
  final positions = Float32List.fromList([
    -0.5,
    0,
    0,
    0.5,
    0,
    0,
    0,
    0.5,
    0,
  ]);
  final normals = Float32List.fromList([
    0,
    0,
    1,
    0,
    0,
    1,
    0,
    0,
    1,
  ]);
  final indices = Uint16List.fromList([0, 1, 2]);

  final builder = BytesBuilder();
  final layout = <String, List<int>>{};

  void addSection(String name, TypedData data, {int align = 4}) {
    final rem = builder.length % align;
    if (rem != 0) builder.add(Uint8List(align - rem));
    final offset = builder.length;
    final bytes =
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    builder.add(bytes);
    layout[name] = [offset, bytes.length];
  }

  addSection('positions', positions);
  addSection('normals', normals);
  addSection('indices', indices, align: 2);

  final bin = builder.toBytes();
  final jsonStr = jsonEncode({
    'layout': layout,
    'counts': [3],
    'colors': [0xD4D4D4],
  });

  return (json: jsonStr, bin: bin);
}

/// Builds a minimal valid `TTF1` clip matching [rigHash] with 2 frames & 2 poses.
Uint8List buildSyntheticClip({
  required String rigHash,
  String rig = 'body-grip-male',
  int jointCount = 2,
  String? prop,
  String? stationary,
  List<List<Object>>? pieces,
  List<String>? rigid,
}) {
  // 2 frames of depth: [0.0, 1.0]
  final depth = Float32List.fromList([0.0, 1.0]);
  // 2 poses * jointCount * 12 floats (identity 3x4 matrices, pose 1 shifted by +0.5 on Y)
  final good = Float32List(2 * jointCount * 12);
  for (var pose = 0; pose < 2; pose++) {
    for (var j = 0; j < jointCount; j++) {
      final base = (pose * jointCount + j) * 12;
      good[base + 0] = 1;
      good[base + 5] = 1;
      good[base + 10] = 1;
      good[base + 7] = pose * 0.5; // ty
    }
  }
  final faces = Uint16List.fromList([0]);
  final elbowsL = Uint16List.fromList([1]);
  final elbowsR = Uint16List.fromList([2]);

  final builder = BytesBuilder();
  final layout = <String, List<int>>{};

  void addSection(String name, TypedData data, {int align = 4}) {
    final rem = builder.length % align;
    if (rem != 0) builder.add(Uint8List(align - rem));
    final offset = builder.length;
    final bytes =
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    builder.add(bytes);
    layout[name] = [offset, bytes.length];
  }

  addSection('depth', depth);
  addSection('good', good);
  addSection('faces', faces, align: 2);
  addSection('elbowsL', elbowsL, align: 2);
  addSection('elbowsR', elbowsR, align: 2);

  final header = <String, Object?>{
    'rig': rig,
    'rigHash': rigHash,
    'fps': 30,
    'steps': [
      [0],
    ],
    'paths': {'good': 'good'},
    'counts': [0, 3],
    'colors': [0xBDC6C7, 0xFF5A4E],
    'camera': {
      'center': [0.0, 0.9, 0.0],
      'from': [0.0, 0.2, 1.0],
      'height': 2.0,
      'width': 2.0,
    },
    'guides': {
      'flare': {
        'center': [0.0, 0.8, 0.0],
        'from': [0.5, 0.5, 0.7],
        'height': 1.2,
        'width': 1.2,
        'radius': 0.1,
      },
    },
    'bounds': [
      [-1.0, 0.0, -1.0],
      [1.0, 2.0, 1.0],
    ],
    'shadows': [
      [0.0, 0.0, 0.2, 0.1],
    ],
    if (prop != null) 'prop': prop,
    if (stationary != null) 'stationary': stationary,
    if (pieces != null) 'pieces': pieces,
    if (rigid != null) 'rigid': rigid,
    'layout': layout,
  };

  return buildSyntheticTtf1(header: header, payload: builder.toBytes());
}
