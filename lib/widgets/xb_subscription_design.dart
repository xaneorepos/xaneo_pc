import 'dart:math' as math;

import 'package:flutter/material.dart';

const xbPanel = Color(0xFF0A0A0A);
const xbSurface = Color(0xFF171717);
const xbLine = Color(0xFF333333);
const xbMuted = Color(0xFFA3A3A3);

final xbSubscriptionTheme = ThemeData(
  brightness: Brightness.dark,
  fontFamily: 'Onest',
  cardColor: xbPanel,
  colorScheme: const ColorScheme.dark(
    primary: Colors.white,
    onPrimary: Colors.black,
    surface: xbPanel,
    outline: xbLine,
  ),
);

class XbSubscriptionHero extends StatelessWidget {
  const XbSubscriptionHero({
    super.key,
    required this.brand,
    required this.height,
    this.showClose = false,
    this.animationsEnabled = true,
  });

  final String brand;
  final double height;
  final bool showClose;
  final bool animationsEnabled;

  @override
  Widget build(BuildContext context) {
    const poster = 'assets/xb/hyperspace-poster.png';
    final animate =
        animationsEnabled && !MediaQuery.disableAnimationsOf(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: ColoredBox(
        color: Colors.black,
        child: SizedBox(
          height: height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.asset(
                animate ? 'assets/xb/hyperspace.webp' : poster,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.none,
                excludeFromSemantics: true,
                errorBuilder: (_, error, stackTrace) => Image.asset(
                  poster,
                  fit: BoxFit.cover,
                  filterQuality: FilterQuality.none,
                  excludeFromSemantics: true,
                ),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.center,
                    colors: [Color(0xDD000000), Color(0x00000000)],
                  ),
                ),
              ),
              PositionedDirectional(
                top: 12,
                start: 14,
                end: showClose ? 60 : 14,
                child: Row(
                  children: [
                    Image.asset(
                      'assets/xb/xb-logo.png',
                      width: 44,
                      height: 32,
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                    ),
                    const SizedBox(width: 9),
                    const SizedBox(
                      height: 14,
                      child: VerticalDivider(
                        width: 1,
                        color: Color(0xFF666666),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        brand,
                        style: const TextStyle(
                          color: Color(0xFFCCCCCC),
                          fontSize: 12,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              if (showClose)
                PositionedDirectional(
                  top: 5,
                  end: 5,
                  child: IconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).closeButtonTooltip,
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xB3111111),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close_rounded, size: 19),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class XbPlanTile extends StatelessWidget {
  const XbPlanTile({
    super.key,
    required this.title,
    required this.price,
    required this.period,
    required this.note,
    required this.selected,
    required this.onTap,
    this.scale = 1,
  });

  final String title;
  final String price;
  final String period;
  final String note;
  final bool selected;
  final VoidCallback? onTap;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14 * scale),
      side: BorderSide(color: selected ? Colors.white : xbLine),
    );

    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: selected ? const Color(0xFF1B1B1B) : xbSurface,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          focusColor: const Color(0xFF333333),
          hoverColor: const Color(0x22FFFFFF),
          child: Padding(
            padding: EdgeInsets.all(12 * scale),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(color: xbMuted, fontSize: 12 * scale),
                      ),
                    ),
                    SizedBox(width: 5 * scale),
                    Container(
                      width: 14 * scale,
                      height: 14 * scale,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected
                              ? Colors.white
                              : const Color(0xFF707070),
                          width: selected ? 4 * scale : 1,
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 8 * scale),
                Wrap(
                  spacing: 5 * scale,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      price,
                      style: TextStyle(
                        fontSize: 23 * scale,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.6 * scale,
                      ),
                    ),
                    Text(
                      period,
                      style: TextStyle(color: xbMuted, fontSize: 12 * scale),
                    ),
                  ],
                ),
                SizedBox(height: 3 * scale),
                Text(
                  note,
                  style: TextStyle(
                    color: const Color(0xFFD4D4D4),
                    fontSize: 11 * scale,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A small pixel wave, inspired by the Dot Wave example in LDRS.
class XbLoadingMark extends StatefulWidget {
  const XbLoadingMark({
    super.key,
    this.scale = 1,
    this.color = Colors.white,
    this.animationsEnabled = true,
  });

  final double scale;
  final Color color;
  final bool animationsEnabled;

  @override
  State<XbLoadingMark> createState() => _XbLoadingMarkState();
}

class _XbLoadingMarkState extends State<XbLoadingMark>
    with SingleTickerProviderStateMixin {
  late final _phase = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  bool get _animate =>
      widget.animationsEnabled &&
      !MediaQuery.disableAnimationsOf(context) &&
      TickerMode.valuesOf(context).enabled;

  void _syncMotion() {
    if (_animate) {
      if (!_phase.isAnimating) _phase.repeat();
    } else {
      _phase.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotion();
  }

  @override
  void didUpdateWidget(covariant XbLoadingMark oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animationsEnabled != widget.animationsEnabled) _syncMotion();
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size(29 * widget.scale, 14 * widget.scale),
          painter: _XbLoadingWave(
            phase: _animate ? _phase : null,
            color: widget.color,
          ),
        ),
      ),
    );
  }
}

class _XbLoadingWave extends CustomPainter {
  _XbLoadingWave({required this.phase, required this.color})
    : super(repaint: phase);

  final Animation<double>? phase;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.height / 14;
    final paint = Paint();
    for (var index = 0; index < 4; index++) {
      final position = phase?.value;
      final height = position == null
          ? 0.0
          : Curves.easeInOut.transform(
              math.max(0.0, math.sin(2 * math.pi * (position - index / 8))),
            );
      final dot = Rect.fromCenter(
        center: Offset((4 + index * 7) * unit, (9 - height * 5) * unit),
        width: 4 * unit,
        height: 4 * unit,
      );
      paint.color = color.withValues(alpha: color.a * (0.55 + 0.45 * height));
      canvas.drawRRect(
        RRect.fromRectAndRadius(dot, Radius.circular(unit)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _XbLoadingWave oldDelegate) =>
      oldDelegate.phase != phase || oldDelegate.color != color;
}
