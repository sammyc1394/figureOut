part of 'sheet_service.dart';

/// Resolves commands with the wave's existing random context. Header lookup
/// and mission grouping stay in SheetService.
mixin _SheetCommands {
  // 랜덤 파싱 정규식 상수화(공격, 이동명령, 위치 등 파싱할때 사용)
  static final RegExp _twoValueRegex = RegExp(
    r'\(\s*((?:[^(),]+|\([^()]*\))*)\s*,\s*((?:[^()]|\([^()]*\))*)\s*\)',
  );
  static final RegExp _threeValueRegex = RegExp(
    r'\(\s*((?:[^(),]+|\([^()]*\))*)\s*,\s*((?:[^(),]+|\([^()]*\))*)\s*,\s*((?:[^()]|\([^()]*\))*)\s*\)',
  );
  static final RegExp _acceleratingZRegex = RegExp(
    r'\bZ\(\s*((?:[^(),]+|\([^()]*\))*)\s*,\s*((?:[^(),]+|\([^()]*\))*)\s*,\s*((?:[^(),]+|\([^()]*\))*)\s*,\s*((?:[^(),]+|\([^()]*\))*)\s*\)',
  );

  static final RegExp _rectangleRandomAngleRegex = RegExp(
    r'/((?:RD|RND)\(-?\d+(?:\.\d+)?,-?\d+(?:\.\d+)?\))',
  );

  // 위치값 앞에 붙은 Top_/Bottom_ 접두사로 z-order 힌트를 파싱한다.
  ShapeZOrder _parseZOrderPrefix(String rawPosition) {
    final lower = rawPosition.trimLeft().toLowerCase();
    if (lower.startsWith('top_')) return ShapeZOrder.top;
    if (lower.startsWith('bottom_')) return ShapeZOrder.bottom;
    return ShapeZOrder.normal;
  }

  // Top_/Bottom_ 접두사를 제거한 순수 위치 문자열을 돌려준다.
  String _stripZOrderPrefix(String rawPosition) {
    final trimmed = rawPosition.trimLeft();
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('top_')) return trimmed.substring(4);
    if (lower.startsWith('bottom_')) return trimmed.substring(7);
    return rawPosition;
  }

  bool _isShapeOrWaitCell(String value) {
    final lower = value.trim().toLowerCase();
    if (lower.isEmpty) return false;
    return lower.startsWith('wait') ||
        lower.startsWith('circle') ||
        lower.startsWith('rectangle') ||
        lower.startsWith('triangle') ||
        lower.startsWith('pentagon') ||
        lower.startsWith('hexagon') ||
        RegExp(r'^[crtph]\d').hasMatch(lower);
  }

  String normalizeShape(String raw) {
    return raw.replaceAll(RegExp(r'\s+'), '');
  }

  int? parseOrder(String shape, RandomContext ctx) {
    if (!shape.contains('_')) return null;

    final rest = shape.substring(shape.indexOf('_') + 1);

    final firstOpen = rest.indexOf('(');

    String orderRaw;

    if (firstOpen == -1) {
      // 2
      orderRaw = rest;
    } else {
      final firstClose = rest.indexOf(')', firstOpen);

      if (firstClose == -1) return null;

      // 괄호 안에 ','가 있으면 order 자체의 랜덤식
      // RD(1,5), RND(1,5), URD(1,5)
      final inside = rest.substring(firstOpen + 1, firstClose);

      if (inside.contains(',')) {
        orderRaw = rest.substring(0, firstClose + 1);
      } else {
        // 2(3) -> (3)은 energy
        orderRaw = rest.substring(0, firstOpen);
      }
    }

    final resolved = resolveRandom(orderRaw, URDField.order, ctx);

    return int.tryParse(resolved);
  }

  String resolveRandom(String str, URDField field, RandomContext ctx) {
    String ret = ctx.resolveRandom(str, field);
    return ret;
  }

  String resolvePosition(String str, RandomContext ctx) {
    if (!str.contains('RD') && !str.contains('RND') && !str.contains('URD')) {
      return str;
    }

    final match = _twoValueRegex.firstMatch(str)!;

    final xRaw = match.group(1)!.trim();
    final yRaw = match.group(2)!.trim();

    debugPrint("[resolvePosition] (xRaw, yRaw) = ($xRaw, $yRaw)");

    final x = resolveRandom(xRaw, URDField.positionX, ctx);
    final y = resolveRandom(yRaw, URDField.positionY, ctx);

    return '($x,$y)';
  }

  String resolveAttack(String str, RandomContext ctx) {
    return str.replaceAllMapped(_twoValueRegex, (match) {
      final secRaw = match.group(1)!.trim();
      final damageRaw = match.group(2)!.trim();

      final sec = resolveRandom(secRaw, URDField.attackSecond, ctx);
      final damage = resolveRandom(damageRaw, URDField.attackDamage, ctx);

      return '($sec,$damage)';
    });
  }

  String resolveShape(String rawShape, RandomContext ctx) {
    rawShape = rawShape.replaceAll(RegExp(r'\s+'), '');
    if (rawShape.startsWith('Rectangle')) {
      rawShape = rawShape.replaceFirstMapped(_rectangleRandomAngleRegex, (
        match,
      ) {
        final angle = resolveRandom(match.group(1)!, URDField.size, ctx);
        return '/$angle';
      });
    }

    final underscoreIndex = rawShape.indexOf('_');

    // order/energy 없는 케이스
    if (underscoreIndex == -1) {
      return resolveRandom(rawShape, URDField.size, ctx);
    }

    final basePart = rawShape.substring(0, underscoreIndex);
    final restPart = rawShape.substring(underscoreIndex + 1);

    // shape + size만 처리
    final resolvedBase = resolveRandom(basePart, URDField.size, ctx);

    // 나머지는 건드리지 않고 그대로 유지
    final ret = '${resolvedBase}_$restPart';

    // print("[DATA] shape resolve = $ret");
    return ret;
  }

  String resolveMovement(String movement, RandomContext ctx) {
    if (movement == '') {
      return '';
    }

    final commands = splitMovementCommands(movement);

    final resolved = commands.map((cmd) {
      final prefix = getMovementPrefix(cmd);
      // Timing-only / loop-only cells (Wait n / Disappear(n) / Repeat / Back): no random values.
      if (prefix.isEmpty) return cmd;
      final type = detectMovementTypeFromPrefix(prefix);

      final resolvedCmd = resolveMovementByType(cmd, type, ctx);

      return resolvedCmd;
    }).toList();

    return resolved.join(', ');
  }

  String resolveMovementByType(
    String cmd,
    MovementValueType type,
    RandomContext ctx,
  ) {
    switch (type) {
      case MovementValueType.positionSpeed:
        final resolvedZ = cmd.replaceAllMapped(_acceleratingZRegex, (match) {
          final x = resolveRandom(
            match.group(1)!.trim(),
            URDField.positionX,
            ctx,
          );
          final y = resolveRandom(
            match.group(2)!.trim(),
            URDField.positionY,
            ctx,
          );
          final speed = resolveRandom(
            match.group(3)!.trim(),
            URDField.movementSpeed,
            ctx,
          );
          final seconds = resolveRandom(
            match.group(4)!.trim(),
            URDField.movementAsec,
            ctx,
          );
          return 'Z($x,$y,$speed,$seconds)';
        });
        return resolvedZ.replaceAllMapped(_threeValueRegex, (match) {
          final x = resolveRandom(match.group(1)!, URDField.positionX, ctx);
          final y = resolveRandom(match.group(2)!, URDField.positionY, ctx);
          final s = resolveRandom(match.group(3)!, URDField.movementSpeed, ctx);
          return '($x,$y,$s)';
        });

      case MovementValueType.speedRadius:
        return cmd.replaceAllMapped(_twoValueRegex, (match) {
          final r = resolveRandom(
            match.group(1)!,
            URDField.movementRadius,
            ctx,
          );
          final s = resolveRandom(match.group(2)!, URDField.movementSpeed, ctx);
          return '($r,$s)';
        });

      case MovementValueType.secPair:
        return cmd.replaceAllMapped(_twoValueRegex, (match) {
          final a = resolveRandom(match.group(1)!, URDField.movementAsec, ctx);
          final b = resolveRandom(match.group(2)!, URDField.movementBsec, ctx);
          return '($a,$b)';
        });
    }
  }

  List<String> splitMovementCommands(String movement) {
    return movement.split(RegExp(r'\s*,\s*(?=[A-Z])'));
  }

  // A movement cell can start with timing lines (Wait n, Disappear(n)) or
  // Repeat/Back, e.g. "Wait 2 / Z(200, 0, 100)". Those lines have no random
  // ranges, so skip them and return the first real movement prefix (or '').
  String getMovementPrefix(String cmd) {
    for (final line in cmd.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || _isTimingOrLoopLine(trimmed)) continue;
      if (trimmed.startsWith('DR')) return 'DR';
      if (trimmed.startsWith('CC')) return 'CC';
      if (trimmed.startsWith('PX')) return 'PX';
      return trimmed.substring(0, 1);
    }
    return '';
  }

  bool _isTimingOrLoopLine(String line) {
    final lower = line.toLowerCase();
    if (lower.startsWith('wait') || lower.startsWith('disappear')) return true;
    final letters = lower.replaceAll(RegExp(r'[^a-z]'), '');
    return letters == 'repeat' || letters == 'back';
  }

  MovementValueType detectMovementTypeFromPrefix(String prefix) {
    switch (prefix) {
      case 'Z':
      case 'B':
      case 'P':
      case 'PX':
        return MovementValueType.positionSpeed;

      case 'C':
      case 'CC':
        return MovementValueType.speedRadius;

      case 'D':
      case 'DR':
        return MovementValueType.secPair;

      case 'L':
        return MovementValueType.positionSpeed; // 일단 임시 (아래 설명)

      default:
        throw Exception('Unknown movement prefix: $prefix');
    }
  }

  // 일반 에너지 파싱(양수). 다크면 굳이 쓰지 않음.
  int _parseEnergy(String s, int def, RandomContext ctx) {
    final end = s.lastIndexOf(')');
    if (end == -1) return def;

    int depth = 0;
    int start = -1;

    for (int i = end; i >= 0; i--) {
      if (s[i] == ')') {
        depth++;
      } else if (s[i] == '(') {
        depth--;

        if (depth == 0) {
          start = i;
          break;
        }
      }
    }

    if (start == -1) return def;

    final energyRaw = s.substring(start + 1, end).trim();

    final resolved = resolveRandom(energyRaw, URDField.energy, ctx);

    return int.tryParse(resolved) ?? def;
  }
}
