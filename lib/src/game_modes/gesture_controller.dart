part of 'one_second_game.dart';

extension _GestureController on OneSecondGame {
  static const int _tapWindowMs = 180; // 이 시간 이하면 탭으로 간주
  static const double _tapMoveMax = 18.0; // 이 거리 이하면 탭으로 간주
  static const double _cornerRatio = 0.18; // 화면의 18% 정사각형 영역을 코너로 간주
  static const int _debugWindowMs = 1500; // 디버그 5연타 유효 시간
  static const int _debugNeedTaps = 5;

  // 슬라이스 경로에 닿는 사각형들이 순서 규칙을 만족하는지 검증
  // 순서 있는 사각형이 경로에 포함될 경우, 가장 낮은 order가 현재 기대 순서와 같아야 함
  // 경로가 사각형에 처음 닿는 path index를 반환
  int _firstContactIndex(RectangleShape rect, List<Vector2> path) {
    final bounds = rect.toRect();
    for (int i = 0; i < path.length - 1; i++) {
      final p1 = path[i];
      final p2 = path[i + 1];
      if (bounds.contains(Offset(p1.x, p1.y)) ||
          bounds.contains(Offset(p2.x, p2.y))) {
        return i;
      }
      // 선분-사각형 교차 확인
      final intersections = rect.getLineRectangleIntersections(p1, p2, bounds);
      if (intersections.isNotEmpty) return i;
    }
    return path.length; // 미취시 가장 뒤로
  }

  static const double _defaultEnclosureArea = 8000;

  double _enclosurePathArea(List<Vector2> path) {
    if (path.length < 5 || gesture_geometry.calculatePathLength(path) < 80) {
      return 0;
    }
    return gesture_geometry.calculatePolygonArea(path);
  }

  void _resetPathState() {
    _userPath.clear();
    _parabolaPositionsByShape.clear();
    _gestureDashes = null;
  }

  void _appendDragPoint(Vector2 point) {
    _userPath.add(point);
    for (final entry in _parabolaPositionsByShape.entries) {
      entry.value.add(entry.key.position.clone());
    }
  }

  List<Vector2> _judgeDragPath(List<Vector2> path) {
    final filtered = gesture_geometry.filterDensePoints(path, minDistance: 3);
    if (filtered.length <= 2) return [path.first, path.last];
    final window = ((filtered.length - 1) ~/ 4).clamp(1, 4);
    return gesture_geometry.smoothPoints(filtered, window: window);
  }

  void _applyOpenPathTouchPenalties(
    List<Vector2> Function(PositionComponent) pathFor,
  ) {
    final touched = children
        .whereType<PositionComponent>()
        .where(
          (comp) =>
              comp is! TriangleShape &&
              _doesPathTouchComponent(comp, pathFor(comp)),
        )
        .toList();
    _applyTouchPenalty(touched);
  }

  void _applyTouchPenalty(List<PositionComponent> comps) {
    if (comps.isEmpty) return;

    double totalPenalty = 0;

    for (final comp in comps) {
      if (comp is BlinkAlphaTarget && comp.blinkAlpha <= 0) {
        continue;
      }

      if (_isDarkShape(comp)) {
        applyTimePenalty(10);
        _forbiddenHit();
        continue;
      }

      int energy = 0;

      if (comp is CircleShape) energy = comp.count;
      if (comp is RectangleShape) energy = comp.count;
      if (comp is PentagonShape) energy = comp.energy;
      if (comp is HexagonShape) energy = comp.energy;

      totalPenalty += energy.abs();
    }

    if (totalPenalty > 0) {
      applyTimePenalty(totalPenalty);
    }
  }

  void _beginDrag(DragStartEvent event) {
    _resetPathState();
    for (final shape in children.whereType<PositionComponent>()) {
      if (ParabolaMotion.of(shape) != null) {
        _parabolaPositionsByShape[shape] = [];
      }
    }
    _appendDragPoint(event.canvasPosition);

    _dragStartPos = event.canvasPosition;
    _dragLastPos = event.canvasPosition;
    _dragStartTimeMs = DateTime.now().millisecondsSinceEpoch;
  }

