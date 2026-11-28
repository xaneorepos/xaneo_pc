import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/message_color_presets.dart';
import '../providers/appearance_provider.dart';
import '../providers/scale_provider.dart';
import '../providers/theme_provider.dart';

enum ToastType { info, success, error, warning }

class CustomToast {
  static OverlayEntry? _visible;
  static Object? _pending;

  static void show(
    BuildContext context,
    String message, {
    ToastType type = ToastType.info,
    Duration duration = const Duration(seconds: 3),
    bool useXnx = true,
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    final request = Object();
    _pending = request;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (!identical(_pending, request)) return;
      _pending = null;
      if (!overlay.mounted) return;

      _removeVisible();
      late final OverlayEntry entry;
      entry = OverlayEntry(
        builder: (_) => _ToastWidget(
          message: message,
          type: type,
          duration: duration,
          useXnx: useXnx,
          onDismiss: () {
            if (identical(_visible, entry)) _removeVisible();
          },
        ),
      );
      overlay.insert(entry);
      _visible = entry;
    });
    binding.ensureVisualUpdate();
  }

  static void hide() {
    _pending = null;
    _removeVisible();
  }

  static void _removeVisible() {
    final entry = _visible;
    _visible = null;
    entry?.remove();
    entry?.dispose();
  }
}

class _ToastWidget extends StatefulWidget {
  const _ToastWidget({
    required this.message,
    required this.type,
    required this.duration,
    required this.useXnx,
    required this.onDismiss,
  });

  final String message;
  final ToastType type;
  final Duration duration;
  final bool useXnx;
  final VoidCallback onDismiss;

  @override
  State<_ToastWidget> createState() => _ToastWidgetState();
}

class _ToastWidgetState extends State<_ToastWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );
    _fade = _controller.drive(CurveTween(curve: Curves.ease));
    _slide = _fade.drive(Tween(begin: const Offset(0, .3), end: Offset.zero));
    _controller.forward();
    _timer = Timer(widget.duration, () {
      _controller.reverse().then((_) {
        if (mounted) widget.onDismiss();
      });
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeProvider?>();
    final appearance = context.watch<AppearanceProvider?>();
    final scale = context.watch<ScaleProvider?>()?.scale ?? 1.0;
    final xnx = widget.useXnx ? theme?.xnxTheme : null;
    final isDark =
        theme?.isDarkMode ?? Theme.of(context).brightness == Brightness.dark;
    Color? color(String field) => xnx?.color(
      'toast-${widget.type.name}-$field',
      isDark,
      cssHexAlpha: true,
    );

    final bg = color('bg');
    final text = color('text');
    final border = color('border');
    final icon = color('icon');
    final hasCustomColors = [
      bg,
      text,
      border,
      icon,
    ].any((color) => color != null);
    final raven =
        !hasCustomColors &&
        (!widget.useXnx ||
            appearance?.notificationStyle == NotificationStyle.raven);
    final (iconData, accent) = switch (widget.type) {
      ToastType.success => (
        Icons.check_circle_outline_rounded,
        raven ? const Color(0xFF44FF44) : const Color(0xFF4CAF50),
      ),
      ToastType.warning => (
        Icons.warning_amber_rounded,
        raven ? const Color(0xFFFFB300) : const Color(0xFFFF9800),
      ),
      ToastType.error => (
        Icons.error_outline_rounded,
        raven ? const Color(0xFFFF4444) : const Color(0xFFF44336),
      ),
      ToastType.info => (
        Icons.info_outline_rounded,
        raven ? Colors.white54 : const Color(0xFF2196F3),
      ),
    };
    final background =
        bg ??
        (raven
            ? const Color(0xE6000000)
            : accent.withValues(
                alpha: widget.type == ToastType.warning ? .93 : .9,
              ));
    final frame = border ?? (raven ? const Color(0x1AFFFFFF) : accent);
    final hasStripe = !raven || widget.type != ToastType.info;
    final radius = BorderRadius.circular((raven ? 25 : 12) * scale);

    Widget card = Stack(
      children: [
        DecoratedBox(
          decoration: BoxDecoration(color: background),
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              (hasStripe ? 20 : 16) * scale,
              12 * scale,
              16 * scale,
              12 * scale,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  iconData,
                  color: icon ?? (raven ? accent : Colors.white),
                  size: 16 * scale,
                ),
                SizedBox(width: 10 * scale),
                Flexible(
                  child: Text(
                    widget.message,
                    style: TextStyle(
                      color: text ?? Colors.white,
                      fontSize: 14 * scale,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (hasStripe)
          PositionedDirectional(
            start: 0,
            top: 0,
            bottom: 0,
            width: 4 * scale,
            child: ColoredBox(color: raven ? accent : frame),
          ),
      ],
    );
    if (raven) {
      card = BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: card,
      );
    }

    return Positioned(
      bottom: 24 * scale,
      left: 20 * scale,
      right: 20 * scale,
      child: IgnorePointer(
        child: Center(
          child: FadeTransition(
            opacity: _fade,
            child: SlideTransition(
              position: _slide,
              child: Semantics(
                liveRegion: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: 500 * scale),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        boxShadow: [
                          if (raven && hasStripe)
                            BoxShadow(
                              color: accent.withValues(alpha: .15),
                              blurRadius: 20,
                              spreadRadius: 2,
                            ),
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: raven ? .5 : .3,
                            ),
                            blurRadius: raven ? 32 : 16,
                            offset: Offset(0, raven ? 8 : 4),
                          ),
                        ],
                      ),
                      child: DecoratedBox(
                        position: DecorationPosition.foreground,
                        decoration: BoxDecoration(
                          border: Border.all(color: frame),
                          borderRadius: radius,
                        ),
                        child: ClipRRect(borderRadius: radius, child: card),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
