import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import 'package:moneyfy/design_system/spec.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The range strip also supports devices without a pinch gesture.
class HistoryGestures extends StatefulWidget {
  const HistoryGestures({
    super.key,
    required this.label,
    required this.hasPoints,
    required this.onZoom,
    required this.onPan,
    required this.onReset,
    required this.child,
  });

  final String label;
  final bool hasPoints;
  final ValueChanged<double> onZoom;
  final ValueChanged<double> onPan;
  final VoidCallback onReset;
  final Widget child;

  @override
  State<HistoryGestures> createState() => _HistoryGesturesState();
}

class _HistoryGesturesState extends State<HistoryGestures> {
  final _touches = <int, Offset>{};
  double _trackpadScale = 1;
  bool _pinching = false;

  static const _hintKey = 'history.zoomHintSeen';
  bool _checkedHint = false;
  bool _showHint = false;
  bool _active = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _active = TickerMode.valuesOf(context).enabled;
    if (!_active) _showHint = false;
    _checkHint();
  }

  @override
  void didUpdateWidget(HistoryGestures oldWidget) {
    super.didUpdateWidget(oldWidget);
    _checkHint();
  }

  Future<void> _checkHint() async {
    if (_checkedHint || !_active || !widget.hasPoints) return;
    _checkedHint = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      if (!_active || !widget.hasPoints) {
        _checkedHint = false;
        return;
      }
      if (prefs.getBool(_hintKey) == true) return;
      setState(() => _showHint = true);
      await prefs.setBool(_hintKey, true);
    } catch (_) {
      // A preference store failure must not block chart interaction.
    }
  }

  void _zoom(double factor) {
    if (_showHint) setState(() => _showHint = false);
    widget.onZoom(factor);
  }

  void _move(PointerMoveEvent event) {
    if (!_touches.containsKey(event.pointer)) return;
    final old = _touches[event.pointer]!;
    _touches[event.pointer] = event.position;
    if (_touches.length != 2) return;
    final other = _touches.entries
        .firstWhere((e) => e.key != event.pointer)
        .value;
    final before = (other - old).distance;
    final after = (other - event.position).distance;
    if (before > 4 && after > 4) _zoom(after / before);
  }

  void _end(PointerEvent event) {
    _touches.remove(event.pointer);
    if (_touches.isEmpty) _pinching = false;
  }

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.max(1.0, constraints.maxWidth);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              label: '차트 기간 ${widget.label}',
              hint: '두 번 탭하면 최근 3개월로 돌아갑니다',
              onIncrease: () => _zoom(0.5),
              onDecrease: () => _zoom(2),
              onTap: widget.onReset,
              excludeSemantics: true,
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeLeftRight,
                child: GestureDetector(
                  dragStartBehavior: DragStartBehavior.down,
                  behavior: HitTestBehavior.opaque,
                  onDoubleTap: widget.onReset,
                  onHorizontalDragUpdate: (details) =>
                      _zoom(math.exp(5 * details.delta.dx / width)),
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: spacing.sm),
                    child: Row(
                      children: [
                        Icon(
                          Icons.swap_horiz_rounded,
                          size: 18,
                          color: context.colors.neutralTextMuted,
                        ),
                        SizedBox(width: spacing.xs),
                        Text(widget.label, style: context.typography.meta),
                        if (_showHint && widget.hasPoints) ...[
                          SizedBox(width: spacing.sm),
                          Expanded(
                            child: Text(
                              '좌우로 밀어 확대·축소',
                              textAlign: TextAlign.end,
                              style: context.typography.caption.copyWith(
                                color: context.colors.neutralTextMuted,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(height: spacing.sm),
            // Observe pinch separately so a normal vertical swipe still scrolls
            // the detail page. Horizontal drag competes only on its own axis.
            Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (event) {
                _touches[event.pointer] = event.position;
                if (_touches.length > 1) _pinching = true;
              },
              onPointerMove: _move,
              onPointerUp: _end,
              onPointerCancel: _end,
              onPointerPanZoomStart: (_) => _trackpadScale = 1,
              onPointerPanZoomUpdate: (event) {
                if (event.scale > 0 && event.scale != _trackpadScale) {
                  _zoom(event.scale / _trackpadScale);
                  _trackpadScale = event.scale;
                }
              },
              onPointerPanZoomEnd: (_) => _trackpadScale = 1,
              child: GestureDetector(
                dragStartBehavior: DragStartBehavior.down,
                excludeFromSemantics: true,
                behavior: HitTestBehavior.opaque,
                onHorizontalDragUpdate: (details) {
                  if (!_pinching && _trackpadScale == 1) {
                    widget.onPan(details.delta.dx / width);
                  }
                },
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: VisualSpec.chart.minPlotHeight,
                  ),
                  child: widget.child,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
