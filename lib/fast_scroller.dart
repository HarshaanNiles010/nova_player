import 'package:flutter/material.dart';

/// Right-edge scroll bar with a fixed-size draggable thumb and a letter bubble.
class FastScroller extends StatefulWidget {
  const FastScroller({
    super.key,
    required this.controller,
    required this.labelAt,
    required this.child,
    this.bottomInset = 0,
  });

  final ScrollController controller;

  /// Space at the bottom covered by the floating mini player; the bar
  /// stops above it so the thumb stays reachable.
  final double bottomInset;
  final String? Function(double fraction) labelAt;
  final Widget child;

  @override
  State<FastScroller> createState() => _FastScrollerState();
}

class _FastScrollerState extends State<FastScroller> {
  static const _thumbHeight = 56.0;
  static const _touchWidth = 44.0;
  // Kept off the screen edge, where Android's back gesture steals touches.
  static const _barInset = 12.0;
  bool _dragging = false;

  void _dragBy(double dy, double travel) {
    final position = widget.controller.position;
    final offset = position.pixels + dy / travel * position.maxScrollExtent;
    widget.controller.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final travel =
            constraints.maxHeight - widget.bottomInset - _thumbHeight;
        return Stack(
          children: [
            // The controller is silent about the list's length, so without
            // this the bar would only show (or hide) after a scroll.
            NotificationListener<ScrollMetricsNotification>(
              onNotification: (_) {
                setState(() {});
                return false;
              },
              child: widget.child,
            ),
            Positioned.fill(
              child: ListenableBuilder(
                listenable: widget.controller,
                builder: (context, _) {
                  final controller = widget.controller;
                  if (travel <= 0 ||
                      !controller.hasClients ||
                      !controller.position.hasContentDimensions ||
                      controller.position.maxScrollExtent <= 0) {
                    return const SizedBox.shrink();
                  }
                  final fraction =
                      (controller.offset / controller.position.maxScrollExtent)
                          .clamp(0.0, 1.0);
                  final top = fraction * travel;
                  final label = _dragging ? widget.labelAt(fraction) : null;
                  return Stack(
                    children: [
                      Positioned(
                        top: 0,
                        bottom: widget.bottomInset,
                        right: _barInset + 2,
                        width: 2,
                        child: IgnorePointer(
                          child: ColoredBox(
                            color: colors.outlineVariant.withValues(alpha: 0.4),
                          ),
                        ),
                      ),
                      Positioned(
                        top: top,
                        right: 0,
                        width: _touchWidth,
                        height: _thumbHeight,
                        child: Semantics(
                          label: 'Fast scroll',
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onVerticalDragStart: (_) =>
                                setState(() => _dragging = true),
                            onVerticalDragUpdate: (details) =>
                                _dragBy(details.delta.dy, travel),
                            onVerticalDragEnd: (_) =>
                                setState(() => _dragging = false),
                            onVerticalDragCancel: () =>
                                setState(() => _dragging = false),
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: Container(
                                margin: const EdgeInsets.only(right: _barInset),
                                width: _dragging ? 8 : 6,
                                color: _dragging
                                    ? colors.primary
                                    : colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (label != null)
                        Positioned(
                          top: (top + _thumbHeight / 2 - 32).clamp(
                            0.0,
                            constraints.maxHeight - widget.bottomInset - 64,
                          ),
                          right: _touchWidth + 8,
                          height: 64,
                          child: IgnorePointer(
                            child: Container(
                              alignment: Alignment.center,
                              constraints: BoxConstraints(
                                minWidth: 64,
                                maxWidth: constraints.maxWidth * 0.7,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              color: colors.primary,
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineMedium
                                    ?.copyWith(color: colors.onPrimary),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
