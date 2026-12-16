import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:health_app/repositories/auth_repository.dart';
import 'package:health_app/utils/database_helper.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late DatabaseHelper helper;
  late AuthRepository repo;
  late String path;

  setUp(() async {
    path = p.join(
      await getDatabasesPath(),
      'auth_identifier_${DateTime.now().microsecondsSinceEpoch}.db',
    );
    helper = DatabaseHelper.forTesting(path);
    repo = AuthRepository(dbHelper: helper);
  });

  tearDown(() async {
    await helper.close();
    await deleteDatabase(path);
  });

  testWidgets('Sample phone collision does not block real login', (_) async {
    final user = await repo.registerUser(
      fullName: 'Người dùng',
      username: 'real_user',
      phone: '0901234567',
      password: '123456',
    );
    final loggedIn = await repo.authenticate('real_user', '123456');
    expect(loggedIn?.id, user.id);
    final db = await helper.database;
    expect(
      await db.query('users', where: 'username = ?', whereArgs: ['user01']),
      isEmpty,
    );
  });

  testWidgets('Sample email collision does not block real login', (_) async {
    final user = await repo.registerUser(
      fullName: 'Người dùng',
      username: 'real_user',
      email: 'user01@example.com',
      password: '123456',
    );
    expect((await repo.authenticate('real_user', '123456'))?.id, user.id);
  });

  testWidgets('Sample seed remains idempotent', (_) async {
    await repo.seedSampleUserIfNeeded();
    await repo.seedSampleUserIfNeeded();
    final db = await helper.database;
    expect((await db.query('users')).length, 1);
    expect(await repo.authenticate('user01', '123456'), isNotNull);
  });

  testWidgets('Cross-column identifiers cannot be registered', (_) async {
    await repo.registerUser(
      fullName: 'A',
      username: 'alice',
      phone: '0909999999',
      password: '123456',
    );
    expect(await repo.isUsernameTaken('0909999999'), isTrue);
    await expectLater(
      repo.registerUser(
        fullName: 'B',
        username: '0909999999',
        password: '123456',
      ),
      throwsArgumentError,
    );
    await expectLater(
      repo.registerUser(
        fullName: 'B',
        username: 'bob',
        email: 'ALICE',
        password: '123456',
      ),
      throwsArgumentError,
    );
  });

  testWidgets('Legacy collision resolves exact username first', (_) async {
    await repo.registerUser(
      fullName: 'A',
      username: 'alice',
      phone: '0909999999',
      password: '123456',
    );
    final db = await helper.database;
    final id = await db.insert('users', {
      'username': '0909999999',
      'phone': '0908888888',
      'password_hash': 'unused',
      'password_salt': 'unused',
    });
    expect((await repo.findUserByIdentifier('0909999999'))?.id, id);
  });

  testWidgets('Normal username phone email login remains supported', (_) async {
    final user = await repo.registerUser(
      fullName: 'A',
      username: 'alice',
      phone: '0909999999',
      email: 'alice@example.com',
      password: '123456',
    );
    for (final value in ['ALICE', '0909999999', 'ALICE@example.com']) {
      expect((await repo.authenticate(value, '123456'))?.id, user.id);
    }
    expect(await repo.authenticate('alice', 'wrong'), isNull);
  });
}
