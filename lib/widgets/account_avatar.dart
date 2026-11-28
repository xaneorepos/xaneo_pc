import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../providers/theme_provider.dart';
import '../services/api_service.dart';

class AccountAvatar extends StatelessWidget {
  const AccountAvatar({
    super.key,
    required this.name,
    required this.diameter,
    required this.isDark,
    this.avatarUrl,
    this.avatarGradient,
  });

  final String name;
  final double diameter;
  final bool isDark;
  final String? avatarUrl;
  final String? avatarGradient;

  @override
  Widget build(BuildContext context) {
    final parts = avatarGradient?.split('|') ?? [];
    final colors = parts
        .map(
          (part) => int.tryParse(part.trim().replaceFirst('#', ''), radix: 16),
        )
        .whereType<int>()
        .where((color) => color <= 0xffffff && color >= 0)
        .map((color) => Color(0xff000000 | color))
        .toList();
    final color =
        context.xnxColor('text-secondary') ??
        (isDark ? Colors.white70 : Colors.black87);
    final fallback = Container(
      width: diameter,
      height: diameter,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: (isDark ? Colors.white : Colors.black).withValues(alpha: .08),
        gradient: colors.length == 2
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: colors,
              )
            : null,
      ),
      alignment: Alignment.center,
      child: Text(
        name.isEmpty ? '?' : name.characters.first.toUpperCase(),
        style: TextStyle(
          color: colors.length == 2 ? Colors.white : color,
          fontSize: diameter * .4375,
        ),
      ),
    );
    final raw = avatarUrl?.trim();
    if (raw == null || raw.isEmpty) return fallback;
    final source = Uri.tryParse(raw);
    if (source == null) return fallback;

    try {
      final data = source.data;
      if (data != null) {
        if (!data.isMimeType('image/svg+xml')) return fallback;
        return ClipOval(
          child: SvgPicture.memory(
            data.contentAsBytes(),
            colorMapper: const _WhiteAvatarInitial(),
            width: diameter,
            height: diameter,
            fit: BoxFit.cover,
            placeholderBuilder: (_) => fallback,
            errorBuilder: (_, _, _) => fallback,
          ),
        );
      }
    } on FormatException {
      return fallback;
    }

    final uri = source.hasScheme
        ? source
        : Uri.tryParse(ApiService.baseUrl)?.resolve('/').resolveUri(source);
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.scheme != 'https' && uri.scheme != 'http')) {
      return fallback;
    }

    return ClipOval(
      child: uri.path.toLowerCase().endsWith('.svg')
          ? SvgPicture.network(
              uri.toString(),
              colorMapper: const _WhiteAvatarInitial(),
              width: diameter,
              height: diameter,
              fit: BoxFit.cover,
              placeholderBuilder: (_) => fallback,
              errorBuilder: (_, _, _) => fallback,
            )
          : Image.network(
              uri.toString(),
              width: diameter,
              height: diameter,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}

class _WhiteAvatarInitial extends ColorMapper {
  const _WhiteAvatarInitial();

  @override
  Color substitute(
    String? id,
    String elementName,
    String attributeName,
    Color color,
  ) {
    return elementName == 'text' && attributeName == 'fill'
        ? Colors.white
        : color;
  }
}
