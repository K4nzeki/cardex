import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';

class ScannerFrameTransform {
  static int rotationDegrees({
    required int sensorOrientation,
    required DeviceOrientation deviceOrientation,
    required CameraLensDirection lensDirection,
  }) {
    final displayRotation = switch (deviceOrientation) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 90,
      DeviceOrientation.portraitDown => 180,
      DeviceOrientation.landscapeRight => 270,
    };
    final rotation = lensDirection == CameraLensDirection.front
        ? sensorOrientation + displayRotation
        : sensorOrientation - displayRotation;
    return ((rotation % 360) + 360) % 360;
  }

  static ({Uint8List bytes, int width, int height}) rotateYPlane({
    required Uint8List bytes,
    required int width,
    required int height,
    required int rowStride,
    required int rotationDegrees,
  }) {
    if (width <= 0 ||
        height <= 0 ||
        rowStride < width ||
    bytes.length < rowStride * (height - 1) + width) {
      throw ArgumentError('Invalid Y-plane dimensions or row stride');
    }
    final rotation = ((rotationDegrees % 360) + 360) % 360;
    if (rotation != 0 && rotation != 90 && rotation != 180 && rotation != 270) {
      throw ArgumentError.value(rotationDegrees, 'rotationDegrees');
    }
    if (rotation == 0 && rowStride == width) {
      return (bytes: bytes, width: width, height: height);
    }

    final rotatedWidth = rotation == 90 || rotation == 270 ? height : width;
    final rotatedHeight = rotation == 90 || rotation == 270 ? width : height;
    final rotated = Uint8List(rotatedWidth * rotatedHeight);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final destination = switch (rotation) {
          0 => y * width + x,
          90 => x * rotatedWidth + (height - 1 - y),
          180 => (height - 1 - y) * rotatedWidth + (width - 1 - x),
          270 => (width - 1 - x) * rotatedWidth + y,
          _ => throw StateError('unreachable rotation'),
        };
        rotated[destination] = bytes[y * rowStride + x];
      }
    }
    return (bytes: rotated, width: rotatedWidth, height: rotatedHeight);
  }
}
