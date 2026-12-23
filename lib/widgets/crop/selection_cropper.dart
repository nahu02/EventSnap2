import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The part of the selection a drag moves.
enum CropGrip {
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  left,
  top,
  right,
  bottom,

  /// The whole selection.
  move;

  bool get movesLeft => this == topLeft || this == bottomLeft || this == left;
  bool get movesRight =>
      this == topRight || this == bottomRight || this == right;
  bool get movesTop => this == topLeft || this == topRight || this == top;
  bool get movesBottom =>
      this == bottomLeft || this == bottomRight || this == bottom;
  bool get isCorner => (movesLeft || movesRight) && (movesTop || movesBottom);
}

/// An image with a free-form selection rectangle whose handles are easy to
/// grab: a touch anywhere *near* a corner (inside or outside the selection)
/// drags that corner, near an edge drags the edge, and elsewhere inside moves
/// the selection. While everything is selected there is nothing to move, so a
/// drag from anywhere grabs the nearest corner.
class SelectionCropper extends StatefulWidget {
  const SelectionCropper({
    super.key,
    required this.image,
    required this.selection,
  });

  final ImageProvider image;

  /// Selected part of the image as fractions (`0..1`).
  final ValueNotifier<Rect> selection;

  /// How far from a corner a touch still grabs it.
  static const double cornerReach = 72;

  /// How far inside from an edge a touch still grabs the edge.
  static const double edgeReach = 32;

  /// Smallest width/height of the selection on screen.
  static const double minSize = 48;

  /// Which part of [selection] a touch at [point] grabs, or null when it is
  /// too far away. All values are logical pixels in the same coordinates;
  /// [bounds] is the whole image.
  static CropGrip? gripAt(Offset point, Rect selection, Rect bounds) {
    final fromLeft = point.dx - selection.left;
    final fromRight = selection.right - point.dx;
    final fromTop = point.dy - selection.top;
    final fromBottom = selection.bottom - point.dy;

    CropGrip corner({required bool left, required bool top}) =>
        switch ((left, top)) {
          (true, true) => CropGrip.topLeft,
          (false, true) => CropGrip.topRight,
          (true, false) => CropGrip.bottomLeft,
          (false, false) => CropGrip.bottomRight,
        };
    final nearestCorner = corner(
      left: fromLeft < fromRight,
      top: fromTop < fromBottom,
    );
    const slack = 0.5;
    if (selection.width >= bounds.width - slack &&
        selection.height >= bounds.height - slack) {
      return nearestCorner;
    }

    // Distance to the closer vertical / horizontal side; negative = outside.
    final dx = math.min(fromLeft, fromRight);
    final dy = math.min(fromTop, fromBottom);
    if (dx < -cornerReach || dy < -cornerReach) return null;

    // In a small selection the middle third stays free for moving it.
    bool within(double distance, double reach, double extent) =>
        distance <= math.min(reach, extent / 3);
    if (within(dx, cornerReach, selection.width) &&
        within(dy, cornerReach, selection.height)) {
      return nearestCorner;
    }
    if (within(dx, edgeReach, selection.width)) {
      return fromLeft < fromRight ? CropGrip.left : CropGrip.right;
    }
    if (within(dy, edgeReach, selection.height)) {
      return fromTop < fromBottom ? CropGrip.top : CropGrip.bottom;
    }
    return CropGrip.move;
  }

