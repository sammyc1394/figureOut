import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/config.dart';
import '../config/theme_mode_scope.dart';
import '../config/translation_data.dart';
import 'localization_service.dart';
import 'sheet_service.dart';
import 'translation_sheet_service.dart';

const _versionTab = 'FigureOutVersion';

DateTime _revision(String text) {
  if (!text.endsWith('Z')) throw const FormatException('Expected UTC revision');
  return DateTime.parse(text);
}

class _Snapshot {
  final DateTime revision;
  final Map<String, dynamic> tables;
  final List<StageData> stages;
  final Map<String, Map<String, String>> translations;

  _Snapshot(this.revision, this.tables, this.stages, this.translations);

  static _Snapshot decode(String encoded) =>
      parse(jsonDecode(encoded) as Map<String, dynamic>);

  static _Snapshot parse(Map<String, dynamic> json) {
    final revision = _revision(json['updatedAtUtc'] as String);
    final tables = json['tables'] as Map<String, dynamic>;
    final translations = TranslationSheetService.parse(
      tables['Translations'] as List,
    );
    final parser = SheetService();
    final stages = [
      for (final entry in tables.entries)
        if (entry.key.toLowerCase().contains('stage'))
          parser.parseStage(entry.key, entry.value as List),
    ];
    if (stages.isEmpty) throw const FormatException('Missing stages');
    return _Snapshot(revision, tables, stages, translations);
  }
}

/// A revision and its raw rows are persisted together. Random commands are
/// resolved again locally on mission entry, never frozen into the asset.
class SheetStore {
  SheetStore._();
  static final instance = SheetStore._();
  static const _key = 'figureout_sheet_v1';
  late _Snapshot _current;
  Future<void>? _active;

  List<StageData> get stages => _current.stages;

  Future<void> initialize(SharedPreferences prefs, String locale) async {
    final asset = await rootBundle.loadString('assets/figureout_sheet.json');
    final bundled = jsonDecode(asset) as Map<String, dynamic>;
    final bundledDate = _revision(bundled['updatedAtUtc'] as String);
    _Snapshot? selected;
    try {
      final saved = prefs.getString(_key);
      if (saved != null) {
        final cached = jsonDecode(saved) as Map<String, dynamic>;
        if (_revision(cached['updatedAtUtc'] as String).isAfter(bundledDate)) {
          selected = _Snapshot.parse(cached);
        }
      }
    } catch (error) {
      debugPrint('[Sheet] Invalid saved snapshot: $error');
    }
    _publish(selected ?? _Snapshot.parse(bundled), locale);
  }

  void _publish(_Snapshot snapshot, String locale) {
    final translations = Map.of(translationData);
    for (final entry in snapshot.translations.entries) {
      translations[entry.key] = {...?translations[entry.key], ...entry.value};
    }
    for (final key in const ['howto_trap', 'howto_hold', 'howto_tap_to_play']) {
      translations[key] = {
        ...translations[key]!,
        'en': translationData[key]!['en']!,
      };
    }
    _current = snapshot;
    cachedTranslations = translations;
    i18n = LocalizationService(locale, translations);
    localeRevisionNotifier.value++;
  }

  List<StageData> forMission(List<StageData> visible, int index, int number) {
    final name = visible[index].name;
    if (index >= stages.length ||
        stages[index].name != name ||
        !stages[index].missions.containsKey(number)) {
      // Keep an already open selection stable if the sheet was reorganized.
      return visible;
    }
    final stage = SheetService().parseStage(
      name,
      _current.tables[name] as List,
    );
    return List.of(stages)..[index] = stage;
  }

  Future<void> refresh() =>
      _active ??= _check().whenComplete(() => _active = null);

  Future<void> refreshInBackground() async {
    try {
      await refresh();
    } catch (error) {
      debugPrint('[Sheet] Background update failed: $error');
    }
  }

  Future<void> _check() async {
    final client = http.Client();
    try {
      final api = _SheetsApi(client);
      final next = await api.revision();
      if (!next.isAfter(_current.revision)) return;
      final encoded = await api.download(next);
      final candidate = await compute(_Snapshot.decode, encoded);
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(_key, encoded)) {
        await prefs.reload();
        throw StateError('Could not save the sheet snapshot');
      }
      _publish(candidate, i18n.locale);
    } finally {
      client.close();
    }
  }
}

class _SheetsApi {
  final http.Client client;
  final String _id = dotenv.env['GOOGLESHEETID'] ?? '';
  final String _key = dotenv.env['GOOGLESHEETAPIKEY'] ?? '';

  _SheetsApi(this.client);

  Future<Map<String, dynamic>> _get(
    String path, [
    Map<String, dynamic>? query,
  ]) async {
    if (_id.isEmpty || _key.isEmpty) throw StateError('Missing sheet config');
    final uri = Uri.https(
      'sheets.googleapis.com',
      '/v4/spreadsheets/$_id$path',
      query,
    );
    final response = await client
        .get(
          uri,
          headers: {'X-Goog-Api-Key': _key, 'Cache-Control': 'no-cache'},
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw http.ClientException('Sheet HTTP ${response.statusCode}', uri);
    }
    return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
  }

  DateTime _version(List rows) {
    final headers = (rows.first as List)
        .map((e) => e.toString().trim())
        .toList();
    final column = headers.indexOf('UpdatedAtUtc');
    if (column < 0 ||
        column != headers.lastIndexOf('UpdatedAtUtc') ||
        rows.length != 2) {
      throw const FormatException('Invalid sheet version');
    }
    return _revision(rows.last[column] as String);
  }

  Future<DateTime> revision() async =>
      _version((await _get('/values/$_versionTab'))['values'] as List);

  Future<String> download(DateTime expected) async {
    final metadata = await _get('', {'fields': 'sheets(properties(title))'});
    final stages = (metadata['sheets'] as List)
        .map((sheet) => sheet['properties']['title'] as String)
        .where((name) => name.toLowerCase().contains('stage'));
    final names = [_versionTab, 'Translations', ...stages];
    final response = await _get('/values:batchGet', {
      'ranges': [
        "'$_versionTab'",
        "'Translations'!A:H",
        for (final name in stages) "'${name.replaceAll("'", "''")}'!A:I",
      ],
    });
    final ranges = response['valueRanges'] as List;
    if (ranges.length != names.length ||
        _version(ranges.first['values'] as List) != expected) {
      throw const FormatException('Incomplete or changed sheet revision');
    }
    return jsonEncode({
      'updatedAtUtc': expected.toIso8601String(),
      'tables': {
        for (var i = 1; i < names.length; i++) names[i]: ranges[i]['values'],
      },
    });
  }
}
