import 'package:flutter/material.dart';

import 'base_custom_modal.dart';

Future<T?> showXbFeatureModal<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  double width = 520,
}) => BaseCustomModal.show<T>(
  context: context,
  modal: _XbFeatureModal(builder: builder, width: width),
);

class _XbFeatureModal extends BaseCustomModal {
  const _XbFeatureModal({required this.builder, required this.width});

  final WidgetBuilder builder;
  final double width;

  @override
  State<_XbFeatureModal> createState() => _XbFeatureModalState();
}

class _XbFeatureModalState extends BaseCustomModalState<_XbFeatureModal> {
  @override
  double get modalWidth => widget.width;

  @override
  double get modalHeightFactor => .9;

  @override
  Widget buildContent(
    BuildContext context,
    ScrollController scrollController,
    bool isDark,
    double scale,
  ) => Material(
    type: MaterialType.transparency,
    child: Builder(builder: widget.builder),
  );
}

class XbFeatureContent extends StatelessWidget {
  const XbFeatureContent({
    super.key,
    required this.title,
    required this.content,
    this.actions = const [],
    this.icon,
    this.subtitle,
  });

  final Widget title;
  final Widget content;
  final List<Widget> actions;
  final IconData? icon;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (icon != null) ...[
              DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.colorScheme.onSurface.withValues(alpha: .06),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Icon(icon, size: 20),
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DefaultTextStyle.merge(
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                    child: Semantics(header: true, child: title),
                  ),
                  if (subtitle case final description?)
                    Text(description, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Flexible(child: content),
        if (actions.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Divider(),
          const SizedBox(height: 4),
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: actions,
          ),
        ],
      ],
    );
  }
}
