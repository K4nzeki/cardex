import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:cardex/scanner/scanner_frame_transform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('back-camera rotation follows sensor and display orientation', () {
    const orientations = <DeviceOrientation>[
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeRight,
    ];
    final expected = <int, List<int>>{
      0: [0, 270, 180, 90],
      90: [90, 0, 270, 180],
      180: [180, 90, 0, 270],
      270: [270, 180, 90, 0],
    };
    for (final sensorOrientation in expected.keys) {
      for (var i = 0; i < orientations.length; i++) {
        expect(
          ScannerFrameTransform.rotationDegrees(
            sensorOrientation: sensorOrientation,
            deviceOrientation: orientations[i],
            lensDirection: CameraLensDirection.back,
          ),
          expected[sensorOrientation]![i],
        );
      }
    }
  });

  test('rotates a stride-padded Y plane clockwise at all quarter turns', () {
    final source = Uint8List.fromList([1, 2, 99, 3, 4, 99]);
    final expected = <int, List<int>>{
      0: [1, 2, 3, 4],
      90: [3, 1, 4, 2],
      180: [4, 3, 2, 1],
      270: [2, 4, 1, 3],
    };
    for (final rotation in expected.keys) {
      final frame = ScannerFrameTransform.rotateYPlane(
        bytes: source,
        width: 2,
        height: 2,
        rowStride: 3,
        rotationDegrees: rotation,
      );
      expect(frame.bytes, expected[rotation]);
      expect(frame.width, 2);
      expect(frame.height, 2);
    }
  });
}
