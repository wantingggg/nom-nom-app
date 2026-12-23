import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

class RestaurantMarkerService {
  final Map<String, BitmapDescriptor> _cache = {};
  final Map<String, Future<_VisibleEmoji?>> _emojiCache = {};

  Future<BitmapDescriptor> create({
    required String emoji,
    required double? rating,
    required bool selected,
  }) async {
    final ratingLabel = rating == null ? 'New' : rating.toStringAsFixed(1);
    final cacheKey = '$emoji|$ratingLabel|$selected';
    final cached = _cache[cacheKey];
    if (cached != null) return cached;
    final visibleEmoji = await _emojiCache.putIfAbsent(
      emoji,
      () => _renderVisibleEmoji(emoji),
    );

    const logicalWidth = 76.0;
    const logicalHeight = 88.0;
    const scale = 3.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(scale);

    final badgeRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(5, 2, 66, 28),
      const Radius.circular(14),
    );
    final badgePath = Path()..addRRect(badgeRect);
    canvas.drawShadow(badgePath, Colors.black.withValues(alpha: 0.2), 4, true);
    canvas.drawRRect(
      badgeRect,
      Paint()..color = selected ? const Color(0xFF92400E) : Colors.white,
    );
    canvas.drawRRect(
      badgeRect,
      Paint()
        ..color = selected ? const Color(0xFF92400E) : const Color(0xFFE2E8F0)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    _paintCenteredText(
      canvas,
      '★ $ratingLabel',
      badgeRect.outerRect,
      TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: selected ? Colors.white : const Color(0xFF334155),
      ),
    );

    final pinScale = selected ? 1.0 : 0.9;

    final circleSize = 36.0 * pinScale;
    final borderWidth = 2.0 * pinScale;

    final circleRect = Rect.fromLTWH(
      (logicalWidth - circleSize) / 2,
      badgeRect.outerRect.bottom + 2,
      circleSize,
      circleSize,
    );

    final circlePath = Path()..addOval(circleRect);

    canvas.drawShadow(circlePath, Colors.black.withValues(alpha: 0.2), 4, true);

    canvas.drawOval(
      circleRect,
      Paint()..color = selected ? const Color(0xFFF59E0B) : Colors.white,
    );

    canvas.drawOval(
      circleRect.deflate(borderWidth / 2),
      Paint()
        ..color = selected ? const Color(0xFF78350F) : const Color(0xFFFBBF24)
        ..style = PaintingStyle.stroke
        ..strokeWidth = borderWidth,
    );

    if (visibleEmoji == null) {
      _paintCenteredText(
        canvas,
        emoji,
        circleRect,
        TextStyle(fontSize: 16.0 * pinScale, height: 1),
      );
    } else {
      _paintCenteredEmoji(canvas, visibleEmoji, circleRect);
    }

    final image = await recorder.endRecording().toImage(
      (logicalWidth * scale).round(),
      (logicalHeight * scale).round(),
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (bytes == null) return BitmapDescriptor.defaultMarker;

    final descriptor = BitmapDescriptor.bytes(
      Uint8List.view(bytes.buffer),
      width: logicalWidth,
      height: logicalHeight,
    );
    _cache[cacheKey] = descriptor;
    return descriptor;
  }

  Future<_VisibleEmoji?> _renderVisibleEmoji(String emoji) async {
    const logicalSize = 64.0;
    const scale = 3.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(scale);
    final painter = TextPainter(
      text: TextSpan(
        text: emoji,
        style: const TextStyle(fontSize: 40, height: 1),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout();
    painter.paint(
      canvas,
      Offset(
        (logicalSize - painter.width) / 2,
        (logicalSize - painter.height) / 2,
      ),
    );

    final image = await recorder.endRecording().toImage(
      (logicalSize * scale).round(),
      (logicalSize * scale).round(),
    );
    final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (pixels == null) {
      image.dispose();
      return null;
    }

    final width = image.width;
    final height = image.height;
    var minX = width;
    var minY = height;
    var maxX = -1;
    var maxY = -1;

    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final alpha = pixels.getUint8((y * width + x) * 4 + 3);
        if (alpha <= 8) continue;
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }

    if (maxX < minX || maxY < minY) {
      image.dispose();
      return null;
    }

    return _VisibleEmoji(
      image,
      Rect.fromLTRB(
        minX.toDouble(),
        minY.toDouble(),
        (maxX + 1).toDouble(),
        (maxY + 1).toDouble(),
      ),
    );
  }

  void _paintCenteredEmoji(
    Canvas canvas,
    _VisibleEmoji emoji,
    Rect circleRect,
  ) {
    final sourceSize = emoji.sourceRect.size;
    final maxDimension = circleRect.shortestSide * 0.58;
    final scale = maxDimension / sourceSize.longestSide;
    final destinationSize = Size(
      sourceSize.width * scale,
      sourceSize.height * scale,
    );
    final destinationRect = Rect.fromCenter(
      center: circleRect.center,
      width: destinationSize.width,
      height: destinationSize.height,
    );

    canvas.drawImageRect(
      emoji.image,
      emoji.sourceRect,
      destinationRect,
      Paint()..filterQuality = FilterQuality.high,
    );
  }

  void _paintCenteredText(
    Canvas canvas,
    String text,
    Rect bounds,
    TextStyle style,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout(maxWidth: bounds.width);
    painter.paint(
      canvas,
      Offset(
        bounds.left + (bounds.width - painter.width) / 2,
        bounds.top + (bounds.height - painter.height) / 2,
      ),
    );
  }
}

class _VisibleEmoji {
  const _VisibleEmoji(this.image, this.sourceRect);

  final ui.Image image;
  final Rect sourceRect;
}
