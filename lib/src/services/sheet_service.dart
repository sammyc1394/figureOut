import 'package:flutter/foundation.dart';

import 'package:figureout/src/config/config.dart';
import 'random_context.dart';

part 'sheet_commands.dart';

class SheetService with _SheetCommands {
  StageData parseStage(String name, List<dynamic> rows) {
    if (rows.length < 2) throw FormatException('Empty stage: $name');
    final headers = (rows.first as List)
        .map((value) => value.toString().trim().split('\n').first.trim())
        .toList();
    int column(String label) {
      final index = headers.indexOf(label);
      if (index < 0 || index != headers.lastIndexOf(label)) {
        throw FormatException('Missing or duplicate $label in $name');
      }
      return index;
    }

    // The first row contains both the stage marker and the field labels.
    final stageMarker = RegExp(r'^Stage \d+$');
    if (headers.where(stageMarker.hasMatch).length != 1) {
      throw FormatException('Invalid stage marker in $name');
    }
    final missionHeader = column('Missions');
    final shapeHeader = column('도형 (Shapes)');
    final attackHeader = column('공격 (Attack)');
    final movementHeader = column('이동 (Move)');
    final positionHeader = column('최초 위치 (Initial X, Initial Y)');
    final timeHeader = column('타임');
    final special = name.toLowerCase().contains('special');
    final stage = StageData(
      name: name,
      reward: '',
      timeLimit: '',
      missions: {},
      missionTimeLimits: {},
      missionTitle: {},
      missionIsBoss: {},
    );
    int? currentMission;
    var ctx = RandomContext();
    for (final row in rows.skip(1)) {
      final cells = (row as List).map((e) => e.toString().trim()).toList();
      final marker = _safeGet(cells, missionHeader);
      if (marker.isNotEmpty) {
        final boss = marker.toLowerCase().startsWith('b');
        final match = RegExp(r'^[mM](\d+)').firstMatch(marker);
        if (!boss && match == null) {
          throw FormatException('Invalid mission in $name');
        }
        currentMission = boss
            ? stage.missionTitle.keys.fold<int>(0, (a, b) => a > b ? a : b) + 1
            : int.parse(match![1]!);
        if (currentMission < 1 ||
            stage.missionTitle.containsKey(currentMission)) {
          throw FormatException('Invalid mission number in $name');
        }
        ctx = RandomContext();
        stage.missionTitle[currentMission] = marker;
        stage.missionIsBoss[currentMission] = boss;
        final time = double.tryParse(_safeGet(cells, timeHeader));
        if (time != null && time.isFinite && time > 0) {
          stage.missionTimeLimits[currentMission] = time;
        } else if (!special) {
          throw FormatException('Invalid mission duration in $name');
        }
        continue;
      }
      final rawShapeCell = _safeGet(cells, shapeHeader);
      if (rawShapeCell.isEmpty) continue;
      if (currentMission == null || !_isShapeOrWaitCell(rawShapeCell)) {
        throw FormatException('Invalid shape row in $name');
      }

      final isWait = rawShapeCell.toLowerCase().startsWith('wait');
      final command = isWait ? 'wait' : 'e';
      final rawShape = rawShapeCell;
      final shape = resolveShape(normalizeShape(rawShape), ctx);

      final order = parseOrder(shape, ctx);
      final energy = _parseEnergy(shape, 1, ctx);

      final darkYN = (energy == -1);

      final attackRaw = _safeGet(cells, attackHeader);
      final movement = _safeGet(cells, movementHeader);
      final resolvedMovement = resolveMovement(movement, ctx);

      final rawPosition = _safeGet(cells, positionHeader);
      final zOrder = _parseZOrderPrefix(rawPosition);
      final position = _stripZOrderPrefix(rawPosition);

      final resolvedAttackRaw = resolveAttack(attackRaw, ctx);
      final resolvedPosition = resolvePosition(position, ctx);

      double? attackSeconds;
      double? attackDamage;

      final attackMatch = RegExp(
        r'\(\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*\)',
      ).firstMatch(resolvedAttackRaw);

      if (attackMatch != null) {
        attackSeconds = double.tryParse(attackMatch.group(1)!);
        attackDamage = double.tryParse(attackMatch.group(2)!);
      }
      final exitDamage = double.tryParse(attackRaw);

      final enemy = EnemyData(
        command: command,
        shape: shape,
        movement: resolvedMovement,
        position: resolvedPosition,
        mission: currentMission,
        attackSeconds: attackSeconds,
        attackDamage: attackDamage,
        offscreenExitPenalty:
            exitDamage != null && exitDamage.isFinite && exitDamage < 0
            ? -exitDamage
            : null,
        order: order,
        energy: energy,
        darkYN: darkYN,
        zOrder: zOrder,
      );

      stage.missions.putIfAbsent(currentMission, () => []).add(enemy);
    }
    if (special && stage.missions.isEmpty) {
      stage.missions[1] = [];
      stage.missionTitle[1] = '무한모드';
    }
    // The sheet can reserve mission numbers with a title but no gameplay rows.
    if (stage.missions.isEmpty || stage.missionTitle.isEmpty) {
      throw FormatException('Missing mission data in $name');
    }
    return stage;
  }

  String _safeGet(List<String> cells, int index) {
    if (index < cells.length) return cells[index];
    return '';
  }
}

class StageData {
  final String name;
  String reward;
  String timeLimit; //Default time limit
  final Map<int, List<EnemyData>> missions;
  final Map<int, double> missionTimeLimits;
  final Map<int, String> missionTitle;

  Map<int, bool> missionIsBoss;

  StageData({
    required this.name,
    required this.reward,
    required this.timeLimit,
    required this.missions,
    required this.missionTimeLimits,
    required this.missionTitle,
    required this.missionIsBoss,
  });

  @override
  String toString() {
    return '[$name, reward: $reward, missions: ${missions.keys}, missionTitle: $missionTitle, missionTimeLimits: $missionTimeLimits, missionIsBoss: $missionIsBoss]';
  }
}

class EnemyData {
  final String command;
  final String shape;
  final String movement;
  final String position;
  final int mission;
  final double? attackSeconds;
  final double? attackDamage;
  final double? offscreenExitPenalty;
  final int? order;
  final int energy;
  final bool darkYN;
  final bool isBlinking;
  final ShapeZOrder zOrder;

  EnemyData({
    required this.command,
    required this.shape,
    required this.movement,
    required this.position,
    required this.mission,
    required this.energy,
    required this.darkYN,
    this.isBlinking = false,
    this.attackSeconds,
    this.attackDamage,
    this.offscreenExitPenalty,
    this.order,
    this.zOrder = ShapeZOrder.normal,
  });

  @override
  String toString() {
    return '[$command, $shape, $energy, $darkYN, $movement, $position, attack=($attackSeconds, $attackDamage), order=($order)]';
  }
}