  void _finishDrag() {
    if (_isTimeOver || _missionResolved) {
      _resetPathState();
      return;
    }
    final endPos = _dragLastPos ?? _dragStartPos ?? Vector2.zero();
    final nowMs = DateTime.now().millisecondsSinceEpoch.toDouble();
    final durMs = nowMs - _dragStartTimeMs;
    final startPos = _dragStartPos ?? endPos;
    final moved = startPos.distanceTo(endPos);

    // ─────────────────────────────
    // 탭 처리
    // ─────────────────────────────
    if (durMs <= _tapWindowMs &&
        moved <= _tapMoveMax &&
        gesture_geometry.calculatePathLength(_userPath) <= _tapMoveMax) {
      final corner = size.x * _cornerRatio;

      if (endPos.x <= corner && endPos.y <= corner) {
        pauseGame();
        _resetPathState();
        return;
      }

      if (endPos.x >= size.x - corner && endPos.y <= corner) {
        if (_lastTapTime == 0 || (nowMs - _lastTapTime) <= _debugWindowMs) {
          _debugTapCount += 1;
        } else {
          _debugTapCount = 1;
        }
        _lastTapTime = nowMs;

        if (_debugTapCount >= _debugNeedTaps) {
          toggleDebug();
          _debugTapCount = 0;
        }

        _resetPathState();
        return;
      }

      // 도형의 탭 처리 뒤 같은 입력에 드래그 패널티를 적용하지 않는다.
      _resetPathState();
      return;
    }

    // 2개 포인트(시작+끝)만 있어도 슬라이스 판정 가능
    if (_userPath.length < 2) {
      _resetPathState();
      return;
    }
    final judgePath = _judgeDragPath(_userPath);
    final relativePaths = <PositionComponent, List<Vector2>>{};
    final relativeJudgePaths = <PositionComponent, List<Vector2>>{};

    List<Vector2> relativePathFor(PositionComponent shape) {
      final positions = _parabolaPositionsByShape[shape];
      if (positions == null) return _userPath;
      // Translate each input sample from the shape's position at that instant
      // to its current position, where the geometry and slice effects live.
      return relativePaths.putIfAbsent(
        shape,
        () => [
          for (var i = 0; i < _userPath.length; i++)
            _userPath[i] + (shape.position - positions[i]),
        ],
      );
    }

    List<Vector2> pathFor(PositionComponent shape) {
      if (!_parabolaPositionsByShape.containsKey(shape)) return judgePath;
      return relativeJudgePaths.putIfAbsent(
        shape,
        () => _judgeDragPath(relativePathFor(shape)),
      );
    }

    for (final shape in children.whereType<PositionComponent>()) {
      if (!shape.isRemoving &&
          _isDarkShape(shape) &&
          _doesPathTouchComponent(shape, pathFor(shape))) {
        _hitForbiddenShape();
        _resetPathState();
        return;
      }
    }

    // straightDist는 스무딩 전 실제 제스처 시작·끝 거리로 측정
    final straightDist = _userPath.first.distanceTo(_userPath.last);

    // ─────────────────────────────
    // 슬라이스 제스처 판정
    // ─────────────────────────────

    // final bool isLongEnough = _isLongEnoughForAnyRect(straightDist);

    final isSliceGesture =
        straightDist > 20 && // 너무 짧은 터치를 슬라이스로 오인 방지
        gesture_geometry.isStraightLine(judgePath);

    if (isSliceGesture) {
      // 경로에 닿는 사각형 목록을 먼저 수집 (blocker 면제 판단에도 사용)
      final slicedRects = children
          .whereType<RectangleShape>()
          .where(
            (r) =>
                gesture_geometry.isRealSlice(r.getWorldCorners(), pathFor(r)),
          )
          .toList();

      // 다른 주요 게임 도형들이 슬라이스 경로에 있는지 확인
      final overlappingShapes = <PositionComponent>[];
      for (final comp in children.whereType<PositionComponent>()) {
        bool isDarkRect = comp is RectangleShape && comp.isDark;

        if (comp is CircleShape ||
            comp is TriangleShape ||
            comp is PentagonShape ||
            comp is HexagonShape ||
            isDarkRect) {
          if (_doesPathTouchComponent(comp, pathFor(comp))) {
            overlappingShapes.add(comp);
          }
        }
      }

      if (overlappingShapes.isNotEmpty) {
        // 슬라이스 대상 사각형 Rect 집합
        final slicedRectBounds = slicedRects.map((r) => r.toRect()).toList();

        // blocker(삼각형 등) 면제 판단:
        // 경로가 blocker bounding box 안으로 들어오는 포인트가 없으면 → 면제 (노출된 rect만 통과)
        // 포인트가 하나라도 있으면 → 삼각형 영역을 지나간 것 → 차단
        final realBlockers = overlappingShapes.where((blocker) {
          if (_parabolaPositionsByShape.containsKey(blocker)) return true;
          final blockerRect = blocker.toRect();

          // blocker가 슬라이스 대상 사각형과 아예 안 겹치면 → 항상 차단 (무관한 도형)
          final overlapsAnyRect = slicedRectBounds.any(
            (r) => r.overlaps(blockerRect),
          );
          if (!overlapsAnyRect) return true;

          // 경로 포인트가 blocker bounding box 안에 들어오는지 확인
          final pathEntersBlocker = judgePath.any(
            (p) => blockerRect.contains(Offset(p.x, p.y)),
          );

          // 선분 교차도 확인 (포인트는 밖에 있어도 선분이 bbox를 통과하는 경우)
          final lineEntersBlocker =
              !pathEntersBlocker &&
              (() {
                for (int i = 0; i < judgePath.length - 1; i++) {
                  if (gesture_geometry.lineIntersectsRect(
                    judgePath[i],
                    judgePath[i + 1],
                    blockerRect,
                  )) {
                    return true;
                  }
                }
                return false;
              })();

          final touchesBbox = pathEntersBlocker || lineEntersBlocker;

          // bounding box에 닿았으면 → 삼각형 영역 통과로 간주 → 차단
          // 닿지 않았으면 → 노출된 rect만 통과 → 면제
          return touchesBbox;
        }).toList();

        if (realBlockers.isNotEmpty) {
          debugPrint(
            '[SLICE BLOCKED] Path enters blocker bbox: ${realBlockers.map((c) => c.runtimeType)}',
          );
          _applyTouchPenalty(realBlockers);
          _resetPathState();
          return;
        }

        // 모든 blocker bounding box를 회피 → 슬라이스 허용
        debugPrint(
          '[SLICE ALLOWED] Path avoids all blocker bboxes: ${overlappingShapes.map((c) => c.runtimeType)}',
        );
      }

      if (slicedRects.isNotEmpty) {
        // 경로가 닿은 순서(traversal order)대로 정렬
        slicedRects.sort((a, b) {
          final hasMovingTarget = _parabolaPositionsByShape.isNotEmpty;
          final aPath = hasMovingTarget ? relativePathFor(a) : judgePath;
          final bPath = hasMovingTarget ? relativePathFor(b) : judgePath;
          return _firstContactIndex(
            a,
            aPath,
          ).compareTo(_firstContactIndex(b, bPath));
        });

        bool isIllegalSlice = false;
        bool stopSlicing = false;
        bool hitAnyExpected = false;

        for (final rect in slicedRects) {
          if (stopSlicing) break;

          if (rect.order == null) {
            rect.touchAtPoint(pathFor(rect));
            continue;
          }

          final expected = _getExpectedRect();

          if (expected == null || rect.order == expected.order) {
            // 올바른 순서의 사각형을 타격함
            rect.touchAtPoint(pathFor(rect));
            hitAnyExpected = true;
          } else {
            // 기대하지 않은 순서의 사각형을 타격함
            if (hitAnyExpected) {
              // 한 제스처 내에서 올바른 앞 번호 사각형을 쳤지만, 완전히 제거(카운트=0)되지 않아서
              // 뒤에 있는 번호로 차례가 넘어가지 않은 경우입니다.
              // 이 경우 뒤에 닿은 다른 번호의 사각형들은 슬라이스를 무시합니다. (페널티 없음)
              debugPrint(
                '[RECT ORDER] Ignored correctly-sequenced rect because expected rect is not yet destroyed. rect=${rect.order}, expected=${expected.order}',
              );
              stopSlicing = true;
            } else {
              // 처음부터 틀린 사각형을 타격 (예: 역방향) → 전체 차단 및 페널티 부여
              isIllegalSlice = true;
              break;
            }
          }
        }

        if (isIllegalSlice) {
          debugPrint('[RECT ORDER BLOCKED] Wrong order slice attempted');
          _applyTouchPenalty(slicedRects.cast<PositionComponent>());
        }
      }

      _resetPathState();
      return;
    }

    final touchedRects = children
        .whereType<RectangleShape>()
        .where((r) => _doesPathTouchComponent(r, pathFor(r)))
        .toList();

    if (touchedRects.isNotEmpty) {
      for (final rect in touchedRects) {
        rect.touchAtPoint(pathFor(rect));
      }
      _resetPathState();
      return;
    }

    // ─────────────────────────────
    // 원 판정 시작
    // ─────────────────────────────
    final area = _enclosurePathArea(judgePath);
    final meetsDefaultArea = area >= _defaultEnclosureArea;
    final enclosedTriangles = <TriangleShape>[];
    if (area > 0) {
      final defaultSize = TriangleShape.defaultSize;
      final defaultSizeArea = defaultSize.x * defaultSize.y;
      for (final triangle in children.whereType<TriangleShape>()) {
        if (triangle.isDark ||
            triangle.isRemoving ||
            triangle.wasRemovedByUser) {
          continue;
        }
        final sizeRatio = triangle.size.x * triangle.size.y / defaultSizeArea;
        final minArea = _defaultEnclosureArea * math.min(1.0, sizeRatio);
        final trianglePath = pathFor(triangle);
        final triangleArea = identical(trianglePath, judgePath)
            ? area
            : _enclosurePathArea(trianglePath);
        if (area >= minArea &&
            triangleArea >= minArea &&
            triangle.isFullyEnclosedByUserPath(trianglePath)) {
          enclosedTriangles.add(triangle);
        }
      }
    }

    if (!meetsDefaultArea && enclosedTriangles.isEmpty) {
      _applyOpenPathTouchPenalties(pathFor);
      _resetPathState();
      return;
    }

    final touchedOtherShapes = <PositionComponent>[];

    for (final comp in children.whereType<PositionComponent>()) {
      // D/DR로 완전히 숨겨진 도형은 감싸기 대상이나 방해물이 아니다.
      if (comp is BlinkAlphaTarget && comp.blinkAlpha <= 0) continue;

      if (comp is CircleShape ||
          comp is RectangleShape ||
          comp is PentagonShape ||
          comp is HexagonShape ||
          (comp is TriangleShape && comp.isDark)) {
        // An enclosed center already blocks the gesture. Only check edge
        // contact when the center is outside the loop.
        final contactPath = pathFor(comp);
        if (gesture_geometry.isPointInPolygon(
              comp.absoluteCenter,
              contactPath,
            ) ||
            _doesPathTouchComponent(comp, contactPath)) {
          touchedOtherShapes.add(comp);
        }
      }
    }

    // ─────────────────────────────
    // 패널티 처리
    // ─────────────────────────────
    if (touchedOtherShapes.isNotEmpty) {
      if (meetsDefaultArea) {
        _applyTouchPenalty(touchedOtherShapes);
      } else {
        // The smaller loop can target a triangle with the original touch penalties.
        _applyOpenPathTouchPenalties(pathFor);
      }
      _resetPathState();
      return;
    }

    if (enclosedTriangles.any((triangle) => triangle.order != null)) {
      int? expectedOrder;
      for (final triangle in children.whereType<TriangleShape>()) {
        final order = triangle.order;
        if (order == null ||
            triangle.isDark ||
            triangle.isRemoving ||
            triangle.wasRemovedByUser) {
          continue;
        }
        if (expectedOrder == null || order < expectedOrder) {
          expectedOrder = order;
        }
      }

      // Validate the whole gesture before damaging any enclosed triangle.
      for (final triangle in enclosedTriangles) {
        if (triangle.order != null && triangle.order != expectedOrder) {
          triangle.onForbiddenTouch?.call();
          _resetPathState();
          return;
        }
      }
    }

    for (final triangle in enclosedTriangles) {
      triangle.triggerDisappear();
    }

    _resetPathState();
  }

