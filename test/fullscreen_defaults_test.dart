import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:still/services/settings_service.dart';

void main() {
  test('fresh defaults and fullscreen reset agree', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsService.create();
    final defaults = [settings.lyricFontSize, settings.lyricTranslationFontSize,
      settings.lyricFontWeight, settings.lyricScrollPosition];
    settings.lyricFontSize = 80;
    settings.lyricTranslationFontSize = 40;
    settings.lyricFontWeight = 400;
    settings.lyricScrollPosition = 0.2;
    settings.resetFullscreenLyrics();
    expect([settings.lyricFontSize, settings.lyricTranslationFontSize,
      settings.lyricFontWeight, settings.lyricScrollPosition], defaults);
  });

  test('saved user preferences are not silently migrated to new defaults', () async {
    SharedPreferences.setMockInitialValues({'lyricFontSize': 34.0,
      'lyricTranslationFontSize': 20.0, 'lyricScrollPosition': 0.24});
    final settings = await SettingsService.create();
    expect(settings.lyricFontSize, 34);
    expect(settings.lyricTranslationFontSize, 20);
    expect(settings.lyricScrollPosition, 0.24);
  });

  test(
    'Coriander comparison background is opt-in without shifting old indices',
    () async {
      expect(LyricsBackgroundStyle.cover.index, 0);
      expect(LyricsBackgroundStyle.gradient.index, 1);
      expect(LyricsBackgroundStyle.solid.index, 2);
      expect(LyricsBackgroundStyle.coriander.index, 3);

      SharedPreferences.setMockInitialValues({'lyricsBackgroundStyle': 2});
      final settings = await SettingsService.create();
      expect(settings.lyricsBackgroundStyle, LyricsBackgroundStyle.solid);
      settings.lyricsBackgroundStyle = LyricsBackgroundStyle.coriander;
      expect(settings.lyricsBackgroundStyle, LyricsBackgroundStyle.coriander);
      settings.dispose();
    },
  );
}
