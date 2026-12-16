import 'package:sqflite/sqflite.dart';

import '../models/health_goal.dart';
import '../models/health_metric.dart';
import '../models/health_profile.dart';
import '../models/user.dart';
import '../utils/database_helper.dart';
import '../utils/hash_util.dart';

/// Repository xử lý dữ liệu Tài khoản, Hồ sơ và Mục tiêu với SQLite
class AuthRepository {
  final DatabaseHelper _dbHelper;

  AuthRepository({DatabaseHelper? dbHelper})
    : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  Future<Database> get _db => _dbHelper.database;

  /// Tự động khởi tạo tài khoản mẫu user01 / 123456 nếu chưa có trong DB
  Future<void> seedSampleUserIfNeeded() async {
    final db = await _db;
    await db.transaction((txn) async {
      // Không tạo mẫu nếu thông tin mẫu đã được tài khoản khác sử dụng.
      for (final identifier in ['user01', '0901234567', 'user01@example.com']) {
        if (await _identifierTaken(txn, identifier)) {
          return;
        }
      }

      final salt = HashUtil.generateSalt();
      final hash = HashUtil.hashPassword('123456', salt);

      final userId = await txn.insert('users', {
        'username': 'user01',
        'phone': '0901234567',
        'email': 'user01@example.com',
        'password_hash': hash,
        'password_salt': salt,
      });

      await txn.insert('health_profiles', {
        'user_id': userId,
        'full_name': 'Nguyễn Văn A',
        'age': 20,
        'gender': 'male',
        'height_cm': 170.0,
        'weight_kg': 65.0,
        'bmi': 22.49,
      });

      await DatabaseHelper.ensureUserSettings(txn, userId);

      await txn.insert('health_goals', {
        'user_id': userId,
        'goal': 'Tập thể dục 30 phút mỗi ngày',
      });
      await txn.insert('health_goals', {
        'user_id': userId,
        'goal': 'Uống đủ 2 lít nước mỗi ngày',
      });
    });
  }