  // [CHANGED] 도형별 정밀 히트판정으로 교체 (bounding box → 실제 형태)
  bool _doesPathTouchComponent(PositionComponent comp, List<Vector2> path) {
    if (comp is BlinkAlphaTarget && comp.blinkAlpha <= 0) return false;

    if (comp is TriangleShape) {
      // 삼각형: 기존 getTriangleVertices() 재사용 (월드 좌표)
      return gesture_geometry.doesPathTouchPolygon(
        comp.getTriangleVertices(),
        path,
      );
    }
    if (comp is CircleShape) {
      // 원: 중심 + 반지름으로 원 판정
      return gesture_geometry.doesPathTouchCircle(
        comp.absoluteCenter,
        comp.size.x * 0.48,
        path,
      );
    }
    if (comp is PentagonShape) {
      // 오각형: 월드 좌표 꼭짓점 5개 계산 후 폴리곤 판정
      return gesture_geometry.doesPathTouchPolygon(
        _getPentagonVertices(comp),
        path,
      );
    }
    if (comp is HexagonShape) {
      // 육각형: 월드 좌표 꼭짓점 6개 계산 후 폴리곤 판정
      return gesture_geometry.doesPathTouchPolygon(
        _getHexagonVertices(comp),
        path,
      );
    }
    if (comp is RectangleShape) {
      return gesture_geometry.doesPathTouchPolygon(
        comp.getWorldCorners(),
        path,
      );
    }
    return gesture_geometry.doesPathTouchRect(comp.toRect(), path);
  }

