part of 'settings_screen.dart';

class _SoundOptions extends StatelessWidget {
  const _SoundOptions();

  static TextStyle _labelStyle(bool dark) => TextStyle(
    fontFamily: appFontFamily,
    fontSize: 20,
    fontWeight: FontWeight.w400,
    color: dark ? Colors.white70 : Colors.black87,
  );

  void _showBgmPicker(BuildContext context) {
    final dark = ThemeModeScope.of(context);
    final audio = AudioManager.instance;
    showModalBottomSheet(
      context: context,
      backgroundColor: Color(dark ? darkBgColor : bgColor),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        final textColor = dark ? Colors.white : appInkColor;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < AudioManager.mainBgmTracks.length; i++)
                ListTile(
                  title: Text(
                    '${i18n.t('settings_bgm')} ${i + 1}',
                    style: TextStyle(
                      fontFamily: appFontFamily,
                      fontSize: 18,
                      color: textColor,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                  trailing: i == audio.mainBgmIndex
                      ? const Icon(Icons.check, color: Color(0xFFED613D))
                      : null,
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    audio.setMainBgm(i);
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioManager.instance;
    final dark = ThemeModeScope.of(context);
    return ListenableBuilder(
      listenable: audio,
      builder: (context, _) {
        final values = [
          audio.isAllSoundEnabled,
          audio.isSoundEnabled,
          audio.isBgmEnabled,
        ];
        final callbacks = <ValueChanged<bool>>[
          (value) {
            audio.setAllSoundEnabled(value);
          },
          (value) {
            audio.setSoundEnabled(value);
          },
          (value) {
            audio.setBgmEnabled(value);
          },
        ];
        const keys = [
          'settings_sound_all',
          'settings_sound_effects',
          'settings_bgm',
        ];
        return Column(
          children: [
            for (var index = 0; index < keys.length; index++) ...[
              if (index > 0) const _RowDivider(),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 64),
                child: Padding(
                  padding: EdgeInsets.only(left: index == 0 ? 0 : 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: index == 2
                            ? InkWell(
                                onTap: () => _showBgmPicker(context),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 14,
                                  ),
                                  child: Row(
                                    children: [
                                      WordText(
                                        i18n.t(keys[index]),
                                        style: _labelStyle(dark),
                                      ),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        color: dark
                                            ? Colors.white38
                                            : Colors.black45,
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : WordText(
                                i18n.t(keys[index]),
                                style: _labelStyle(dark),
                              ),
                      ),
                      Switch.adaptive(
                        value: values[index],
                        onChanged:
                            audio.canChangePreferences &&
                                (index == 0 || audio.isAllSoundEnabled)
                            ? callbacks[index]
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
