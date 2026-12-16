import 'package:flutter_test/flutter_test.dart';
import 'package:health_app/screens/health_metrics/heart_rate_measure_screen.dart';

void main() {
  test('Demo result carries explicit simulated source', () {
    final result = HeartRateMeasurement(bpm: 72, isCamera: false,
        recordedAt: DateTime(2026, 12, 16));
    expect(result.sourceNote, startsWith('[DEMO]'));
    expect(result.sourceLabel, contains('Mô phỏng'));
    expect(result.sourceNote, contains('không phải nhịp tim đo từ cơ thể'));
  });

  test('Camera result carries camera source and capture time', () {
    final time = DateTime(2026, 12, 16, 20);
    final result = HeartRateMeasurement(bpm: 75, isCamera: true,
        recordedAt: time);
    expect(result.sourceNote, startsWith('[CAMERA]'));
    expect(result.sourceNote, isNot(contains('[DEMO]')));
    expect(result.recordedAt, time);
    expect(result.bpm, 75);
  });
}
