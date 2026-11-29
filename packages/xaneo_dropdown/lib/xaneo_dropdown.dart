import 'dart:math' as math;

import 'package:flutter/material.dart';

class XaneoCustomDropdown<T> extends StatefulWidget {
  const XaneoCustomDropdown({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.label,
    this.hint = '—',
    this.expanded = false,
    this.isDark,
    this.scale = 1,
    this.textColor,
    this.secondaryColor,
    this.mutedColor,
  });

  final T value;
  final List<(T, String)> options;
  final ValueChanged<T>? onChanged;
  final String? label;
  final String hint;
  final bool expanded;
  final bool? isDark;
  final double scale;
  final Color? textColor;
  final Color? secondaryColor;
  final Color? mutedColor;

  @override
  State<XaneoCustomDropdown<T>> createState() => _XaneoCustomDropdownState<T>();
}

class _XaneoCustomDropdownState<T> extends State<XaneoCustomDropdown<T>> {
  static const _accent = Color(0xFF2563EB);

  final _triggerKey = GlobalKey();
  bool _open = false;
  bool _hovered = false;
  bool _focused = false;

  bool get _isDark =>
      widget.isDark ?? Theme.of(context).brightness == Brightness.dark;
  bool get _enabled => widget.onChanged != null && widget.options.isNotEmpty;

  Future<void> _showOptions() async {
    if (!_enabled || _open) return;
    final trigger =
        _triggerKey.currentContext?.findRenderObject() as RenderBox?;
    final overlay =
        Navigator.of(context).overlay?.context.findRenderObject() as RenderBox?;
    if (trigger == null ||
        overlay == null ||
        !trigger.hasSize ||
        !overlay.hasSize) {
      return;
    }

    final scale = widget.scale;
    final dark = _isDark;
    final secondary =
        widget.secondaryColor ?? (dark ? Colors.white70 : Colors.black87);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 150);
    final itemHeight = 34 * scale;
    final menuSize = itemHeight * widget.options.length;
    final gap = 4 * scale;
    final anchor =
        trigger.localToGlobal(Offset.zero, ancestor: overlay) & trigger.size;
    final padding = MediaQuery.paddingOf(context);
    const menuMargin = 8.0;
    final below =
        overlay.size.height - padding.bottom - anchor.bottom - menuMargin - gap;
    final above = anchor.top - padding.top - menuMargin - gap;
    final opensAbove = menuSize > below && above > below;
    final availableHeight = math.max(itemHeight, opensAbove ? above : below);
    final widthLimit = math.max(
      0.0,
      overlay.size.width - padding.horizontal - 2 * menuMargin,
    );
    final width = math.min(widthLimit, math.max(anchor.width, 150 * scale));

    setState(() => _open = true);
    final option = await showMenu<(T, String)>(
      context: context,
      position: RelativeRect.fromSize(
        Rect.fromLTRB(
          anchor.left,
          opensAbove
              ? anchor.top - gap - math.min(menuSize, availableHeight)
              : anchor.bottom + gap,
          anchor.right,
          anchor.bottom + gap,
        ),
        overlay.size,
      ),
      constraints: BoxConstraints(
        minWidth: width,
        maxWidth: math.min(widthLimit, math.max(width, 280 * scale)),
        maxHeight: availableHeight,
      ),
      menuPadding: EdgeInsets.zero,
      popUpAnimationStyle: AnimationStyle(
        duration: duration,
        reverseDuration: duration,
      ),
      color: dark ? const Color(0xFF141417) : Colors.white,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.black.withValues(alpha: dark ? .5 : .12),
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10 * scale),
        side: BorderSide(
          color: dark ? const Color(0xFF27272A) : const Color(0xFFE4E4E7),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      items: [
        for (final option in widget.options)
          PopupMenuItem(
            value: option,
            height: itemHeight,
            padding: EdgeInsets.symmetric(horizontal: 14 * scale),
            child: _option(option, secondary),
          ),
      ],
    );
    if (!mounted) return;
    setState(() => _open = false);
    if (option != null && widget.options.any((item) => item.$1 == option.$1)) {
      widget.onChanged?.call(option.$1);
    }
  }

  Widget _option((T, String) option, Color secondary) {
    final selected = option.$1 == widget.value;
    final scale = widget.scale;
    return Semantics(
      selected: selected,
      child: Row(
        children: [
          Expanded(
            child: Text(
              option.$2,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5 * scale,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? _accent : secondary,
              ),
            ),
          ),
          if (selected) ...[
            SizedBox(width: 12 * scale),
            Icon(Icons.check_rounded, size: 14 * scale, color: _accent),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    final dark = _isDark;
    final darkInk = dark ? Colors.white : Colors.black;
    final text = widget.textColor ?? (dark ? Colors.white : Colors.black87);
    final muted = widget.mutedColor ?? (dark ? Colors.white54 : Colors.black54);
    final label = widget.label;
    final selected = widget.options
        .where((item) => item.$1 == widget.value)
        .firstOrNull;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 150);
    final hovered = _enabled && _hovered;
    final hasAccent = _open || _focused;
    final border = BorderRadius.circular(8 * scale);

    final trigger = Semantics(
      label: label,
      expanded: _open,
      enabled: _enabled,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: _triggerKey,
            borderRadius: border,
            onTap: _enabled ? _showOptions : null,
            onFocusChange: (focused) => setState(() => _focused = focused),
            child: AnimatedContainer(
              duration: duration,
              padding: EdgeInsets.symmetric(
                horizontal: 11 * scale,
                vertical: 6 * scale,
              ),
              decoration: BoxDecoration(
                color: _open
                    ? _accent.withValues(alpha: dark ? .18 : .10)
                    : darkInk.withValues(
                        alpha: hovered
                            ? (dark ? .09 : .06)
                            : (dark ? .05 : .04),
                      ),
                borderRadius: border,
                border: Border.all(
                  color: hasAccent
                      ? _accent
                      : hovered
                      ? (dark ? Colors.white30 : Colors.black38)
                      : darkInk.withValues(alpha: dark ? .10 : .08),
                  width: hasAccent ? 1.5 : 1,
                ),
              ),
              child: Row(
                mainAxisSize: widget.expanded
                    ? MainAxisSize.max
                    : MainAxisSize.min,
                children: [
                  Flexible(
                    fit: widget.expanded ? FlexFit.tight : FlexFit.loose,
                    child: Text(
                      selected?.$2 ?? widget.hint,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12 * scale,
                        fontWeight: FontWeight.w500,
                        color: !_enabled
                            ? muted
                            : _open
                            ? _accent
                            : text,
                      ),
                    ),
                  ),
                  SizedBox(width: 6 * scale),
                  AnimatedRotation(
                    turns: _open ? .5 : 0,
                    duration: duration,
                    curve: Curves.easeInOut,
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 16 * scale,
                      color: _open ? _accent : muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (label == null) return trigger;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: Text(
            label,
            style: TextStyle(fontSize: 12 * scale, color: muted),
          ),
        ),
        SizedBox(height: 5 * scale),
        trigger,
      ],
    );
  }
}