  // [NEW] 오각형 월드 꼭짓점 반환 (pentagon_shape.dart의 _buildPentagonPath와 동일한 공식)
  List<Vector2> _getPentagonVertices(PentagonShape comp) {
    // _visualPentagonCenter 오프셋 반영
    final localCenter = Vector2(
      comp.size.x / 2 - comp.size.x * 0.04,
      comp.size.y / 2 + comp.size.y * 0.04,
    );
    // 월드 좌표로 변환 (anchor = center이므로 position이 도형 중심)
    final topLeft = comp.position - comp.size / 2;
    final worldCenter = topLeft + localCenter;
    final radius = comp.size.x * 0.392;

    return List.generate(5, (i) {
      final a = (-90 + i * 72) * math.pi / 180;
      return worldCenter + Vector2(math.cos(a) * radius, math.sin(a) * radius);
    });
  }

  // [NEW] 육각형 월드 꼭짓점 반환 (hexagon_shape.dart의 _buildHexagonPath와 동일한 공식)
  List<Vector2> _getHexagonVertices(HexagonShape comp) {
    final worldCenter = comp.absoluteCenter;
    // inset = strokeWidth/2 + 10 = 3 + 10 = 13, radius = size.x/2 - 13
    final radius = comp.size.x / 2 - 13.0;
    const angleOffset = -math.pi / 30;

    return List.generate(6, (i) {
      final a = (math.pi / 3) * i + angleOffset;
      return worldCenter + Vector2(math.cos(a) * radius, math.sin(a) * radius);
    });
  }

