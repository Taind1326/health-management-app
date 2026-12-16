import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:health_app/models/health_metric.dart';
import 'package:health_app/repositories/health_metric_repository.dart';
import 'package:health_app/utils/database_helper.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Database db;
  late HealthMetricRepository repo;

  HealthMetric metric({int userId = 1}) {
    final now = DateTime.now();

    return HealthMetric(
      userId: userId,
      metricType: 'heart_rate',
      value: 75,
      unit: 'bpm',
      recordedAt: now,
      createdAt: now,
      updatedAt: now,
    );
  }

  setUp(() async {
    final path = p.join(
      await getDatabasesPath(),
      'metric_persistence_${DateTime.now().microsecondsSinceEpoch}.db',
    );

    final helper = DatabaseHelper.forTesting(path);
    HealthMetricRepository? createdRepo;

    // Đăng ký dọn dẹp trước khi mở database.
    // Vẫn chạy được nếu quá trình chuẩn bị test thất bại.
    addTearDown(() async {
      try {
        createdRepo?.dispose();
      } finally {
        try {
          await helper.close();
        } finally {
          await deleteDatabase(path);
        }
      }
    });

    db = await helper.database;

    await db.insert('users', {
      'id': 1,
      'username': 'metric_test',
      'password_hash': 'test',
      'password_salt': 'test',
      'email': 'metric_test@example.com',
    });

    final repository = HealthMetricRepository.forTesting(() async => db);
    createdRepo = repository;
    repo = repository;
  });

  testWidgets('Empty account stays empty, including user 1', (_) async {
    expect(await repo.fetchAllByUser(1), isEmpty);
    expect(await db.query('health_metrics'), isEmpty);
    expect(repo.getAllForUser(1), isEmpty);
  });

  testWidgets(
    'Save survives repository recreation; deletion stays deleted',
    (_) async {
      final saved = await repo.insertMetric(metric());
      final reopened = HealthMetricRepository.forTesting(() async => db);

      try {
        expect((await reopened.fetchAllByUser(1)).single.id, saved.id);

        expect(
          await reopened.deleteMetric(saved.id!, userId: 1),
          isTrue,
        );

        expect(await repo.fetchAllByUser(1), isEmpty);
        expect(repo.getAllForUser(1), isEmpty);
        expect(await reopened.fetchAllByUser(1), isEmpty);
      } finally {
        reopened.dispose();
      }
    },
  );

  testWidgets(
    'Failed insert does not fabricate success or cache entry',
    (_) async {
      await expectLater(
        repo.insertMetric(metric(userId: 999)),
        throwsA(isA<DatabaseException>()),
      );

      expect(repo.getAllForUser(999), isEmpty);
      expect(await db.query('health_metrics'), isEmpty);
    },
  );

  testWidgets('Failed update and delete leave cache unchanged', (_) async {
    final saved = await repo.insertMetric(metric());

    await db.execute(
      '''
      CREATE TRIGGER block_metric_update
      BEFORE UPDATE ON health_metrics
      BEGIN
        SELECT RAISE(ABORT, 'test update failure');
      END
      ''',
    );

    await expectLater(
      repo.updateMetric(saved.copyWith(value: 90)),
      throwsA(isA<DatabaseException>()),
    );

    expect(repo.getAllForUser(1).single.value, 75);

    await db.execute(
      '''
      CREATE TRIGGER block_metric_delete
      BEFORE DELETE ON health_metrics
      BEGIN
        SELECT RAISE(ABORT, 'test delete failure');
      END
      ''',
    );

    await expectLater(
      repo.deleteMetric(saved.id!, userId: 1),
      throwsA(isA<DatabaseException>()),
    );

    expect(repo.getAllForUser(1).single.id, saved.id);
    expect((await db.query('health_metrics')).length, 1);
  });

  testWidgets(
    'Missing or foreign record cannot be updated or deleted',
    (_) async {
      final saved = await repo.insertMetric(metric());

      await expectLater(
        repo.updateMetric(saved.copyWith(userId: 2)),
        throwsStateError,
      );

      await expectLater(
        repo.deleteMetric(saved.id!, userId: 2),
        throwsStateError,
      );

      expect(repo.getAllForUser(1).single.id, saved.id);
    },
  );

  testWidgets(
    'Delete succeeds even when cache has not loaded the row',
    (_) async {
      final saved = await repo.insertMetric(metric());
      final emptyCache = HealthMetricRepository.forTesting(() async => db);

      try {
        expect(
          await emptyCache.deleteMetric(saved.id!, userId: 1),
          isTrue,
        );

        expect(await db.query('health_metrics'), isEmpty);
      } finally {
        emptyCache.dispose();
      }
    },
  );

  testWidgets(
    'Read failures propagate instead of returning old cache',
    (_) async {
      await repo.insertMetric(metric());
      await db.execute('DROP TABLE health_metrics');

      await expectLater(
        repo.fetchAllByUser(1),
        throwsA(isA<DatabaseException>()),
      );

      await expectLater(
        repo.fetchLatestByUser(1, 'heart_rate'),
        throwsA(isA<DatabaseException>()),
      );

      await expectLater(
        repo.fetchFilteredByUser(
          userId: 1,
          metricType: 'heart_rate',
          since: DateTime(2000),
        ),
        throwsA(isA<DatabaseException>()),
      );
    },
  );
}