import 'package:flutter_test/flutter_test.dart';
import 'package:health_app/screens/health_metrics/real_heart_rate_measure_screen.dart';

void main() {
  test('RMSSD uses chronological intervals', () {
    expect(CameraBeatTracker.rmssd([800, 900, 800, 900]), 100);
    expect(CameraBeatTracker.rmssd([800, 800, 800]), 0);
  });

  test('RMSSD is not artificially capped at 200 ms', () {
    expect(CameraBeatTracker.rmssd([700, 1000, 700]), 300);
  });

  test('Long gap reanchors and permits recovery', () {
    final tracker = CameraBeatTracker();
    tracker.registerPeak(0);
    expect(tracker.registerPeak(800), isTrue);
    expect(tracker.registerPeak(3000), isFalse);
    expect(tracker.intervals, isEmpty);
    expect(tracker.registerPeak(3800), isTrue);
    expect(tracker.intervals, [800]);
  });

  test('Duplicate peak does not shift anchor', () {
    final tracker = CameraBeatTracker();
    tracker.registerPeak(0);
    tracker.registerPeak(200);
    tracker.registerPeak(800);
    expect(tracker.intervals, [800]);
  });

  test('Outlier breaks segment then reacquires', () {
    final tracker = CameraBeatTracker();
    for (final time in [0, 800, 1600]) {
      tracker.registerPeak(time);
    }
    tracker.registerPeak(2800);
    expect(tracker.intervals, isEmpty);
    expect(tracker.registerPeak(3600), isTrue);
    expect(tracker.intervals, [800]);
  });

  test('Signal loss clears history and freshness', () {
    final tracker = CameraBeatTracker();
    tracker.registerPeak(0);
    tracker.registerPeak(800);
    expect(tracker.isFresh(1000), isTrue);
    expect(tracker.isFresh(2400), isFalse);
    tracker.reset();
    expect(tracker.isFresh(1000), isFalse);
    expect(tracker.intervals, isEmpty);
    tracker.registerPeak(3000);
    tracker.registerPeak(3900);
    expect(tracker.intervals, [900]);
  });
}