  Future<bool> _identifierTaken(DatabaseExecutor db, String identifier) async {
    final clean = identifier.trim();
    if (clean.isEmpty) return false;
    final rows = await db.query(
      'users',
      columns: ['id'],
      where: 'username = ? COLLATE NOCASE OR phone = ? OR email = ? COLLATE NOCASE',
      whereArgs: [clean, clean, clean],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// Tìm người dùng theo Username, Email hoặc Số điện thoại
  Future<User?> findUserByIdentifier(String identifier) async {
    final clean = identifier.trim();
    if (clean.isEmpty) return null;

    final db = await _db;
    // Với dữ liệu cũ có định danh trùng nhau giữa các cột,
    // ưu tiên username chính xác, không chọn tùy ý bằng OR ... LIMIT 1.
    final usernames = await db.query(
      'users',
      where: 'username = ? COLLATE NOCASE',
      whereArgs: [clean],
      limit: 1,
    );
    if (usernames.isNotEmpty) return User.fromMap(usernames.first);

    final contacts = await db.query(
      'users',
      where: 'phone = ? OR email = ? COLLATE NOCASE',
      whereArgs: [clean, clean],
    );
    // Không xác thực nhầm nếu dữ liệu cũ khớp nhiều tài khoản.
    if (contacts.length != 1) return null;
    return User.fromMap(contacts.single);
  }

  /// Xác thực mật khẩu người dùng
  Future<User?> authenticate(String identifier, String password) async {
    await seedSampleUserIfNeeded();
    final user = await findUserByIdentifier(identifier);
    if (user == null ||
        user.passwordSalt == null ||
        user.passwordHash == null) {
      return null;
    }

    final inputHash = HashUtil.hashPassword(password, user.passwordSalt!);
    if (inputHash == user.passwordHash) {
      return user;
    }
    return null;
  }

  /// Định danh đăng nhập mới không được trùng bất kỳ cột đăng nhập nào.
  Future<bool> isUsernameTaken(String username) async =>
      _identifierTaken(await _db, username);

  Future<bool> isPhoneTaken(String phone) async =>
      _identifierTaken(await _db, phone);

  Future<bool> isEmailTaken(String email) async =>
      _identifierTaken(await _db, email);

  /// Đăng ký tài khoản mới và khởi tạo hồ sơ sức khỏe
  Future<User> registerUser({
    required String fullName,
    String? phone,
    String? email,
    required String username,
    required String password,
  }) async {
    final db = await _db;
    final salt = HashUtil.generateSalt();
    final hash = HashUtil.hashPassword(password, salt);

    int newUserId = 0;
    await db.transaction((txn) async {
      // Kiểm tra lại trong cùng transaction để tránh hai lần đăng ký xen kẽ.
      for (final identifier in [username, phone ?? '', email ?? '']) {
        if (await _identifierTaken(txn, identifier)) {
          throw ArgumentError(
            'Tên đăng nhập, số điện thoại hoặc email đã được sử dụng.',
          );
        }
      }
      newUserId = await txn.insert('users', {
        'username': username.trim(),
        'phone': (phone != null && phone.trim().isNotEmpty)
            ? phone.trim()
            : null,
        'email': (email != null && email.trim().isNotEmpty)
            ? email.trim()
            : null,
        'password_hash': hash,
        'password_salt': salt,
      });

      // Tạo hồ sơ sức khỏe ban đầu
      await txn.insert('health_profiles', {
        'user_id': newUserId,
        'full_name': fullName.trim(),
        'age': null,
        'gender': 'male',
        'height_cm': null,
        'weight_kg': null,
        'bmi': null,
      });

      // Tạo user_settings mặc định
      await DatabaseHelper.ensureUserSettings(txn, newUserId);
    });

    return User(
      id: newUserId,
      username: username.trim(),
      phone: phone?.trim(),
      email: email?.trim(),
      password: '',
      passwordHash: hash,
      passwordSalt: salt,
    );
  }

  /// Lấy hồ sơ sức khỏe của người dùng
  Future<HealthProfile> getProfile(int userId) async {
    final db = await _db;
    final results = await db.query(
      'health_profiles',
      where: 'user_id = ?',
      whereArgs: [userId],
      limit: 1,
    );

    if (results.isNotEmpty) {
      return HealthProfile.fromMap(results.first);
    }

    // Dự phòng
    return HealthProfile(
      id: 0,
      userId: userId,
      fullName: 'Người dùng',
      age: 0,
      gender: 'Nam',
      height: 0.0,
      weight: 0.0,
      bmi: 0.0,
    );
  }

  /// Cập nhật hồ sơ sức khỏe
  Future<void> updateProfile(HealthProfile profile) async {
    final db = await _db;
    await db.insert(
      'health_profiles',
      profile.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Explicit profile edits create a weight observation in the same transaction.
  /// Synchronization from metrics still uses updateProfile, avoiding a loop.
  Future<HealthMetric?> updateProfileFromForm(HealthProfile profile) async {
    if (!profile.weight.isFinite || profile.weight <= 0 ||
        !profile.height.isFinite || profile.height <= 0) {
      throw ArgumentError('Chiều cao và cân nặng phải hợp lệ.');
    }
    final db = await _db;
    return db.transaction<HealthMetric?>((txn) async {
      final previous = await txn.query('health_profiles',
        where: 'user_id = ?', whereArgs: [profile.userId], limit: 1);
      final latest = await txn.query('health_metrics',
        where: 'user_id = ? AND metric_type = ?',
        whereArgs: [profile.userId, 'weight'],
        orderBy: 'recorded_at DESC, id DESC', limit: 1);
      final oldWeight = previous.isEmpty ? null
          : (previous.first['weight_kg'] as num?)?.toDouble();
      final historyWeight = latest.isEmpty ? null
          : (latest.first['value'] as num).toDouble();
      await txn.insert('health_profiles', profile.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
      if (oldWeight == profile.weight && historyWeight == profile.weight) {
        return null;
      }
      final now = DateTime.now();
      final metric = HealthMetric(userId: profile.userId,
        metricType: 'weight', value: profile.weight, unit: 'kg',
        note: '[MANUAL] Cập nhật cân nặng từ hồ sơ',
        recordedAt: now, createdAt: now, updatedAt: now);
      final values = Map<String, Object?>.from(metric.toMap())..remove('id');
      final id = await txn.insert('health_metrics', values);
      return metric.copyWith(id: id);
    });
  }

  /// Lấy danh sách mục tiêu
  Future<List<HealthGoal>> getGoals(int userId) async {
    final db = await _db;
    final results = await db.query(
      'health_goals',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'id ASC',
    );

    return results.map((e) => HealthGoal.fromMap(e)).toList();
  }

  /// Thêm mục tiêu mới
  Future<HealthGoal> addGoal(int userId, String goalText) async {
    final db = await _db;
    final id = await db.insert('health_goals', {
      'user_id': userId,
      'goal': goalText.trim(),
    });

    return HealthGoal(id: id, userId: userId, goal: goalText.trim());
  }

  /// Xóa mục tiêu theo cả id và user_id để đảm bảo tính an toàn và quyền sở hữu
  Future<int> deleteGoal(int userId, int goalId) async {
    final db = await _db;
    return await db.delete(
      'health_goals',
      where: 'id = ? AND user_id = ?',
      whereArgs: [goalId, userId],
    );
  }

  /// Xóa mục tiêu theo nội dung goal của user
  Future<int> deleteGoalByText(int userId, String goalText) async {
    final db = await _db;
    return await db.delete(
      'health_goals',
      where: 'user_id = ? AND goal = ?',
      whereArgs: [userId, goalText.trim()],
    );
  }

  /// Các chế độ ăn hợp lệ theo CHECK constraint của bảng user_settings
  static const Set<String> validDietModes = {
    'balanced',
    'weight_loss',
    'muscle_gain',
    'vegetarian',
  };

  /// Đồng bộ mục tiêu sang bảng user_settings của nhóm
  Future<void> syncUserSettings(
    int userId, {
    int? waterGoalMl,
    int? stepGoal,
    String? dietMode,
  }) async {
    final db = await _db;
    await DatabaseHelper.ensureUserSettings(db, userId);

    final values = <String, dynamic>{};
    if (waterGoalMl != null && waterGoalMl > 0) {
      values['water_goal_ml'] = waterGoalMl;
    }
    if (stepGoal != null && stepGoal > 0) {
      values['step_goal'] = stepGoal;
    }
    if (dietMode != null && dietMode.isNotEmpty) {
      if (!validDietModes.contains(dietMode)) {
        throw ArgumentError(
          'Mã diet_mode "$dietMode" không hợp lệ. SQLite chỉ chấp nhận: ${validDietModes.join(", ")}',
        );
      }
      values['diet_mode'] = dietMode;
    }

    if (values.isNotEmpty) {
      await db.update(
        'user_settings',
        values,
        where: 'user_id = ?',
        whereArgs: [userId],
      );
    }
  }
}
