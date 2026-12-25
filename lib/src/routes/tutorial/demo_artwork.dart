part of '../tutorial_demos.dart';

Widget _shape(
  _Kind kind,
  Offset c, {
  double size = 64,
  double scale = 1,
  double opacity = 1,
  double angle = 0,
  bool dark = false,
  int? hp,
  int? badge,
}) {
  final w = size * kind.wRatio;
  final h = size * kind.hRatio;
  Widget img = Image.asset(
    'assets/shapes/${kind.asset}_3x.png',
    width: w,
    height: h,
    fit: BoxFit.fill,
    color: kind == _Kind.pentagon && !dark ? pentagonColor : null,
    colorBlendMode: BlendMode.srcIn,
  );
  if (dark) {
    img = ColorFiltered(
      colorFilter: const ColorFilter.matrix([
        0.33, 0.33, 0.33, 0, 0, //
        0.33, 0.33, 0.33, 0, 0,
        0.33, 0.33, 0.33, 0, 0,
        0, 0, 0, 1, 0,
      ]),
      child: img,
    );
  }
  return Positioned(
    left: c.dx - w / 2,
    top: c.dy - h / 2,
    width: w,
    height: h,
    child: Opacity(
      opacity: _c01(opacity),
      child: Transform.rotate(
        angle: angle,
        child: Transform.scale(
          scale: scale,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              img,
              if (hp != null && hp > 0)
                Text(
                  '$hp',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w400,
                    color: appInkColor,
                  ),
                ),
              if (badge != null)
                Positioned(
                  left: -4,
                  top: -4,
                  child: Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: Color(0xFFFFA94D),
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '$badge',
                      style: TextStyle(
                        fontFamily: appFontFamily,
                        fontSize: badge > 9 ? 12 : 15,
                        fontWeight: FontWeight.w400,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Finger sprite whose fingertip sits exactly on [tip]. The sprite's index
/// fingertip is at about (0.09 * width, 0); [press] shrinks the hand around it.
Widget _hand(Offset tip, {double press = 0, double opacity = 1}) {
  const w = 44.0;
  return Positioned(
    left: tip.dx - w * 0.09,
    top: tip.dy - 3,
    child: Opacity(
      opacity: _c01(opacity),
      child: Transform.scale(
        scale: 1 - 0.15 * press,
        alignment: const Alignment(-0.82, -1),
        child: SvgPicture.asset(
          tutorialHandAsset,
          width: w,
          height: w / tutorialHandAspectRatio,
        ),
      ),
    ),
  );
}

/// Mini version of the game's timer bar, plus an optional "-3"/"+1" note.
List<Widget> _bar(double ratio, {String? note, bool flash = false}) {
  final color = flash ? _red : _green;
  return [
    Positioned(
      left: 12,
      right: 12,
      top: 10,
      height: 10,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: color, width: 2),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: _c01(ratio),
              heightFactor: 1,
              child: ColoredBox(color: color),
            ),
          ),
        ),
      ),
    ),
    if (note != null)
      Positioned(
        right: 14,
        top: 26,
        child: WordText(
          note,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w400,
            color: note.startsWith('-') ? _red : _green,
          ),
        ),
      ),
  ];
}

/// Attack-timer ring drawn around a shape of [size].
Widget _ring(
  Offset c,
  double size,
  double ratio, {
  double opacity = 1,
  Color? color,
}) {
  final d = size + 12;
  return Positioned(
    left: c.dx - d / 2,
    top: c.dy - d / 2,
    width: d,
    height: d,
    child: Opacity(
      opacity: _c01(opacity),
      child: CustomPaint(painter: _RingPainter(ratio, color)),
    ),
  );
}

Widget _trace(
  List<Offset> pts, {
  required Color color,
  double width = 3,
  bool dashed = false,
  double progress = 1,
  double opacity = 1,
}) {
  return Positioned.fill(
    child: Opacity(
      opacity: _c01(opacity),
      child: CustomPaint(
        painter: _TracePainter(
          pts,
          color: color,
          width: width,
          dashed: dashed,
          progress: progress,
        ),
      ),
    ),
  );
}

Widget _guide(List<Offset> pts) =>
    _trace(pts, color: Colors.black26, width: 2, dashed: true);

/// Shakes [content] and flashes the stage red after [hitAt] (forbidden hit).
List<Widget> _shaken(double t, double hitAt, int ms, List<Widget> content) {
  final flash = t >= hitAt ? 1 - _seg(t, hitAt, hitAt + 0.3) : 0.0;
  return [
    Positioned.fill(
      child: Transform.translate(
        offset: Offset(math.sin(t * ms / 1000 * 40) * 6 * flash, 0),
        child: Stack(children: content),
      ),
    ),
    Positioned.fill(
      child: IgnorePointer(
        child: ColoredBox(color: _red.withValues(alpha: 0.3 * flash)),
      ),
    ),
  ];
}
