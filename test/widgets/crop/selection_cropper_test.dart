import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:event_snap_2/widgets/crop/selection_cropper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _bounds = Rect.fromLTRB(40, 20, 340, 620);
const _full = Rect.fromLTRB(0, 0, 1, 1);

void main() {
  group('gripAt', () {
    CropGrip? grip(Offset point, [Rect selection = _bounds]) =>
        SelectionCropper.gripAt(point, selection, _bounds);

    test('with everything selected any touch grabs the nearest corner', () {
      expect(grip(const Offset(41, 21)), CropGrip.topLeft);
      expect(grip(const Offset(120, 110)), CropGrip.topLeft);
      expect(grip(const Offset(300, 90)), CropGrip.topRight);
      expect(grip(const Offset(60, 500)), CropGrip.bottomLeft);
      expect(grip(const Offset(200, 330)), CropGrip.bottomRight);
      // Outside the image, too.
      expect(grip(const Offset(5, 5)), CropGrip.topLeft);
    });

    const selection = Rect.fromLTRB(100, 100, 320, 500);

    test('near a corner, inside or outside, grabs the corner', () {
      for (final offset in const [
        Offset(0, 0),
        Offset(60, 60),
        Offset(-60, -60),
        Offset(60, -40),
        Offset(-40, 60),
      ]) {
        expect(
          grip(selection.topLeft + offset, selection),
          CropGrip.topLeft,
          reason: '$offset',
        );
      }
      expect(grip(const Offset(270, 440), selection), CropGrip.bottomRight);
      expect(grip(const Offset(380, 80), selection), CropGrip.topRight);
      expect(grip(const Offset(150, 550), selection), CropGrip.bottomLeft);
    });

    test('edges, inside and far away', () {
      expect(grip(const Offset(110, 300), selection), CropGrip.left);
      expect(grip(const Offset(340, 300), selection), CropGrip.right);
      expect(grip(const Offset(210, 90), selection), CropGrip.top);
      expect(grip(const Offset(210, 490), selection), CropGrip.bottom);
      expect(grip(const Offset(210, 300), selection), CropGrip.move);
      expect(grip(const Offset(210, 600), selection), isNull);
    });

    test('the middle of a small selection still moves it', () {
      const small = Rect.fromLTRB(150, 150, 210, 210);
      expect(grip(small.center, small), CropGrip.move);
      expect(grip(const Offset(155, 155), small), CropGrip.topLeft);
      expect(grip(const Offset(120, 120), small), CropGrip.topLeft);
    });
  });

  group('drag', () {
    const start = Rect.fromLTRB(100, 100, 300, 400);

    test('a corner moves both of its sides', () {
      expect(
        SelectionCropper.drag(
          start,
          CropGrip.topLeft,
          const Offset(10, 20),
          _bounds,
        ),
        const Rect.fromLTRB(110, 120, 300, 400),
      );
    });

    test('stays inside the image and above the minimum size', () {
      expect(
        SelectionCropper.drag(
          start,
          CropGrip.bottomRight,
          const Offset(999, 999),
          _bounds,
        ),
        const Rect.fromLTRB(100, 100, 340, 620),
      );
      expect(
        SelectionCropper.drag(
          start,
          CropGrip.bottomRight,
          const Offset(-999, -999),
          _bounds,
        ),
        const Rect.fromLTRB(100, 100, 148, 148),
      );
      expect(
        SelectionCropper.drag(
          start,
          CropGrip.move,
          const Offset(-999, 999),
          _bounds,
        ),
        const Rect.fromLTRB(40, 320, 240, 620),
      );
    });
  });

  testWidgets('dragging from well inside the corner moves the corner by '
      'exactly the distance of the finger', (tester) async {
    tester.view.physicalSize = const Size(412, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final png = await tester.runAsync(() => _png(100, 200));
    final selection = ValueNotifier(_full);
    addTearDown(selection.dispose);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SelectionCropper(
              image: MemoryImage(png!),
              selection: selection,
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();

    final image = tester.getRect(find.byType(RawImage));
    expect(image.width / image.height, moreOrLessEquals(0.5));

    await tester.dragFrom(
      image.topLeft + const Offset(70, 70),
      Offset(image.width * 0.2, image.height * 0.1),
    );
    await tester.pump();
    expect(selection.value.left, moreOrLessEquals(0.2, epsilon: 1e-6));
    expect(selection.value.top, moreOrLessEquals(0.1, epsilon: 1e-6));
    expect(selection.value.bottomRight, const Offset(1, 1));
  });
}

Future<Uint8List> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(const Color(0xFF336699), BlendMode.src);
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}
