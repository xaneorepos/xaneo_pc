import 'package:flutter/painting.dart';

import '../models/xnx_theme.dart';

Map<String, int> windowsNotificationPalette({
  required bool dark,
  XnxTheme? theme,
}) {
  final base = dark ? const Color(0xff17191e) : const Color(0xfffafafd);
  Color resolve(String token, Color fallback, {Color? over}) {
    final color = theme?.color(token, dark);
    return color == null ? fallback : Color.alphaBlend(color, over ?? base);
  }

  final surface = resolve('surface', resolve('bg', base));
  final text = resolve(
    'text',
    dark ? const Color(0xfff5f6f9) : const Color(0xff20242c),
    over: surface,
  );
  final secondary = resolve(
    'text-secondary',
    dark ? const Color(0xffc9ced8) : const Color(0xff484e5d),
    over: surface,
  );
  final muted = resolve('text-muted', secondary, over: surface);
  final control = resolve(
    'surface-hover',
    dark ? const Color(0xff292e37) : const Color(0xffedf0f5),
    over: surface,
  );
  final accent = resolve(
    'btn-primary-bg',
    resolve('accent', dark ? const Color(0xff3d5d96) : const Color(0xff305ca6)),
    over: surface,
  );
  final onAccent = resolve(
    'btn-primary-text',
    accent.computeLuminance() > 0.45
        ? const Color(0xff141820)
        : const Color(0xfffafbff),
    over: accent,
  );
  const error = Color(0xffb72d39);

  return {
    for (final entry in {
      'surface': surface,
      'border': resolve(
        'border',
        dark ? const Color(0xff414550) : const Color(0xffcbd0da),
        over: surface,
      ),
      'text': text,
      'secondary': secondary,
      'muted': muted,
      'control': control,
      'entry': resolve('bg-secondary', control, over: surface),
      'accent': accent,
      'on_accent': onAccent,
      'logo': surface.computeLuminance() > 0.45
          ? text
          : const Color(0xffffffff),
      'error_tint': Color.alphaBlend(error.withValues(alpha: 0.16), surface),
      'error_text': dark ? const Color(0xffffd7dc) : const Color(0xff82212b),
    }.entries)
      entry.key: entry.value.toARGB32() & 0x00ffffff,
  };
}
