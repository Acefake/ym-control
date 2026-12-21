import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/device.dart';
import '../models/protocol.dart';
import '../services/remote_session.dart';

class RemoteCanvas extends StatefulWidget {
  final RemoteSessionController session;
  final TouchInputMode touchMode;

  const RemoteCanvas({
    super.key,
    required this.session,
    required this.touchMode,
  });

  @override
  State<RemoteCanvas> createState() => _RemoteCanvasState();
}

class _RemoteCanvasState extends State<RemoteCanvas> {
  final FocusNode _focusNode = FocusNode();
  Offset? _lastTrackpadPos;
  int _lastMoveSentUs = 0;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  Rect _computeImageRect(Size boxSize, Size imageSize) {
    if (imageSize.width <= 0 || imageSize.height <= 0) {
      return Offset.zero & boxSize;
    }
    final fitted = applyBoxFit(BoxFit.contain, imageSize, boxSize);
    final dstSize = fitted.destination;
    final dx = (boxSize.width - dstSize.width) / 2;
    final dy = (boxSize.height - dstSize.height) / 2;
    return Rect.fromLTWH(dx, dy, dstSize.width, dstSize.height);
  }

  Offset _normalizePosition(Offset localPos, Rect imageRect) {
    final nx = ((localPos.dx - imageRect.left) / imageRect.width).clamp(0.0, 1.0);
    final ny = ((localPos.dy - imageRect.top) / imageRect.height).clamp(0.0, 1.0);
    return Offset(nx, ny);
  }

  String _mapButton(int buttons) {
    if ((buttons & kSecondaryMouseButton) != 0) return 'right';
    if ((buttons & kMiddleMouseButton) != 0) return 'middle';
    return 'left';
  }

  void _sendMoveThrottled(double nx, double ny) {
    final now = DateTime.now().microsecondsSinceEpoch;
    if (now - _lastMoveSentUs < 12000) return; // ~80Hz pointer move cap
    _lastMoveSentUs = now;
    widget.session.sendInput(InputEvents.mouseMove(nx, ny));
  }

  String? _mapKeyName(KeyEvent event) {
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      return 'Enter';
    }
    if (k == LogicalKeyboardKey.backspace) return 'Backspace';
    if (k == LogicalKeyboardKey.tab) return 'Tab';
    if (k == LogicalKeyboardKey.escape) return 'Escape';
    if (k == LogicalKeyboardKey.controlLeft ||
        k == LogicalKeyboardKey.controlRight) {
      return 'Control';
    }
    if (k == LogicalKeyboardKey.altLeft || k == LogicalKeyboardKey.altRight) {
      return 'Alt';
    }
    if (k == LogicalKeyboardKey.shiftLeft ||
        k == LogicalKeyboardKey.shiftRight) {
      return 'Shift';
    }
    if (k == LogicalKeyboardKey.metaLeft || k == LogicalKeyboardKey.metaRight) {
      return 'Meta';
    }
    if (k == LogicalKeyboardKey.arrowUp) return 'ArrowUp';
    if (k == LogicalKeyboardKey.arrowDown) return 'ArrowDown';
    if (k == LogicalKeyboardKey.arrowLeft) return 'ArrowLeft';
    if (k == LogicalKeyboardKey.arrowRight) return 'ArrowRight';
    if (k == LogicalKeyboardKey.space) return 'Space';
    if (k == LogicalKeyboardKey.delete) return 'Delete';
    if (k == LogicalKeyboardKey.home) return 'Home';
    if (k == LogicalKeyboardKey.end) return 'End';
    if (k == LogicalKeyboardKey.pageUp) return 'PageUp';
    if (k == LogicalKeyboardKey.pageDown) return 'PageDown';
    if (k == LogicalKeyboardKey.f1) return 'F1';
    if (k == LogicalKeyboardKey.f2) return 'F2';
    if (k == LogicalKeyboardKey.f3) return 'F3';
    if (k == LogicalKeyboardKey.f4) return 'F4';
    if (k == LogicalKeyboardKey.f5) return 'F5';
    if (k == LogicalKeyboardKey.f6) return 'F6';
    if (k == LogicalKeyboardKey.f7) return 'F7';
    if (k == LogicalKeyboardKey.f8) return 'F8';
    if (k == LogicalKeyboardKey.f9) return 'F9';
    if (k == LogicalKeyboardKey.f10) return 'F10';
    if (k == LogicalKeyboardKey.f11) return 'F11';
    if (k == LogicalKeyboardKey.f12) return 'F12';

