import 'package:flutter_test/flutter_test.dart';
import 'package:spohrdz/models/models.dart';
import 'package:spohrdz/theme/theme_controller.dart';

void main() {
  test('ThemeConfig serializes and deserializes cleanly', () {
    final original = SpohrdzThemeConfig.builtInPresets.first;
    final roundTrip = SpohrdzThemeConfig.fromJson(original.toJson());
    expect(roundTrip.name, original.name);
    expect(roundTrip.panelOpacity, original.panelOpacity);
    expect(roundTrip.blurSigma, original.blurSigma);
  });

  test('Track duration formatting works', () {
    const t = Track(id: 'abc', title: 'Song', artist: 'Artist', durationSec: 205);
    expect(t.durationFormatted, '3:25');
  });
}
