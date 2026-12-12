import 'dart:math' as math;
import 'dart:ui' show Rect;
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import '../frame_converter.dart';
import 'ocr_codec.dart';
import 'title_engines.dart';

/// Second-opinion reader for the card title. ML Kit finds WHERE the title is; when its text looks
/// damaged (glare, foil, stylized VMAX fonts), the title strip is cropped and re-read by
/// PaddleOCR (fast) and, if still unsure, TrOCR (accurate, rate-limited).
class TitleReader {
  TitleReader({TitleOcrEngine? fast, TitleOcrEngine? accurate})
      : _fast = fast ?? PaddleRecEngine(),
        _accurate = accurate ?? TrOcrEngine();

  /// Set with --dart-define=NEURAL_OCR=false to switch the feature off entirely.
  static const enabled = bool.fromEnvironment('NEURAL_OCR', defaultValue: true);

  final TitleOcrEngine _fast;
  final TitleOcrEngine _accurate;

  DateTime _lastFast = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastAccurate = DateTime.fromMillisecondsSinceEpoch(0);

  static const _fastCooldown = Duration(milliseconds: 700);
  static const _accurateCooldown = Duration(seconds: 3);
  static const _fastTrustedConfidence = 0.85;

  /// [titleBox] is ML Kit's bounding box in UPRIGHT image coordinates (same space as the rotated frame).
  /// [force] skips cooldowns, for an explicit tap-to-capture.
  /// Returns a repaired name, or null to keep the ML Kit name.
  Future<String?> improveName({
    required CameraImage image,
    required int sensorOrientation,
    required Rect titleBox,
    bool force = false,
  }) async {
    final now = DateTime.now();
    final fastDue = force || now.difference(_lastFast) >= _fastCooldown;
    if (!fastDue) return null;
    _lastFast = now;

    final crop = _cropTitle(image, sensorOrientation, titleBox);
    if (crop == null) return null;

    final reads = <TitleRead>[];
    final fast = await _fast.read(crop);
    if (fast != null) reads.add(fast);

    final fastIsSure = fast != null && fast.confidence >= _fastTrustedConfidence;
    final accurateDue = force || DateTime.now().difference(_lastAccurate) >= _accurateCooldown;
    if (!fastIsSure && accurateDue) {
      _lastAccurate = DateTime.now();
      final accurate = await _accurate.read(crop);
      if (accurate != null) reads.add(accurate);
    }

    final best = pickBestTitleRead(reads);
    debugPrint('TitleReader: $reads -> $best');
    return best?.text;
  }

  img.Image? _cropTitle(CameraImage image, int sensorOrientation, Rect box) {
    try {
      final w = image.width, h = image.height;
      final Uint8List rgb;
      if (defaultTargetPlatform == TargetPlatform.android) {
        if (image.planes.isEmpty) return null;
        final plane0 = image.planes.first;
        final converted = FrameConverter.nv21PlanesToRgb(
          y: plane0.bytes,
          yStride: plane0.bytesPerRow,
          vu: image.planes.length > 1 ? image.planes[1].bytes : null,
          vuStride: image.planes.length > 1
              ? image.planes[1].bytesPerRow
              : null,
          width: w,
          height: h,
        );
        if (converted == null) return null;
        rgb = converted;
      } else {
        rgb = FrameConverter.bgraToRgb(
          bytes: image.planes.first.bytes,
          stride: image.planes.first.bytesPerRow,
          width: w,
          height: h,
        );
      }
      var frame = img.Image.fromBytes(width: w, height: h, bytes: rgb.buffer, numChannels: 3);
      if (sensorOrientation != 0) frame = img.copyRotate(frame, angle: sensorOrientation);

      // Pad generously: glare smears glyph edges and the V of VMAX/VSTAR sits at the box rim.
      // Contrast stretching happens in ocr_codec (enhanceForOcr) so both engines get it.
      final padX = box.width * 0.12, padY = box.height * 0.35;
      final x0 = math.max(0, (box.left - padX).floor());
      final y0 = math.max(0, (box.top - padY).floor());
      final x1 = math.min(frame.width, (box.right + padX).ceil());
      final y1 = math.min(frame.height, (box.bottom + padY).ceil());
      if (x1 - x0 < 24 || y1 - y0 < 8) return null;
      return img.copyCrop(frame, x: x0, y: y0, width: x1 - x0, height: y1 - y0);
    } catch (e) {
      debugPrint('TitleReader crop error: $e');
      return null;
    }
  }

  void dispose() {
    _fast.dispose();
    _accurate.dispose();
  }
}
