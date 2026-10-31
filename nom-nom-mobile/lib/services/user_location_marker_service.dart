import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

class UserLocationMarkerService {
  BitmapDescriptor? _cachedMarker;

  Future<BitmapDescriptor> create() async {
    final cachedMarker = _cachedMarker;
    if (cachedMarker != null) return cachedMarker;

    final labelPainter = TextPainter(
      text: const TextSpan(
        text: "You're here",
        style: TextStyle(
          color: Color(0xFF8A3108),
          fontFamily: 'PlusJakartaSans',
          fontSize: 9,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    const horizontalPadding = 8.0;
    const verticalPadding = 2.0;
    const dotSize = 6.0;
    const dotGap = 4.0;
    const mascotSize = 36.0;
    const markerGap = 2.0;
    const canvasInset = 1.0;

    final labelWidth =
        horizontalPadding * 2 + dotSize + dotGap + labelPainter.width;
    final labelHeight =
        verticalPadding * 2 +
        (labelPainter.height > dotSize ? labelPainter.height : dotSize);
    final logicalWidth =
        (labelWidth > mascotSize ? labelWidth : mascotSize) + canvasInset * 2;
    final logicalHeight =
        labelHeight + markerGap + mascotSize + canvasInset * 2;

    const scale = 3.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(scale);
    final labelLeft = (logicalWidth - labelWidth) / 2;
    final labelTop = canvasInset;
    final mascotLeft = (logicalWidth - mascotSize) / 2;
    final mascotTop = labelTop + labelHeight + markerGap;

    _paintLabel(
      canvas,
      painter: labelPainter,
      rect: Rect.fromLTWH(labelLeft, labelTop, labelWidth, labelHeight),
      horizontalPadding: horizontalPadding,
      dotSize: dotSize,
      dotGap: dotGap,
    );
    _paintMascot(
      canvas,
      origin: Offset(mascotLeft, mascotTop),
      size: mascotSize,
    );

    final image = await recorder.endRecording().toImage(
      (logicalWidth * scale).ceil(),
      (logicalHeight * scale).ceil(),
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (bytes == null) return BitmapDescriptor.defaultMarker;

    final marker = BitmapDescriptor.bytes(
      Uint8List.view(bytes.buffer),
      width: logicalWidth,
      height: logicalHeight,
    );
    _cachedMarker = marker;
    return marker;
  }

  void _paintLabel(
    Canvas canvas, {
    required TextPainter painter,
    required Rect rect,
    required double horizontalPadding,
    required double dotSize,
    required double dotGap,
  }) {
    final roundedRect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(rect.height / 2),
    );
    canvas.drawRRect(roundedRect, Paint()..color = Colors.white);
    canvas.drawRRect(
      roundedRect.deflate(0.5),
      Paint()
        ..color = const Color(0xFFFBBF24)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );

    final dotLeft = rect.left + horizontalPadding;
    final dotTop = rect.center.dy - dotSize / 2;
    canvas.drawCircle(
      Offset(dotLeft + dotSize / 2, dotTop + dotSize / 2),
      dotSize / 2,
      Paint()..color = const Color(0xFF22C55E),
    );
    painter.paint(
      canvas,
      Offset(dotLeft + dotSize + dotGap, rect.center.dy - painter.height / 2),
    );
  }

  void _paintMascot(
    Canvas canvas, {
    required Offset origin,
    required double size,
  }) {
    const navy = Color(0xFF1E293B);
    const cream = Color(0xFFFFFBEB);
    const blush = Color(0xFFFCA5A5);
    const red = Color(0xFFF87171);
    final unit = size / 36;
    Offset point(double x, double y) => origin + Offset(x * unit, y * unit);

    final stroke = Paint()
      ..color = navy
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7 * unit
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Waving left arm and hand.
    canvas.drawPath(
      Path()
        ..moveTo(point(10, 18).dx, point(10, 18).dy)
        ..cubicTo(
          point(5, 16).dx,
          point(5, 16).dy,
          point(4, 10).dx,
          point(4, 10).dy,
          point(5, 6).dx,
          point(5, 6).dy,
        ),
      stroke,
    );
    canvas.drawCircle(point(5, 5), 2.1 * unit, Paint()..color = cream);
    canvas.drawCircle(point(5, 5), 2.1 * unit, stroke);

    final bowl = Path()
      ..moveTo(point(7, 16).dx, point(7, 16).dy)
      ..lineTo(point(9, 14).dx, point(9, 14).dy)
      ..lineTo(point(29, 14).dx, point(29, 14).dy)
      ..lineTo(point(31, 16).dx, point(31, 16).dy)
      ..lineTo(point(28, 27).dx, point(28, 27).dy)
      ..cubicTo(
        point(26, 30).dx,
        point(26, 30).dy,
        point(12, 30).dx,
        point(12, 30).dy,
        point(9, 27).dx,
        point(9, 27).dy,
      )
      ..close();
    canvas.drawPath(bowl, Paint()..color = cream);
    canvas.drawPath(bowl, stroke);

    final lid = Path()
      ..moveTo(point(9, 14).dx, point(9, 14).dy)
      ..cubicTo(
        point(11, 8).dx,
        point(11, 8).dy,
        point(17, 8).dx,
        point(17, 8).dy,
        point(19, 10).dx,
        point(19, 10).dy,
      )
      ..cubicTo(
        point(22, 8).dx,
        point(22, 8).dy,
        point(28, 9).dx,
        point(28, 9).dy,
        point(29, 14).dx,
        point(29, 14).dy,
      )
      ..close();
    canvas.drawPath(lid, Paint()..color = Colors.white);
    canvas.drawPath(lid, stroke);
    canvas.drawCircle(point(19, 9), 2.2 * unit, Paint()..color = red);

    canvas.drawOval(
      Rect.fromCenter(center: point(14.5, 20.5), width: 2.4, height: 3.4),
      Paint()..color = navy,
    );
    canvas.drawOval(
      Rect.fromCenter(center: point(23.5, 20.5), width: 2.4, height: 3.4),
      Paint()..color = navy,
    );
    canvas.drawOval(
      Rect.fromCenter(center: point(10.5, 23.5), width: 4.5, height: 2.8),
      Paint()..color = blush,
    );
    canvas.drawOval(
      Rect.fromCenter(center: point(27.5, 23.5), width: 4.5, height: 2.8),
      Paint()..color = blush,
    );
    canvas.drawPath(
      Path()
        ..moveTo(point(15.5, 23.5).dx, point(15.5, 23.5).dy)
        ..quadraticBezierTo(
          point(19, 27).dx,
          point(19, 27).dy,
          point(22.5, 23.5).dx,
          point(22.5, 23.5).dy,
        ),
      stroke..strokeWidth = 1.4 * unit,
    );

    canvas.drawPath(
      Path()
        ..moveTo(point(29, 19).dx, point(29, 19).dy)
        ..cubicTo(
          point(34, 21).dx,
          point(34, 21).dy,
          point(34, 27).dx,
          point(34, 27).dy,
          point(31, 29).dx,
          point(31, 29).dy,
        ),
      stroke,
    );
    canvas.drawOval(
      Rect.fromCenter(center: point(14.5, 32), width: 5, height: 2.6),
      Paint()..color = navy,
    );
    canvas.drawOval(
      Rect.fromCenter(center: point(24.5, 32), width: 5, height: 2.6),
      Paint()..color = navy,
    );
  }
}
