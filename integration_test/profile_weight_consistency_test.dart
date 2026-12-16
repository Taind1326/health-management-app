import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:health_app/models/health_profile.dart';
import 'package:health_app/repositories/auth_repository.dart';
import 'package:health_app/repositories/health_metric_repository.dart';
import 'package:health_app/utils/database_helper.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late DatabaseHelper helper;
  late AuthRepository auth;
  late HealthMetricRepository metrics;
  late int uid;

  HealthProfile profile(double weight) => HealthProfile(id: 0, userId: uid,
    fullName: 'Weight Test', age: 20, gender: 'Nam', height: 170,
    weight: weight, bmi: double.parse((weight / (1.7 * 1.7)).toStringAsFixed(2)));

  setUp(() async {
    final path = p.join(await getDatabasesPath(),
      'profile_weight_${DateTime.now().microsecondsSinceEpoch}.db');
    helper = DatabaseHelper.forTesting(path);
    addTearDown(() async {
      await helper.close();
      await deleteDatabase(path);
    });
    auth = AuthRepository(dbHelper: helper);
    metrics = HealthMetricRepository.forTesting(() => helper.database);
    addTearDown(metrics.dispose);
    final user = await auth.registerUser(fullName: 'Weight Test',
      username: 'weight_test', email: 'weight@test.example', password: '123456');
    uid = user.id;
  });

  testWidgets('Profile 70 to 65 agrees with latest SQLite weight after reopen', (_) async {
    await auth.updateProfileFromForm(profile(70));
    final saved = await auth.updateProfileFromForm(profile(65));
    expect(saved?.value, 65);
    expect((await auth.getProfile(uid)).weight, 65);
    expect((await metrics.fetchLatestByUser(uid, 'weight'))?.value, 65);
    await helper.close();
    expect((await auth.getProfile(uid)).weight, 65);
    expect((await metrics.fetchLatestByUser(uid, 'weight'))?.value, 65);
    expect((await metrics.fetchAllByUser(uid)).length, 2);
  });

  testWidgets('Unchanged profile does not duplicate weight history', (_) async {
    await auth.updateProfileFromForm(profile(65));
    expect(await auth.updateProfileFromForm(profile(65)), isNull);
    expect((await metrics.fetchAllByUser(uid)).length, 1);
  });

  testWidgets('Failed weight insert rolls back profile write', (_) async {
    await auth.updateProfileFromForm(profile(70));
    final db = await helper.database;
    await db.execute("CREATE TRIGGER block_weight BEFORE INSERT ON health_metrics "
      "BEGIN SELECT RAISE(ABORT, 'blocked'); END");
    await expectLater(auth.updateProfileFromForm(profile(65)),
      throwsA(isA<DatabaseException>()));
    expect((await auth.getProfile(uid)).weight, 70);
    expect((await metrics.fetchLatestByUser(uid, 'weight'))?.value, 70);
    expect((await metrics.fetchAllByUser(uid)).length, 1);
  });

  testWidgets('Updating one profile does not change another account', (_) async {
    final other = await auth.registerUser(fullName: 'Other', username: 'other',
      email: 'other@test.example', password: '123456');
    await auth.updateProfileFromForm(profile(65));
    expect((await auth.getProfile(other.id)).weight, 0);
    expect(await metrics.fetchAllByUser(other.id), isEmpty);
  });
}
