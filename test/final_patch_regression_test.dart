import 'package:flutter_test/flutter_test.dart';
import 'package:health_app/controllers/health_metric_controller.dart';
import 'package:health_app/models/health_metric.dart';
import 'package:health_app/repositories/health_metric_repository.dart';
import 'package:health_app/services/auth_service.dart';

class SyncReadFailure extends HealthMetricRepository {
  SyncReadFailure() : super.forTesting(() async => throw StateError('unused'));
  final saved = <HealthMetric>[];
  @override
  Future<HealthMetric> insertMetric(HealthMetric metric) async {
    final row = metric.copyWith(id: saved.length + 1);
    saved.add(row);
    return row;
  }
  @override
  Future<List<HealthMetric>> fetchAllByUser(int userId) async =>
      throw StateError('profile sync read failed');
}

void main() {
  final time = DateTime(2026, 1, 1);
  HealthMetric measured(String source) => HealthMetric(id: 1, userId: 1,
    metricType: 'heart_rate', value: 75, unit: 'bpm', note: '$source source | morning',
    recordedAt: time, createdAt: time, updatedAt: time);

  test('Editing old CAMERA or DEMO BPM removes the original source claim', () {
    for (final tag in ['[CAMERA]', '[DEMO]']) {
      final row = measured(tag);
      final note = HealthMetricController.noteAfterManualEdit(existing: row,
        metricType: 'heart_rate', value: 90, recordedAt: time,
        requestedNote: row.note);
      expect(note, startsWith('[MANUAL]'));
      expect(note, contains('morning'));
      expect(note, isNot(contains(tag)));
    }
  });

  test('Editing only note preserves source; time or type edits invalidate it', () {
    final row = measured('[CAMERA]');
    expect(HealthMetricController.noteAfterManualEdit(existing: row,
      metricType: 'heart_rate', value: 75, recordedAt: time,
      requestedNote: row.note), row.note);
    expect(HealthMetricController.noteAfterManualEdit(existing: row,
      metricType: 'heart_rate', value: 75,
      recordedAt: time.add(const Duration(minutes: 1)), requestedNote: row.note),
      startsWith('[MANUAL]'));
    expect(HealthMetricController.noteAfterManualEdit(existing: row,
      metricType: 'weight', value: 75, recordedAt: time, requestedNote: row.note),
      startsWith('[MANUAL]'));
  });

  test('Fresh camera replacement keeps its measured source', () {
    final row = measured('[DEMO]');
    expect(HealthMetricController.noteAfterManualEdit(existing: row,
      metricType: 'heart_rate', value: 80, recordedAt: time,
      requestedNote: '[CAMERA] new capture', measuredReplacement: true),
      '[CAMERA] new capture');
  });

  test('Sync failure keeps saved metric and exposes warning without retry', () async {
    final auth = AuthService();
    auth.resetForTesting();
    await auth.login('user01', '123456');
    final repo = SyncReadFailure();
    final controller = HealthMetricController.forTesting(repo);
    addTearDown(() { controller.dispose(); repo.dispose(); });
    final saved = await controller.addMetric(metricType: 'weight', value: 70,
      recordedAt: time, userId: 1);
    expect(saved.id, 1);
    expect(repo.saved.length, 1);
    expect(controller.errorMessage, contains('chưa đồng bộ được hồ sơ'));
    expect(auth.getProfile(1).weight, 65);
  });
}