  /// [start] after dragging [grip] by [delta], kept inside [bounds] and at
  /// least [minSize] large.
  static Rect drag(Rect start, CropGrip grip, Offset delta, Rect bounds) {
    if (grip == CropGrip.move) {
      return start.shift(
        Offset(
          _clamp(
            delta.dx,
            bounds.left - start.left,
            bounds.right - start.right,
          ),
          _clamp(
            delta.dy,
            bounds.top - start.top,
            bounds.bottom - start.bottom,
          ),
        ),
      );
    }
    var Rect(:left, :top, :right, :bottom) = start;
    if (grip.movesLeft) {
      left = _clamp(left + delta.dx, bounds.left, right - minSize);
    }
    if (grip.movesRight) {
      right = _clamp(right + delta.dx, left + minSize, bounds.right);
    }
    if (grip.movesTop) {
      top = _clamp(top + delta.dy, bounds.top, bottom - minSize);
    }
    if (grip.movesBottom) {
      bottom = _clamp(bottom + delta.dy, top + minSize, bounds.bottom);
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  /// `clamp` that tolerates an empty range (image smaller than [minSize]).
  static double _clamp(double value, double min, double max) =>
      min > max ? value.clamp(max, min) : value.clamp(min, max);

  @override
  State<SelectionCropper> createState() => _SelectionCropperState();
}

class _SelectionCropperState extends State<SelectionCropper> {
  ImageStream? _stream;
  late final _listener = ImageStreamListener(
    _onImage,
    onError: (error, _) {
      debugPrint('SelectionCropper: cannot load image: $error');
      if (mounted) setState(() => _failed = true);
    },
  );
  ImageInfo? _info;
  bool _failed = false;

  CropGrip? _grip;
  Rect _dragStart = Rect.zero;
  Offset _dragOrigin = Offset.zero;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(SelectionCropper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image) _resolve();
  }

  void _resolve() {
    final stream = widget.image.resolve(createLocalImageConfiguration(context));
    if (stream.key == _stream?.key) return;
    _stream?.removeListener(_listener);
    _stream = stream..addListener(_listener);
  }

  void _onImage(ImageInfo info, bool _) {
    setState(() {
      _info?.dispose();
      _info = info;
      _failed = false;
    });
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _info?.dispose();
    super.dispose();
  }

  Rect _toPixels(Rect fractions, Rect bounds) => Rect.fromLTRB(
    bounds.left + fractions.left * bounds.width,
    bounds.top + fractions.top * bounds.height,
    bounds.left + fractions.right * bounds.width,
    bounds.top + fractions.bottom * bounds.height,
  );

  Rect _toFractions(Rect pixels, Rect bounds) {
    double fraction(double value, double start, double extent) =>
        ((value - start) / extent).clamp(0.0, 1.0);
    return Rect.fromLTRB(
      fraction(pixels.left, bounds.left, bounds.width),
      fraction(pixels.top, bounds.top, bounds.height),
      fraction(pixels.right, bounds.left, bounds.width),
      fraction(pixels.bottom, bounds.top, bounds.height),
    );
  }

  void _start(Offset point, Rect bounds) {
    final selection = _toPixels(widget.selection.value, bounds);
    final grip = SelectionCropper.gripAt(point, selection, bounds);
    if (grip == null) return;
    HapticFeedback.selectionClick();
    setState(() {
      _grip = grip;
      _dragStart = selection;
      _dragOrigin = point;
    });
  }

  void _update(Offset point, Rect bounds) {
    final grip = _grip;
    if (grip == null) return;
    // Relative to where the finger went down, so the corner never jumps
    // under it.
    widget.selection.value = _toFractions(
      SelectionCropper.drag(_dragStart, grip, point - _dragOrigin, bounds),
      bounds,
    );
  }

  void _end() {
    if (_grip != null) setState(() => _grip = null);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_failed) {
      return Center(
        child: Text(
          "Couldn't load the screenshot",
          style: Theme.of(context).textTheme.bodyLarge,
        ),
      );
    }
    final image = _info?.image;
    if (image == null) {
      return const Center(child: CircularProgressIndicator());
    }
    // Keep the handles out of the zones where Android's back gesture starts.
    final gestures = MediaQuery.systemGestureInsetsOf(context);
    final margin = EdgeInsets.fromLTRB(
      math.max(24, gestures.left + 8),
      16,
      math.max(24, gestures.right + 8),
      16,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final area = margin.deflateRect(Offset.zero & constraints.biggest);
        final fitted = applyBoxFit(
          BoxFit.contain,
          Size(image.width.toDouble(), image.height.toDouble()),
          area.size,
        ).destination;
        final bounds = Alignment.center.inscribe(fitted, area);
        return Semantics(
          label: 'Screenshot. Drag the corners to choose what to use.',
          image: true,
          // The detector covers the margins too: handles can be grabbed from
          // outside the image.
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // Report the position of the first touch, not the one after the
            // drag slop (which has already left the corner).
            dragStartBehavior: DragStartBehavior.down,
            onPanStart: (d) => _start(d.localPosition, bounds),
            onPanUpdate: (d) => _update(d.localPosition, bounds),
            onPanEnd: (_) => _end(),
            onPanCancel: _end,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fromRect(
                  rect: bounds,
                  child: RawImage(
                    image: image,
                    fit: BoxFit.fill,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
                ValueListenableBuilder(
                  valueListenable: widget.selection,
                  builder: (context, selection, _) => CustomPaint(
                    painter: _SelectionPainter(
                      bounds: bounds,
                      selection: _toPixels(selection, bounds),
                      grip: _grip,
                      color: cs.primary,
                      scrim: cs.scrim.withValues(alpha: 0.6),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SelectionPainter extends CustomPainter {
  _SelectionPainter({
    required this.bounds,
    required this.selection,
    required this.grip,
    required this.color,
    required this.scrim,
  });

  final Rect bounds;
  final Rect selection;
  final CropGrip? grip;
  final Color color;
  final Color scrim;

  /// Outline of the handles: visible on any screenshot.
  static const _halo = Color(0xFFFFFFFF);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(bounds)
        ..addRect(selection),
      Paint()..color = scrim,
    );

    final line = Paint()
      ..color = _halo
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawRect(selection, line);
    if (grip != null) {
      final thirds = Paint()
        ..color = _halo.withValues(alpha: 0.5)
        ..strokeWidth = 1;
      for (final t in const [1 / 3, 2 / 3]) {
        final x = selection.left + selection.width * t;
        final y = selection.top + selection.height * t;
        canvas
          ..drawLine(
            Offset(x, selection.top),
            Offset(x, selection.bottom),
            thirds,
          )
          ..drawLine(
            Offset(selection.left, y),
            Offset(selection.right, y),
            thirds,
          );
      }
    }

    final length = math.min(28.0, selection.shortestSide / 3);
    void handle(Path path, {required bool active}) {
      Paint stroke(Color color, double width) => Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final width = active ? 9.0 : 6.0;
      canvas
        ..drawPath(path, stroke(_halo, width + 4))
        ..drawPath(path, stroke(color, width));
    }

    void corner(Offset at, double dx, double dy, CropGrip type) => handle(
      Path()
        ..moveTo(at.dx + dx * length, at.dy)
        ..lineTo(at.dx, at.dy)
        ..lineTo(at.dx, at.dy + dy * length),
      active: grip == type,
    );
    corner(selection.topLeft, 1, 1, CropGrip.topLeft);
    corner(selection.topRight, -1, 1, CropGrip.topRight);
    corner(selection.bottomLeft, 1, -1, CropGrip.bottomLeft);
    corner(selection.bottomRight, -1, -1, CropGrip.bottomRight);
  }

  @override
  bool shouldRepaint(_SelectionPainter old) =>
      old.bounds != bounds ||
      old.selection != selection ||
      old.grip != grip ||
      old.color != color ||
      old.scrim != scrim;
}
