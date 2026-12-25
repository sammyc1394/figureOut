part of '../tutorial_demos.dart';

double _c01(double v) => v.clamp(0.0, 1.0).toDouble();

/// Progress of t inside [a, b], clamped to 0..1.
double _seg(double t, double a, double b) => _c01((t - a) / (b - a));

/// 0 -> 1 -> 0 triangle wave with period 1.
double _tri(double x) {
  final f = x - x.floorToDouble();
  return f < 0.5 ? f * 2 : 2 - f * 2;
}

/// Short 0..1..0 bump around each time in [times].
double _pulse(double t, List<double> times, [double width = 0.04]) {
  var v = 0.0;
  for (final a in times) {
    v = math.max(v, 1 - _c01((t - a).abs() / width));
  }
  return v;
}

/// Point at fraction u (by length) along a polyline.
Offset _along(List<Offset> pts, double u) {
  final lens = <double>[];
  var total = 0.0;
  for (var i = 0; i < pts.length - 1; i++) {
    final l = (pts[i + 1] - pts[i]).distance;
    lens.add(l);
    total += l;
  }
  var d = _c01(u) * total;
  for (var i = 0; i < lens.length; i++) {
    if (d <= lens[i] || i == lens.length - 1) {
      final f = lens[i] == 0 ? 0.0 : _c01(d / lens[i]);
      return Offset.lerp(pts[i], pts[i + 1], f)!;
    }
    d -= lens[i];
  }
  return pts.last;
}

/// Linear interpolation between (time, point) keyframes.
Offset _keys(double t, List<(double, Offset)> k) {
  if (t <= k.first.$1) return k.first.$2;
  for (var i = 0; i < k.length - 1; i++) {
    if (t <= k[i + 1].$1) {
      return Offset.lerp(k[i].$2, k[i + 1].$2, _seg(t, k[i].$1, k[i + 1].$1))!;
    }
  }
  return k.last.$2;
}

List<Offset> _ellipse(
  Offset c,
  double rx,
  double ry, {
  int n = 48,
  double turns = 1,
  double start = -math.pi / 2,
}) {
  return [
    for (var i = 0; i <= n; i++)
      c +
          Offset(
            math.cos(start + 2 * math.pi * turns * i / n) * rx,
            math.sin(start + 2 * math.pi * turns * i / n) * ry,
          ),
  ];
}
