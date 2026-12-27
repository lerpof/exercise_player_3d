import 'dart:convert';
import 'dart:typed_data';

import 'package:exercise_player_3d/src/format/anatomy_parser.dart';
import 'package:exercise_player_3d/src/models/body_anatomy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BodyAnatomy', () {
    test('exposes unmodifiable lists and muscle lookup helpers', () {
      final faces = Uint16List.fromList([2, 5, 8, 5, 9]);
      final anatomy = BodyAnatomy(
        rig: 'body-palm-flat-male',
        muscles: ['Chest', 'Shoulders', 'Empty'],
        counts: [3, 2, 0],
        faces: faces,
      );

      expect(anatomy.rig, 'body-palm-flat-male');
      expect(() => anatomy.muscles.add('Back'), throwsUnsupportedError);
      expect(() => anatomy.counts.add(1), throwsUnsupportedError);

      expect(anatomy.indexOfMuscle('Chest'), 0);
      expect(anatomy.indexOfMuscle('Shoulders'), 1);
      expect(anatomy.indexOfMuscle('Empty'), 2);
      expect(anatomy.indexOfMuscle('Calves'), -1);

      expect(anatomy.containsMuscle('Chest'), isTrue);
      expect(anatomy.containsMuscle('Calves'), isFalse);

      final chestFaces = anatomy.facesForMuscle('Chest');
      expect(chestFaces, orderedEquals([2, 5, 8]));
      expect(chestFaces.offsetInBytes, faces.offsetInBytes);
      expect(() => chestFaces[0] = 99, throwsUnsupportedError);

      final shoulderFaces = anatomy.facesForMuscle('Shoulders');
      expect(shoulderFaces, orderedEquals([5, 9]));
      expect(
        shoulderFaces.offsetInBytes,
        faces.offsetInBytes + 3 * Uint16List.bytesPerElement,
      );

      expect(anatomy.facesForMuscle('Empty'), isEmpty);
      expect(anatomy.facesForMuscle('Calves'), isEmpty);
    });

    test('musclesForTriangle handles single, overlapping, and out-of-range',
        () {
      final anatomy = BodyAnatomy(
        rig: 'body-palm-flat-male',
        muscles: ['Biceps', 'Chest', 'Shoulders'],
        counts: [2, 2, 2],
        faces: Uint16List.fromList([1, 4, 4, 7, 7, 10]),
      );

      expect(anatomy.musclesForTriangle(1), orderedEquals([0]));
      expect(anatomy.musclesForTriangle(4), orderedEquals([0, 1]));
      expect(anatomy.musclesForTriangle(7), orderedEquals([1, 2]));
      expect(anatomy.musclesForTriangle(10), orderedEquals([2]));

      // Unmapped, negative, and beyond max mapped triangle index.
      expect(anatomy.musclesForTriangle(0), isEmpty);
      expect(anatomy.musclesForTriangle(3), isEmpty);
      expect(anatomy.musclesForTriangle(-1), isEmpty);
      expect(anatomy.musclesForTriangle(11), isEmpty);
      expect(anatomy.musclesForTriangle(99999), isEmpty);
    });

    test('musclesForTriangle returns empty on empty anatomy', () {
      final anatomy = BodyAnatomy(
        rig: 'body-palm-flat-female',
        muscles: const [],
        counts: const [],
        faces: Uint16List(0),
      );

      expect(anatomy.musclesForTriangle(0), isEmpty);
      expect(anatomy.musclesForTriangle(-1), isEmpty);
    });
  });

  group('AnatomyParser.parse & encode', () {
    test('roundtrips anatomy with overlapping faces', () {
      final original = BodyAnatomy(
        rig: 'body-palm-flat-male',
        muscles: ['Chest', 'Shoulders', 'Triceps'],
        counts: [3, 2, 2],
        faces: Uint16List.fromList([0, 5, 10, 10, 20, 20, 30]),
      );

      final encoded = AnatomyParser.encode(original);
      final headerMap = jsonDecode(encoded.headerJson) as Map<String, Object?>;
      expect(headerMap['rig'], 'body-palm-flat-male');
      expect(headerMap['muscles'], ['Chest', 'Shoulders', 'Triceps']);
      expect(headerMap['counts'], [3, 2, 2]);
      expect(headerMap['layout'], {
        'faces': [0, 14],
      });
      expect(encoded.binary.lengthInBytes, 14);

      final parsed = AnatomyParser.parse(
        headerJson: encoded.headerJson,
        binary: encoded.binary,
      );
      expect(parsed.rig, original.rig);
      expect(parsed.muscles, original.muscles);
      expect(parsed.counts, original.counts);
      expect(parsed.faces, orderedEquals(original.faces));
      expect(parsed.musclesForTriangle(10), orderedEquals([0, 1]));
      expect(parsed.musclesForTriangle(20), orderedEquals([1, 2]));
    });

    test('roundtrips empty anatomy', () {
      final original = BodyAnatomy(
        rig: 'body-palm-flat-female',
        muscles: const [],
        counts: const [],
        faces: Uint16List(0),
      );

      final encoded = AnatomyParser.encode(original);
      final parsed = AnatomyParser.parse(
        headerJson: encoded.headerJson,
        binary: encoded.binary,
      );
      expect(parsed.rig, 'body-palm-flat-female');
      expect(parsed.muscles, isEmpty);
      expect(parsed.counts, isEmpty);
      expect(parsed.faces, isEmpty);
    });

    test('parses faces slice at non-zero byte offset', () {
      final binary = Uint8List(10);
      ByteData.sublistView(binary)
        ..setUint16(4, 12, Endian.little)
        ..setUint16(6, 34, Endian.little);

      final headerJson = jsonEncode({
        'rig': 'body-palm-flat-male',
        'muscles': ['Calves'],
        'counts': [2],
        'layout': {
          'faces': [4, 4],
        },
      });

      final parsed = AnatomyParser.parse(
        headerJson: headerJson,
        binary: binary,
      );
      expect(parsed.facesForMuscle('Calves'), orderedEquals([12, 34]));
    });

    test('parses unaligned byte offset via ByteData fallback', () {
      final backing = Uint8List(10);
      ByteData.sublistView(backing)
        ..setUint16(1, 7, Endian.little)
        ..setUint16(3, 9, Endian.little);

      final headerJson = jsonEncode({
        'rig': 'body-palm-flat-male',
        'muscles': ['Abs'],
        'counts': [2],
        'layout': {
          'faces': [1, 4],
        },
      });

      final parsed = AnatomyParser.parse(
        headerJson: headerJson,
        binary: backing,
      );
      expect(parsed.faces, orderedEquals([7, 9]));
    });

    test('throws FormatException on malformed inputs', () {
      Uint8List bytesFor(List<int> faces) {
        final buf = Uint8List(faces.length * 2);
        final bd = ByteData.sublistView(buf);
        for (var i = 0; i < faces.length; i++) {
          bd.setUint16(i * 2, faces[i], Endian.little);
        }
        return buf;
      }

      void expectBad(String headerJson, Uint8List binary) {
        expect(
          () => AnatomyParser.parse(headerJson: headerJson, binary: binary),
          throwsA(isA<FormatException>()),
        );
      }

      // Malformed JSON & non-object JSON.
      expectBad('{not json', Uint8List(0));
      expectBad('[]', Uint8List(0));

      // Missing / empty / non-string rig.
      expectBad(
        jsonEncode({
          'muscles': <String>[],
          'counts': <int>[],
          'layout': {
            'faces': [0, 0],
          },
        }),
        Uint8List(0),
      );
      expectBad(
        jsonEncode({
          'rig': '',
          'muscles': <String>[],
          'counts': <int>[],
          'layout': {
            'faces': [0, 0],
          },
        }),
        Uint8List(0),
      );
      expectBad(
        jsonEncode({
          'rig': 123,
          'muscles': <String>[],
          'counts': <int>[],
          'layout': {
            'faces': [0, 0],
          },
        }),
        Uint8List(0),
      );

      // Non-unique or empty muscle names.
      expectBad(
        jsonEncode({
          'rig': 'body-palm-flat-male',
          'muscles': ['Chest', 'Chest'],
          'counts': [1, 1],
          'layout': {
            'faces': [0, 4],
          },
        }),
        bytesFor([1, 2]),
      );
      expectBad(
        jsonEncode({
          'rig': 'body-palm-flat-male',
          'muscles': [''],
          'counts': [1],
          'layout': {
            'faces': [0, 2],
          },
        }),
        bytesFor([1]),
      );

      // Mismatched muscles / counts lengths.
      expectBad(
        jsonEncode({
          'rig': 'body-palm-flat-male',
          'muscles': ['Chest', 'Biceps'],
          'counts': [1],
          'layout': {
            'faces': [0, 2],
          },
        }),
        bytesFor([1]),
      );

      // Negative or non-int count.
      expectBad(
        jsonEncode({
          'rig': 'body-palm-flat-male',
          'muscles': ['Chest'],
          'counts': [-1],
          'layout': {
            'faces': [0, 0],
          },
        }),
        Uint8List(0),
      );
      expectBad(
        jsonEncode({
          'rig': 'body-palm-flat-male',
          'muscles': ['Chest'],
          'counts': [1.5],
          'layout': {
            'faces': [0, 2],
          },
        }),
        bytesFor([1]),
      );

      // Missing layout / out-of-bounds / odd byteLength.
      expectBad(
        jsonEncode({
          'rig': 'body-palm-flat-male',
          'muscles': ['Chest'],
          'counts': [1],
        }),
        bytesFor([1]),
      );
      expectBad(
        jsonEncode({
          'rig': 'body-palm-flat-male',
          'muscles': ['Chest'],
          'counts': [1],
          'layout': {
            'faces': [2, 2],
          },
        }),
        bytesFor([1]),
      );
      expectBad(
        jsonEncode({
          'rig': 'body-palm-flat-male',
          'muscles': ['Chest'],
          'counts': [1],
          'layout': {
            'faces': [-2, 2],
          },
        }),
        bytesFor([1]),
      );
      expectBad(
        jsonEncode({
          'rig': 'body-palm-flat-male',
          'muscles': ['Chest'],
          'counts': [1],
          'layout': {
            'faces': [0, 3],
          },
        }),
        Uint8List(4),
      );

      // sum(counts) != faces.length.
      expectBad(
        jsonEncode({
          'rig': 'body-palm-flat-male',
          'muscles': ['Chest'],
          'counts': [2],
          'layout': {
            'faces': [0, 2],
          },
        }),
        bytesFor([1]),
      );
    });

    test('encode validates BodyAnatomy invariants', () {
      expect(
        () => AnatomyParser.encode(
          BodyAnatomy(
            rig: '',
            muscles: const [],
            counts: const [],
            faces: Uint16List(0),
          ),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => AnatomyParser.encode(
          BodyAnatomy(
            rig: 'body-palm-flat-male',
            muscles: const ['Chest'],
            counts: const [1, 1],
            faces: Uint16List.fromList([0, 1]),
          ),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => AnatomyParser.encode(
          BodyAnatomy(
            rig: 'body-palm-flat-male',
            muscles: const ['Chest'],
            counts: const [2],
            faces: Uint16List.fromList([0]),
          ),
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('AnatomyParser.deriveFromFaceGroups', () {
    test('merges clips, skips rest-of-body counts[0], preserves overlaps', () {
      final clipA = (
        muscleNames: ['Triceps', 'Chest'],
        counts: [120, 6, 9],
        faces: Uint16List.fromList([30, 10, 5, 1, 10]),
      );
      final clipB = (
        muscleNames: ['Chest', 'Abs'],
        counts: [90, 9, 6],
        faces: Uint16List.fromList([10, 2, 1, 50, 40]),
      );

      final anatomy = AnatomyParser.deriveFromFaceGroups(
        rig: 'body-palm-flat-male',
        clips: [clipA, clipB],
      );

      expect(anatomy.rig, 'body-palm-flat-male');
      // Sorted alphabetically.
      expect(anatomy.muscles, orderedEquals(['Abs', 'Chest', 'Triceps']));
      // Union per muscle, sorted ascending.
      expect(anatomy.facesForMuscle('Abs'), orderedEquals([40, 50]));
      expect(anatomy.facesForMuscle('Chest'), orderedEquals([1, 2, 5, 10]));
      expect(anatomy.facesForMuscle('Triceps'), orderedEquals([10, 30]));
      expect(anatomy.counts, orderedEquals([2, 4, 2]));
      expect(anatomy.faces, orderedEquals([40, 50, 1, 2, 5, 10, 10, 30]));

      // Boundary triangle 10 belongs to both Chest and Triceps.
      expect(anatomy.musclesForTriangle(10), orderedEquals([1, 2]));

      // Order of input clips does not affect output.
      final reversed = AnatomyParser.deriveFromFaceGroups(
        rig: 'body-palm-flat-male',
        clips: [clipB, clipA],
      );
      expect(reversed.muscles, orderedEquals(anatomy.muscles));
      expect(reversed.counts, orderedEquals(anatomy.counts));
      expect(reversed.faces, orderedEquals(anatomy.faces));
    });

    test('handles empty clips, zero-count groups, and mismatched lengths', () {
      final anatomy = AnatomyParser.deriveFromFaceGroups(
        rig: 'body-palm-flat-female',
        clips: [
          (
            muscleNames: <String>[],
            counts: <int>[],
            faces: Uint16List(0),
          ),
          (
            muscleNames: ['Chest'],
            counts: [300],
            faces: Uint16List(0),
          ),
          (
            muscleNames: ['Shoulders', 'Biceps'],
            counts: [12, 0, 6, 9],
            faces: Uint16List.fromList([20, 15, 99, 100]),
          ),
          (
            muscleNames: ['Calves', 'Glutes'],
            counts: [6, 9],
            faces: Uint16List.fromList([4]),
          ),
        ],
      );

      expect(anatomy.muscles, orderedEquals(['Biceps', 'Calves']));
      expect(anatomy.counts, orderedEquals([2, 1]));
      expect(anatomy.facesForMuscle('Biceps'), orderedEquals([15, 20]));
      expect(anatomy.facesForMuscle('Calves'), orderedEquals([4]));
    });

    test('throws FormatException on invalid or traversal rig names', () {
      for (final badRig in ['../evil', 'a/b', r'a\b', '.hidden', 'foo..bar']) {
        expect(
          () => AnatomyParser.parse(
            headerJson: jsonEncode({
              'rig': badRig,
              'muscles': <String>[],
              'counts': <int>[],
              'layout': {
                'faces': [0, 0],
              },
            }),
            binary: Uint8List(0),
          ),
          throwsA(isA<FormatException>()),
          reason: 'parse should reject "$badRig"',
        );
        expect(
          () => AnatomyParser.encode(
            BodyAnatomy(
              rig: badRig,
              muscles: const [],
              counts: const [],
              faces: Uint16List(0),
            ),
          ),
          throwsA(isA<FormatException>()),
          reason: 'encode should reject "$badRig"',
        );
        expect(
          () => AnatomyParser.deriveFromFaceGroups(
            rig: badRig,
            clips: const [],
          ),
          throwsA(isA<FormatException>()),
          reason: 'deriveFromFaceGroups should reject "$badRig"',
        );
      }
    });

    test('throws FormatException on empty rig or negative clip count', () {
      expect(
        () => AnatomyParser.deriveFromFaceGroups(
          rig: '',
          clips: const [],
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => AnatomyParser.deriveFromFaceGroups(
          rig: 'body-palm-flat-male',
          clips: [
            (
              muscleNames: ['Chest'],
              counts: [0, -3],
              faces: Uint16List(0),
            ),
          ],
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