    final ch = event.character;
    if (ch != null && ch.isNotEmpty) return ch;
    final label = k.keyLabel;
    if (label.length == 1) return label;
    return null;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final keyName = _mapKeyName(event);
    if (keyName == null) return KeyEventResult.ignored;

    if (event is KeyDownEvent) {
      widget.session.sendInput(InputEvents.key(keyName, true));
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) {
      widget.session.sendInput(InputEvents.key(keyName, false));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final frame = widget.session.currentFrame;
    if (frame == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              widget.session.statusMessage,
              style: const TextStyle(color: Colors.white70),
            ),
          ],
        ),
      );
    }

    final imgSize = Size(frame.width.toDouble(), frame.height.toDouble());

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final boxSize = Size(constraints.maxWidth, constraints.maxHeight);
          final imageRect = _computeImageRect(boxSize, imgSize);

          return InteractiveViewer(
            minScale: 1.0,
            maxScale: 4.0,
            panEnabled: false,
            scaleEnabled: true,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerHover: (ev) {
                if (widget.touchMode == TouchInputMode.directTouch) {
                  final n = _normalizePosition(ev.localPosition, imageRect);
                  _sendMoveThrottled(n.dx, n.dy);
                }
              },
              onPointerDown: (ev) {
                _focusNode.requestFocus();
                if (widget.touchMode == TouchInputMode.trackpad &&
                    ev.kind == PointerDeviceKind.touch) {
                  _lastTrackpadPos = ev.localPosition;
                  return;
                }
                final n = _normalizePosition(ev.localPosition, imageRect);
                widget.session.sendInput(InputEvents.mouseMove(n.dx, n.dy));
                widget.session.sendInput(
                  InputEvents.mouseButton(_mapButton(ev.buttons), true),
                );
              },
              onPointerMove: (ev) {
                if (widget.touchMode == TouchInputMode.trackpad &&
                    ev.kind == PointerDeviceKind.touch) {
                  final prev = _lastTrackpadPos;
                  _lastTrackpadPos = ev.localPosition;
                  if (prev != null) {
                    final delta = (ev.localPosition - prev) * 1.6;
                    widget.session.sendInput(
                      InputEvents.mouseMoveRelative(delta.dx, delta.dy),
                    );
                  }
                  return;
                }
                final n = _normalizePosition(ev.localPosition, imageRect);
                _sendMoveThrottled(n.dx, n.dy);
              },
              onPointerUp: (ev) {
                if (widget.touchMode == TouchInputMode.trackpad &&
                    ev.kind == PointerDeviceKind.touch) {
                  _lastTrackpadPos = null;
                  return;
                }
                widget.session.sendInput(
                  InputEvents.mouseButton('left', false),
                );
              },
              onPointerSignal: (signal) {
                if (signal is PointerScrollEvent) {
                  widget.session.sendInput(
                    InputEvents.mouseScroll(
                      signal.scrollDelta.dx / 60.0,
                      signal.scrollDelta.dy / 60.0,
                    ),
                  );
                }
              },
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () {
                  if (widget.touchMode == TouchInputMode.trackpad) {
                    widget.session.sendInput(InputEvents.mouseButton('left', true));
                    widget.session.sendInput(InputEvents.mouseButton('left', false));
                  }
                },
                onLongPress: () {
                  widget.session.sendInput(InputEvents.mouseButton('right', true));
                  widget.session.sendInput(InputEvents.mouseButton('right', false));
                },
                child: SizedBox.expand(
                  child: RawImage(
                    image: frame,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.low,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
