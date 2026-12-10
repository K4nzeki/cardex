import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Generate logo PNG assets', () async {
    final logoDir = Directory('assets/logo');
    if (!logoDir.existsSync()) {
      logoDir.createSync(recursive: true);
    }

    // 1. Generate full app_icon.png (1024x1024) with #0E0E10 background
    final fullBytes = await _renderLogo(includeBackground: true);
    File('assets/logo/app_icon.png').writeAsBytesSync(fullBytes);

    // 2. Generate app_icon_foreground.png (1024x1024) foreground only
    final fgBytes = await _renderLogo(includeBackground: false);
    File('assets/logo/app_icon_foreground.png').writeAsBytesSync(fgBytes);

    expect(File('assets/logo/app_icon.png').existsSync(), true);
    expect(File('assets/logo/app_icon_foreground.png').existsSync(), true);
  });
}

Future<List<int>> _renderLogo({required bool includeBackground}) async {
  const size = 1024.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, size, size));

  if (includeBackground) {
    final bgPaint = Paint()..color = const Color(0xFF0E0E10);
    canvas.drawRect(const Rect.fromLTWH(0, 0, size, size), bgPaint);
  }

  // Draw Cardex logo (compact handheld dex device with round blue lens & card slotting in)
  final strokePaint = Paint()
    ..color = const Color(0xFF0E0E10)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 24.0
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  final redPaint = Paint()..color = const Color(0xFFE53935);
  final bluePaint = Paint()..color = const Color(0xFF2196F3);
  final darkGreenPaint = Paint()..color = const Color(0xFF10201A);
  final whitePaint = Paint()..color = const Color(0xFFF5F5F5);
  final yellowPaint = Paint()..color = const Color(0xFFFFEB3B);
  final greenPaint = Paint()..color = const Color(0xFF4CAF50);

  // Center alignment offset
  const centerShiftY = 40.0;

  // 1. Trading Card slotting out of the top of the dex
  final cardRect = RRect.fromRectAndRadius(
    const Rect.fromLTWH(340, 180 + centerShiftY, 344, 440),
    const Radius.circular(24),
  );
  canvas.drawRRect(cardRect, whitePaint);
  canvas.drawRRect(cardRect, strokePaint);

  // Card inner artwork frame
  final cardInnerRect = RRect.fromRectAndRadius(
    const Rect.fromLTWH(370, 210 + centerShiftY, 284, 220),
    const Radius.circular(16),
  );
  canvas.drawRRect(cardInnerRect, bluePaint);
  canvas.drawRRect(cardInnerRect, strokePaint);

  // Inner card graphic (yellow circle / star accent)
  canvas.drawCircle(const Offset(512, 320 + centerShiftY), 50, yellowPaint);
  final circleStroke = Paint()
    ..color = const Color(0xFF0E0E10)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 16.0;
  canvas.drawCircle(const Offset(512, 320 + centerShiftY), 50, circleStroke);

  // 2. Dex Handheld Device Main Body (Red)
  final deviceRect = RRect.fromRectAndRadius(
    const Rect.fromLTWH(212, 360 + centerShiftY, 600, 480),
    const Radius.circular(48),
  );
  canvas.drawRRect(deviceRect, redPaint);
  canvas.drawRRect(deviceRect, strokePaint);

  // Device Top Bar (slanted cut out or top plate accent line)
  final slotLinePaint = Paint()
    ..color = const Color(0xFF0E0E10)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 24.0;
  canvas.drawLine(const Offset(212, 460 + centerShiftY), const Offset(812, 460 + centerShiftY), slotLinePaint);

  // 3. Big Round Blue Lens (top-left of device)
  const lensCenter = Offset(320, 410 + centerShiftY);
  canvas.drawCircle(lensCenter, 64, bluePaint);
  final lensOutline = Paint()
    ..color = const Color(0xFF0E0E10)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 20.0;
  canvas.drawCircle(lensCenter, 64, lensOutline);

  // Lens reflection (off-white small circle)
  canvas.drawCircle(const Offset(300, 390 + centerShiftY), 16, whitePaint);

  // 4. Status Dots (Red, Yellow, Green) on top-right of device
  final dotOutline = Paint()
    ..color = const Color(0xFF0E0E10)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 12.0;

  final dots = [
    Offset(440, 410 + centerShiftY),
    Offset(490, 410 + centerShiftY),
    Offset(540, 410 + centerShiftY),
  ];
  final dotColors = [redPaint, yellowPaint, greenPaint];

  for (int i = 0; i < 3; i++) {
    canvas.drawCircle(dots[i], 16, dotColors[i]);
    canvas.drawCircle(dots[i], 16, dotOutline);
  }

  // 5. LCD Readout Screen on lower device body
  final lcdRect = RRect.fromRectAndRadius(
    const Rect.fromLTWH(280, 520 + centerShiftY, 464, 220),
    const Radius.circular(24),
  );
  canvas.drawRRect(lcdRect, darkGreenPaint);

  final lcdBorder = Paint()
    ..color = const Color(0xFF0E0E10)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 20.0;
  canvas.drawRRect(lcdRect, lcdBorder);

  final lcdInnerBorder = Paint()
    ..color = const Color(0xFF7CFFB2)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 8.0;
  canvas.drawRRect(lcdRect, lcdInnerBorder);

  // Add decorative LCD lines (grid / text mockup)
  final linePaint = Paint()
    ..color = const Color(0xFF7CFFB2)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 12.0
    ..strokeCap = StrokeCap.round;

  canvas.drawLine(const Offset(320, 580 + centerShiftY), const Offset(520, 580 + centerShiftY), linePaint);
  canvas.drawLine(const Offset(320, 630 + centerShiftY), const Offset(680, 630 + centerShiftY), linePaint);
  canvas.drawLine(const Offset(320, 680 + centerShiftY), const Offset(600, 680 + centerShiftY), linePaint);

  final picture = recorder.endRecording();
  final img = await picture.toImage(1024, 1024);
  final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
  return byteData!.buffer.asUint8List();
}
