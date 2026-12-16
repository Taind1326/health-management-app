import 'package:flutter_test/flutter_test.dart';
import 'package:health_app/controllers/health_metric_controller.dart';
import 'package:health_app/models/health_metric.dart';
import 'package:health_app/models/health_profile.dart';
import 'package:health_app/repositories/health_metric_repository.dart';
import 'package:health_app/services/auth_service.dart';

class MemoryMetrics extends HealthMetricRepository {
  MemoryMetrics() : super.forTesting(() async => throw StateError('unused'));
  final rows = <HealthMetric>[];
  int nextId = 1;

  @override
  Future<List<HealthMetric>> fetchAllByUser(int userId) async =>
      rows.where((m) => m.userId == userId).toList();

  @override
  HealthMetric? getLatestForUser(int userId, String type) {
    final list = rows.where((m) => m.userId == userId && m.metricType == type)
        .toList()..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    return list.isEmpty ? null : list.first;
  }

  @override
  Future<HealthMetric> insertMetric(HealthMetric metric) async {
    final saved = metric.copyWith(id: nextId++);
    rows.add(saved);
    return saved;
  }

  @override
  Future<HealthMetric> updateMetric(HealthMetric metric) async {
    final index = rows.indexWhere((m) => m.id == metric.id &&
        m.userId == metric.userId);
    if (index < 0) throw StateError('Missing row');
    rows[index] = metric;
    return metric;
  }

  @override
  Future<bool> deleteMetric(int id, {int? userId}) async {
    final before = rows.length;
    rows.removeWhere((m) => m.id == id && m.userId == userId);
    return rows.length < before;
  }
}

void main() {
  final auth = AuthService();
  late MemoryMetrics repo;
  late HealthMetricController controller;
  final now = DateTime.now().subtract(const Duration(minutes: 1));

  Future<HealthMetric> add(String type, double value, int daysAgo,
      {int userId = 1}) => controller.addMetric(
    metricType: type, value: value, userId: userId,
    recordedAt: now.subtract(Duration(days: daysAgo)),
  );

  setUp(() async {
    auth.resetForTesting();
    expect(await auth.login('user01', '123456'), isNotNull);
    repo = MemoryMetrics();
    controller = HealthMetricController.forTesting(repo);
  });

  tearDown(() {
    repo.dispose();
    controller.dispose();
  });

  test('Older weight cannot overwrite current weight or BMI', () async {
    await add('weight', 70, 0);
    await add('weight', 60, 5);
    expect(auth.getProfile(1).weight, 70);
    expect(auth.getProfile(1).bmi, AuthService.calculateBmi(170, 70));
  });

  test('Deleting latest weight restores previous weight and recalculates BMI', () async {
    await add('weight', 60, 5);
    final latest = await add('weight', 70, 0);
    await controller.deleteMetric(latest.id!);
    expect(auth.getProfile(1).weight, 60);
    expect(auth.getProfile(1).bmi, AuthService.calculateBmi(170, 60));
  });

  test('Deleting only weight clears synced weight and calculated BMI', () async {
    final latest = await add('weight', 70, 0);
    await controller.deleteMetric(latest.id!);
    expect(auth.getProfile(1).weight, 0);
    expect(auth.getProfile(1).bmi, 0);
  });

  test('Changing weight record type removes stale profile weight', () async {
    final saved = await add('weight', 70, 0);
    await controller.updateMetric(existing: saved, metricType: 'heart_rate',
      value: 75, recordedAt: saved.recordedAt);
    expect(auth.getProfile(1).weight, 0);
    expect(auth.getProfile(1).bmi, 0);
  });

  test('Newer manual BMI wins; deletion restores calculated BMI', () async {
    await add('weight', 70, 5);
    final bmi = await add('bmi', 25, 0);
    expect(auth.getProfile(1).bmi, 25);
    await controller.deleteMetric(bmi.id!);
    expect(auth.getProfile(1).bmi, AuthService.calculateBmi(170, 70));
  });

  test('Weight saves without height; BMI suggestion does not invent height', () async {
    await auth.updateProfile(HealthProfile(id: 1, userId: 1,
      fullName: 'Test', age: 20, gender: 'Nam', height: 0, weight: 0, bmi: 0));
    await add('weight', 70, 0);
    expect(auth.getProfile(1).weight, 70);
    expect(auth.getProfile(1).bmi, 0);
    expect(controller.suggestBmi().heightCm, isNull);
    expect(controller.suggestBmi().bmi, isNull);
  });

  test('Another account cannot change current profile', () async {
    await add('weight', 90, 0, userId: 2);
    expect(auth.getProfile(1).weight, 65);
  });
}
