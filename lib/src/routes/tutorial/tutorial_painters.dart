part of '../tutorial_demos.dart';

/// Hourglass whose sand runs from the top half to the bottom half.
class _HourglassPainter extends CustomPainter {
  _HourglassPainter(this.progress);

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final glass = Path()
      ..moveTo(2, 2)
      ..lineTo(w - 2, 2)
      ..lineTo(w / 2 + 2, h / 2)
      ..lineTo(w - 2, h - 2)
      ..lineTo(2, h - 2)
      ..lineTo(w / 2 - 2, h / 2)
      ..close();
    canvas.save();
    canvas.clipPath(glass);
    final sand = Paint()..color = Colors.grey;
    final half = h / 2 - 2;
    canvas.drawRect(Rect.fromLTRB(0, 2 + half * progress, w, h / 2), sand);
    canvas.drawRect(Rect.fromLTRB(0, h - 2 - half * progress, w, h), sand);
    canvas.restore();
    if (progress > 0 && progress < 1) {
      canvas.drawLine(
        Offset(w / 2, h / 2),
        Offset(w / 2, h - 2),
        Paint()
          ..color = Colors.grey
          ..strokeWidth = 1.5,
      );
    }
    canvas.drawPath(
      glass,
      Paint()
        ..color = Colors.black54
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_HourglassPainter old) => old.progress != progress;
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.ratio, this.color);

  final double ratio;
  final Color? color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..color =
          color ??
          (ratio <= 0.2 ? const Color(0xFFEE0505) : const Color(0xFFA93A1E));
    canvas.drawArc(
      (Offset.zero & size).deflate(2.5),
      -math.pi / 2,
      2 * math.pi * ratio,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.ratio != ratio || old.color != color;
}

class _TracePainter extends CustomPainter {
  _TracePainter(
    this.pts, {
    required this.color,
    required this.width,
    required this.dashed,
    required this.progress,
  });

  final List<Offset> pts;
  final Color color;
  final double width;
  final bool dashed;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (pts.length < 2) return;
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (final p in pts.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final m in path.computeMetrics()) {
      final end = m.length * _c01(progress);
      if (!dashed) {
        canvas.drawPath(m.extractPath(0, end), paint);
        continue;
      }
      for (var d = 0.0; d < end; d += 11) {
        canvas.drawPath(m.extractPath(d, math.min(d + 6, end)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_TracePainter old) => true;
}

/// Clips one side of the infinite line through a and b.
class _HalfClipper extends CustomClipper<Path> {
  const _HalfClipper(this.a, this.b, this.positive);

  final Offset a;
  final Offset b;
  final bool positive;

  @override
  Path getClip(Size size) {
    final d = (b - a) / (b - a).distance;
    final n = Offset(-d.dy, d.dx) * (positive ? 1 : -1);
    final p1 = a - d * 400;
    final p2 = b + d * 400;
    return Path()..addPolygon([p1, p2, p2 + n * 400, p1 + n * 400], true);
  }

  @override
  bool shouldReclip(_HalfClipper old) =>
      old.a != a || old.b != b || old.positive != positive;
}
