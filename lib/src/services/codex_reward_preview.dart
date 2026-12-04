import 'package:flutter/foundation.dart';

bool get codexRewardPreview =>
    kIsWeb &&
    kDebugMode &&
    const bool.fromEnvironment('CODEX_SIDE_PREVIEW') &&
    {'localhost', '127.0.0.1', '::1'}.contains(Uri.base.host);
