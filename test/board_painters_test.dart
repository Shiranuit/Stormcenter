import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stormcenter/ui/board/board_canvas.dart';
import 'package:stormcenter/ui/board/board_painters.dart';

void main() {
  const view = Rect.fromLTWH(-40, -40, 2000, 2000);

  test('dashes run on across bends, the pattern unbroken', () {
    final points = <Offset>[];
    // 15 + 15 long, dash 8, gap 6: dashes at 0-8, 14-22, 28-30.
    dashRoute(points, const [Offset(0, 0), Offset(15, 0), Offset(15, 15)], 8, 6, view);
    final dashes = [for (var i = 0; i < points.length; i += 2) (points[i], points[i + 1])];
    expect(dashes.first, (const Offset(0, 0), const Offset(8, 0)));
    // The second dash starts on the first stretch and ends on the second.
    expect(dashes[1], (const Offset(14, 0), const Offset(15, 0)));
    expect(dashes[2].$1, const Offset(15, 0));
    expect(dashes[2].$2.dy, closeTo(7, 1e-9));
    expect(dashes.last.$1.dy, closeTo(13, 1e-9));
    expect(dashes.last.$2, const Offset(15, 15));
  });

  test('any route ends, with as much dash as the pattern says', () {
    // Rounding once stalled the old loop on ordinary routes: it kept adding
    // the same dash until memory ran out.
    final r = math.Random(7);
    for (var i = 0; i < 20000; i++) {
      final zoom = 0.1 + r.nextDouble() * 3;
      final dash = 8 * zoom.clamp(0.5, 1.5), gap = 6 * zoom.clamp(0.5, 1.5);
      var at = Offset(r.nextDouble() * 400, r.nextDouble() * 400);
      final route = [at];
      var total = 0.0;
      for (var k = 0; k < 30; k++) {
        final step = Offset(r.nextDouble() * 50 - 25, r.nextDouble() * 50 - 25);
        total += step.distance;
        route.add(at += step);
      }
      final points = <Offset>[];
      // All of it on screen, so none is clipped away.
      dashRoute(points, route, dash, gap, const Rect.fromLTWH(-5000, -5000, 10000, 10000));
      var drawn = 0.0;
      for (var k = 0; k < points.length; k += 2) {
        drawn += (points[k + 1] - points[k]).distance;
      }
      // Full cycles give dash/cycle of the length; the last one at most a dash more.
      final cycle = dash + gap;
      expect(drawn, lessThanOrEqualTo((total / cycle).floor() * dash + dash + 1e-6));
      expect(drawn, greaterThanOrEqualTo((total / cycle).floor() * dash - 1e-6));
    }
  });

  test('a route far off screen, or broken, draws nothing', () {
    final points = <Offset>[];
    dashRoute(points, const [Offset(5000, 5000), Offset(9000, 5000)], 8, 6, view);
    dashRoute(points, const [Offset(0, 0), Offset(double.infinity, 0)], 8, 6, view);
    dashRoute(points, const [Offset(0, 0), Offset(double.nan, 0)], 8, 6, view);
    dashRoute(points, const [Offset(0, 0), Offset(100, 0)], 0, 6, view);
    expect(points, isEmpty);
  });

  test('a box resizes from each corner, the opposite one staying', () {
    const box = Rect.fromLTWH(100, 100, 200, 100);
    expect(resizedBox(box, 2, const Offset(50, 20)), const Rect.fromLTWH(100, 100, 250, 120));
    expect(resizedBox(box, 0, const Offset(-50, -20)), const Rect.fromLTWH(50, 80, 250, 120));
    expect(resizedBox(box, 1, const Offset(30, -10)), const Rect.fromLTWH(100, 90, 230, 110));
    expect(resizedBox(box, 3, const Offset(-30, 10)), const Rect.fromLTWH(70, 100, 230, 110));
    // Never smaller than the minimum, still anchored at the opposite corner.
    expect(resizedBox(box, 0, const Offset(500, 500)), const Rect.fromLTWH(260, 170, 40, 30));
    // Keeping the ratio follows the larger change.
    expect(resizedBox(box, 2, const Offset(200, 0), keepRatio: true), const Rect.fromLTWH(100, 100, 400, 200));
  });
}