  Path _buildGestureDashes() {
    final filteredPoints = gesture_geometry.filterDensePoints(
      _userPath,
      minDistance: 6,
    );
    final smoothedPoints = gesture_geometry.smoothPoints(
      filteredPoints,
      window: 2,
    );
    final source = _buildSmoothedPath(smoothedPoints);
    const double dashLength = 10;
    const double gapLength = 6;
    final dashes = Path();
    for (final metric in source.computeMetrics()) {
      double distance = 0.0;
      while (distance < metric.length) {
        final len = math.min(dashLength, metric.length - distance);
        dashes.addPath(
          metric.extractPath(distance, distance + len),
          Offset.zero,
        );
        distance += dashLength + gapLength;
      }
    }
    return dashes;
  }

  // ===== path smoothing helper =====
  Path _buildSmoothedPath(List<Vector2> points) {
    if (points.length < 3) {
      final p = Path();
      if (points.isNotEmpty) {
        p.moveTo(points.first.x, points.first.y);
        for (final pt in points.skip(1)) {
          p.lineTo(pt.x, pt.y);
        }
      }
      return p;
    }

    final path = Path();
    path.moveTo(points.first.x, points.first.y);

    for (int i = 1; i < points.length - 1; i++) {
      final p0 = points[i];
      final p1 = points[i + 1];

      final mid = Offset((p0.x + p1.x) / 2, (p0.y + p1.y) / 2);

      path.quadraticBezierTo(p0.x, p0.y, mid.dx, mid.dy);
    }

    path.lineTo(points.last.x, points.last.y);
    return path;
  }
}
