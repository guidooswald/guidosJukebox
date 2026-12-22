import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/ui/core/jukebox_themes.dart';
import 'package:guidos_jukebox/ui/widgets/pane_resize_handle.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Widget wrap(Widget child) {
    return MaterialApp(
      theme: JukeboxThemes.buildThemeData(JukeboxThemes.all.first),
      home: Scaffold(body: Center(child: child)),
    );
  }

  testWidgets('PaneResizeHandle (vertical) emits horizontal drag delta, dragEnd, and doubleTap',
      (tester) async {
    double totalDx = 0;
    var dragEnded = 0;
    var doubleTapped = 0;

    await tester.pumpWidget(
      wrap(
        SizedBox(
          width: 40,
          height: 200,
          child: PaneResizeHandle(
            axis: Axis.vertical,
            onDragDelta: (dx) => totalDx += dx,
            onDragEnd: () => dragEnded++,
            onDoubleTap: () => doubleTapped++,
          ),
        ),
      ),
    );

    final handle = find.byType(PaneResizeHandle);
    // Use a pointer move past kTouchSlop so subsequent drag delta is exact.
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    totalDx = 0;
    await gesture.moveBy(const Offset(35, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(totalDx, closeTo(35, 1.0));
    expect(dragEnded, 1);

    await tester.tap(handle);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(handle);
    await tester.pump(const Duration(milliseconds: 300));
    expect(doubleTapped, 1);
  });

  testWidgets('PaneResizeHandle (horizontal) emits vertical drag delta and dragEnd',
      (tester) async {
    double totalDy = 0;
    var dragEnded = 0;

    await tester.pumpWidget(
      wrap(
        SizedBox(
          width: 240,
          height: 40,
          child: PaneResizeHandle(
            axis: Axis.horizontal,
            onDragDelta: (dy) => totalDy += dy,
            onDragEnd: () => dragEnded++,
          ),
        ),
      ),
    );

    final handle = find.byType(PaneResizeHandle);
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await gesture.moveBy(const Offset(0, -20));
    await tester.pump();
    totalDy = 0;
    await gesture.moveBy(const Offset(0, -28));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(totalDy, closeTo(-28, 1.0));
    expect(dragEnded, 1);
  });
}
