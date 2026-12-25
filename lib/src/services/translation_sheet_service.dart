class TranslationSheetService {
  static const _labels = {
    'ko': '한국어',
    'en': 'English',
    'ja': '日本語',
    'zh-Hans': '简体中文',
    'zh-Hant': '繁體中文',
    'fr': 'Français',
    'es': 'Español',
  };

  static Map<String, Map<String, String>> parse(List<dynamic> rows) {
    final headers = (rows.first as List)
        .map((e) => e.toString().trim())
        .toList();
    int column(String label) {
      final index = headers.indexOf(label);
      if (index < 0 || index != headers.lastIndexOf(label)) {
        throw FormatException(
          'Missing or duplicate translation column: $label',
        );
      }
      return index;
    }

    final keyColumn = column('Key');
    final columns = _labels.map(
      (locale, label) => MapEntry(locale, column(label)),
    );
    final result = <String, Map<String, String>>{};
    for (final row in rows.skip(1)) {
      String cell(int index) =>
          index < row.length ? row[index].toString().trim() : '';
      final key = cell(keyColumn);
      if (key.isEmpty) continue;
      if (result.containsKey(key)) throw FormatException('Duplicate key: $key');
      result[key] = {
        for (final entry in columns.entries)
          if (cell(entry.value).isNotEmpty) entry.key: cell(entry.value),
      };
    }
    if (result.isEmpty) throw const FormatException('Empty translation sheet');
    return result;
  }
}
