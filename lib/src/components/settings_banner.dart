import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../../word_text.dart';
import '../config/config.dart';
import '../config/theme_mode_scope.dart';
import '../services/ad_manager.dart';

class SettingsBanner extends StatelessWidget {
  const SettingsBanner({super.key});

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) {
      return const SizedBox.shrink();
    }
    final current = ModalRoute.isCurrentOf(context) == true;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.floor();
        if (width < AdSize.banner.width) return const SizedBox.shrink();
        return _BannerSlot(width: width, current: current);
      },
    );
  }
}

class _BannerSlot extends StatefulWidget {
  const _BannerSlot({required this.width, required this.current});

  final int width;
  final bool current;

  @override
  State<_BannerSlot> createState() => _BannerSlotState();
}

class _BannerSlotState extends State<_BannerSlot> {
  final _placement = AdManager.instance.settingsBanner;
  final _owner = Object();
  AdSize? _size;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_BannerSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.width != widget.width) _size = null;
    if (oldWidget.width != widget.width ||
        oldWidget.current != widget.current) {
      _sync();
    }
  }

  void _sync() {
    final revision = ++_revision;
    _placement.detach(_owner);
    if (!widget.current) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || revision != _revision) return;
      if (_size == null) {
        try {
          final size =
              await AdSize.getCurrentOrientationAnchoredAdaptiveBannerAdSize(
                widget.width,
              );
          if (!mounted || revision != _revision) return;
          if (size == null || size.height <= 0 || size.width > widget.width) {
            debugPrint('[SettingsBanner] Invalid size for ${widget.width}');
            return;
          }
          setState(() => _size = size);
        } catch (error) {
          debugPrint('[SettingsBanner] Size request failed: $error');
          return;
        }
      }
      if (ModalRoute.of(context)?.isCurrent == true) {
        _placement.attach(_owner, _size!);
      }
    });
  }

  @override
  void dispose() {
    _placement.detach(_owner);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = ThemeModeScope.of(context);
    return SizedBox(
      width: double.infinity,
      height: (_size ?? AdSize.banner).height.toDouble(),
      child: ListenableBuilder(
        listenable: _placement,
        builder: (context, _) {
          if (!widget.current) return const SizedBox.shrink();
          final ad = _placement.adFor(_owner);
          if (ad != null) {
            return Center(
              child: SizedBox(
                width: ad.size.width.toDouble(),
                height: ad.size.height.toDouble(),
                child: AdWidget(key: ObjectKey(ad), ad: ad),
              ),
            );
          }
          if (!_placement.unavailableFor(_owner)) {
            return const SizedBox.shrink();
          }
          return Center(
            child: WordText(
              i18n.t('settings_banner_unavailable'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: appFontFamily,
                fontSize: minimumUiFontSize,
                color: dark ? Colors.white70 : appInkColor,
              ),
            ),
          );
        },
      ),
    );
  }
}
