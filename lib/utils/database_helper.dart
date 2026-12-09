import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Database SQLite dùng chung cho toàn bộ ứng dụng.
/// Không chứa dữ liệu mẫu hoặc logic riêng của từng module.
class DatabaseHelper {
  DatabaseHelper._internal() : _databasePath = null;

  /// Chỉ dùng cho test với file database riêng.
  DatabaseHelper.forTesting(String path) : _databasePath = path;

  final String? _databasePath;

  static final DatabaseHelper _instance = DatabaseHelper._internal();

  factory DatabaseHelper() => _instance;

  static DatabaseHelper get instance => _instance;

  static const databaseName = 'health_app.db';
  static const databaseVersion = 3;

  // Dùng chung Future để các module mở đồng thời
  // vẫn chỉ khởi tạo một lần.
  Future<Database>? _opening;

  Future<Database> get database => _opening ??= _openDatabase();

  Future<Database> _openDatabase() async {
    try {
      final path =
          _databasePath ?? p.join(await getDatabasesPath(), databaseName);

      return await openDatabase(
        path,
        version: databaseVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: (db, version) async {
          // sqflite đã chạy onCreate trong transaction.
          for (final statement in _schema) {
            await db.execute(statement);
          }
        },
        onUpgrade: _onUpgrade,
      );
    } catch (_) {
      _opening = null;
      // Cho phép thử mở lại khi lần trước thất bại.
      rethrow;
    }
  }

  static Future<void> _onUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    // Database v2 của nhánh hiện tại đã hỗ trợ Bữa phụ.
    // Migration v3 cần bổ sung email và cấu trúc tồn kho TV5.
    //
    // Kiểm tra oldVersion < 3 để xử lý cả:
    // - Database v2 của nhánh cũ.
    // - Database v2 đã có sẵn cấu trúc tồn kho TV5.
    // - Database v1 được nâng trực tiếp lên v3.
    if (oldVersion < 3 && newVersion >= 3) {
      await _addColumnIfMissing(
        db,
        'users',
        'email',
        'email TEXT COLLATE NOCASE',
      );

      await db.execute(
        'CREATE UNIQUE INDEX IF NOT EXISTS idx_users_email '
        'ON users(email COLLATE NOCASE)',
      );

      // Bổ sung số lượng tồn kho cho thuốc.
      await _addColumnIfMissing(
        db,
        'medications',
        'stock_amount',
        'stock_amount REAL CHECK(stock_amount IS NULL OR stock_amount >= 0)',
      );

      // Bổ sung liên kết thuốc vào lịch sử uống thuốc.
      await _addColumnIfMissing(
        db,
        'medication_logs',
        'medication_id',
        'medication_id TEXT REFERENCES medications(id) ON DELETE SET NULL',
      );

      await _addColumnIfMissing(
        db,
        'medication_logs',
        'stock_deducted',
        'stock_deducted REAL NOT NULL DEFAULT 0 CHECK(stock_deducted >= 0)',
      );

      // Khôi phục liên kết từ lịch uống sang lịch sử uống
      // đối với những bản ghi chưa có medication_id.
      await db.execute('''
        UPDATE medication_logs
        SET medication_id = (
          SELECT medication_id
          FROM medication_schedules
          WHERE medication_schedules.id = medication_logs.schedule_id
        )
        WHERE medication_id IS NULL AND schedule_id IS NOT NULL
      ''');

      // Tạo bảng và index tồn kho nếu chưa tồn tại.
      await db.execute(_stockTable);
      await db.execute(_stockIndex);

      // Chỉ rebuild meals nếu database chưa hỗ trợ Bữa phụ.
      // Database v2 của nhánh hiện tại đã có snack nên sẽ không rebuild.
      await _ensureMealsSupportSnack(db);
    }
  }

  static Future<void> _addColumnIfMissing(
    Database db,
    String table,
    String column,
    String definition,
  ) async {
    final columns = await db.rawQuery('PRAGMA table_info($table)');

    if (columns.isEmpty) {
      throw StateError('Không tìm thấy bảng $table trong migration.');
    }

    if (!columns.any((row) => row['name'] == column)) {
      await db.execute('ALTER TABLE $table ADD COLUMN $definition');
    }
  }

  static Future<void> _ensureMealsSupportSnack(Database db) async {
    final rows = await db.rawQuery('''
      SELECT sql FROM sqlite_master
      WHERE type = 'table' AND name = 'meals'
      LIMIT 1
    ''');

    if (rows.isEmpty) {
      throw StateError('Không tìm thấy bảng meals trong migration v3.');
    }

    final sql = (rows.first['sql'] ?? '').toString().toLowerCase();

    if (sql.contains('snack')) return;

    await db.execute('''
      CREATE TABLE meals_new (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL
          REFERENCES users(id) ON DELETE CASCADE,
        meal_type TEXT NOT NULL CHECK(meal_type IN
          ('breakfast','lunch','dinner','snack')),
        meal_date TEXT NOT NULL
      )
    ''');

    await db.execute('''
      INSERT INTO meals_new (id, user_id, meal_type, meal_date)
      SELECT id, user_id, meal_type, meal_date FROM meals
    ''');

    // Tạo lại bảng con trỏ tới meals_new trước khi bỏ hai bảng cũ.
    await db.execute('''
      CREATE TABLE meal_details_new (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        meal_id INTEGER NOT NULL
          REFERENCES meals_new(id) ON DELETE CASCADE,
        food_id INTEGER NOT NULL
          REFERENCES foods(id) ON DELETE RESTRICT,
        quantity REAL NOT NULL CHECK(quantity > 0)
      )
    ''');

    await db.execute('''
      INSERT INTO meal_details_new (id, meal_id, food_id, quantity)
      SELECT id, meal_id, food_id, quantity FROM meal_details
    ''');

    // Xóa bảng con cũ trước bảng cha cũ để không vi phạm FK.
    await db.execute('DROP TABLE meal_details');
    await db.execute('DROP TABLE meals');

    await db.execute('ALTER TABLE meals_new RENAME TO meals');
    await db.execute('ALTER TABLE meal_details_new RENAME TO meal_details');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_meals_user_time '
      'ON meals(user_id, meal_date)',
    );

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_details_meal '
      'ON meal_details(meal_id)',
    );

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_details_food '
      'ON meal_details(food_id)',
    );
  }

  /// Gọi trong CÙNG transaction tạo tài khoản và hồ sơ.
  /// Nếu settings đã tồn tại thì giữ nguyên mục tiêu của người dùng.
  static Future<void> ensureUserSettings(
    DatabaseExecutor executor,
    int userId,
  ) async {
    await executor.rawInsert(
      'INSERT INTO user_settings (user_id) VALUES (?) '
      'ON CONFLICT(user_id) DO NOTHING',
      [userId],
    );
  }

  /// Xóa tài khoản có xử lý thứ tự của liên kết foods RESTRICT.
  /// Gọi hàm này thay vì xóa trực tiếp bảng users.
  Future<void> deleteUser(int userId) async {
    final db = await database;

    await db.transaction((txn) async {
      // Xóa chi tiết qua meals trước khi cascade xóa foods.
      await txn.delete('meals', where: 'user_id = ?', whereArgs: [userId]);

      await txn.delete('users', where: 'id = ?', whereArgs: [userId]);
    });
  }

  /// Chỉ đóng khi không còn module sử dụng hoặc khi kết thúc test.
  /// Không gọi khi dispose từng màn hình.
  Future<void> close() async {
    final opening = _opening;

    if (opening == null) return;

    final db = await opening;

    await db.close();

    _opening = null;
  }

  static const List<String> _schema = [
    '''CREATE TABLE users (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      username TEXT NOT NULL COLLATE NOCASE UNIQUE
        CHECK(length(trim(username)) > 0 AND username = trim(username)),
      phone TEXT CHECK(phone IS NULL OR length(trim(phone)) >= 10),
      email TEXT COLLATE NOCASE CHECK(email IS NULL OR length(trim(email)) > 0),
      password_hash TEXT NOT NULL CHECK(length(password_hash) > 0),
      password_salt TEXT NOT NULL CHECK(length(password_salt) > 0),
      CHECK(phone IS NOT NULL OR email IS NOT NULL),
      UNIQUE(phone),
      UNIQUE(email)
    )''',

    '''CREATE TABLE health_profiles (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id INTEGER NOT NULL UNIQUE REFERENCES users(id) ON DELETE CASCADE,
      full_name TEXT NOT NULL CHECK(length(trim(full_name)) > 0),
      age INTEGER CHECK(age IS NULL OR age > 0),
      gender TEXT CHECK(gender IS NULL OR gender IN ('male','female','other')),
      height_cm REAL CHECK(height_cm IS NULL OR height_cm > 0),
      weight_kg REAL CHECK(weight_kg IS NULL OR weight_kg > 0),
      bmi REAL CHECK(bmi IS NULL OR bmi > 0)
    )''',

    '''CREATE TABLE health_goals (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      goal TEXT NOT NULL CHECK(length(trim(goal)) > 0)
    )''',

    '''CREATE TABLE health_metrics (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      metric_type TEXT NOT NULL CHECK(metric_type IN
        ('blood_pressure','heart_rate','weight','bmi')),
      value REAL NOT NULL CHECK(value > 0),
      value2 REAL,
      unit TEXT NOT NULL,
      note TEXT,
      recorded_at TEXT NOT NULL,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      CHECK((metric_type = 'blood_pressure'
        AND value2 IS NOT NULL AND value2 > 0)
        OR (metric_type <> 'blood_pressure' AND value2 IS NULL)),
      CHECK((metric_type = 'blood_pressure' AND unit = 'mmHg')
        OR (metric_type = 'heart_rate' AND unit = 'bpm')
        OR (metric_type = 'weight' AND unit = 'kg')
        OR (metric_type = 'bmi' AND unit = 'kg/m²'))
    )''',

    '''CREATE TABLE activities (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      type TEXT NOT NULL CHECK(type IN ('walking','running','cycling','other')),
      recorded_at TEXT NOT NULL,
      steps INTEGER NOT NULL CHECK(steps >= 0),
      distance_km REAL NOT NULL CHECK(distance_km >= 0),
      duration_minutes INTEGER NOT NULL CHECK(duration_minutes > 0),
      calories INTEGER NOT NULL CHECK(calories >= 0),
      origin TEXT,
      destination TEXT,
      CHECK(type <> 'cycling' OR steps = 0)
    )''',

    '''CREATE TABLE sleep_records (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      sleep_time TEXT NOT NULL,
      wake_time TEXT NOT NULL,
      wake_date TEXT NOT NULL,
      UNIQUE(user_id, wake_date)
    )''',

    '''CREATE TABLE foods (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      name TEXT NOT NULL CHECK(length(trim(name)) > 0),
      calories REAL NOT NULL CHECK(calories >= 0),
      protein REAL NOT NULL CHECK(protein >= 0),
      carb REAL NOT NULL CHECK(carb >= 0),
      fat REAL NOT NULL CHECK(fat >= 0),
      portion_grams REAL CHECK(portion_grams IS NULL OR portion_grams > 0)
    )''',

    '''CREATE TABLE meals (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      meal_type TEXT NOT NULL CHECK(meal_type IN
        ('breakfast','lunch','dinner','snack')),
      meal_date TEXT NOT NULL
    )''',

    '''CREATE TABLE meal_details (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      meal_id INTEGER NOT NULL REFERENCES meals(id) ON DELETE CASCADE,
      food_id INTEGER NOT NULL REFERENCES foods(id) ON DELETE RESTRICT,
      quantity REAL NOT NULL CHECK(quantity > 0)
    )''',

    '''CREATE TABLE water_records (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      amount_ml INTEGER NOT NULL CHECK(amount_ml > 0),
      recorded_at TEXT NOT NULL
    )''',

    '''CREATE TABLE medications (
      id TEXT NOT NULL PRIMARY KEY,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      name TEXT NOT NULL CHECK(length(trim(name)) > 0),
      dosage REAL NOT NULL CHECK(dosage > 0),
      unit TEXT NOT NULL CHECK(unit IN
        ('viên','ml','gói','giọt','nhát xịt')),
      note TEXT NOT NULL DEFAULT '',
      stock_amount REAL CHECK(stock_amount IS NULL OR stock_amount >= 0)
    )''',

    '''CREATE TABLE medication_schedules (
      id TEXT NOT NULL PRIMARY KEY,
      medication_id TEXT NOT NULL
        REFERENCES medications(id) ON DELETE CASCADE,
      start_date TEXT NOT NULL,
      end_date TEXT,
      hour INTEGER NOT NULL CHECK(hour BETWEEN 0 AND 23),
      minute INTEGER NOT NULL CHECK(minute BETWEEN 0 AND 59),
      repeat_type TEXT NOT NULL CHECK(
        repeat_type IN ('once','daily','selected_weekdays')
      ),
      weekdays TEXT NOT NULL DEFAULT '[]',
      is_enabled INTEGER NOT NULL DEFAULT 1 CHECK(is_enabled IN (0,1)),
      CHECK(end_date IS NULL OR end_date >= start_date)
    )''',

    '''CREATE TABLE medication_logs (
      id TEXT NOT NULL PRIMARY KEY,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      schedule_id TEXT
        REFERENCES medication_schedules(id) ON DELETE SET NULL,
      scheduled_at TEXT NOT NULL,
      taken_at TEXT,
      status TEXT NOT NULL CHECK(status IN ('taken','skipped')),
      medication_name TEXT NOT NULL
        CHECK(length(trim(medication_name)) > 0),
      dosage REAL NOT NULL CHECK(dosage > 0),
      unit TEXT NOT NULL,
      note TEXT NOT NULL DEFAULT '',
      medication_id TEXT
        REFERENCES medications(id) ON DELETE SET NULL,
      stock_deducted REAL NOT NULL DEFAULT 0 CHECK(stock_deducted >= 0),
      UNIQUE(schedule_id, scheduled_at),
      CHECK((status = 'taken' AND taken_at IS NOT NULL)
        OR (status = 'skipped' AND taken_at IS NULL))
    )''',

    '''CREATE TABLE reminders (
      id TEXT NOT NULL PRIMARY KEY,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      title TEXT NOT NULL CHECK(length(trim(title)) > 0),
      type TEXT NOT NULL CHECK(type IN
        ('medication','water','activity','sleep','health_metric')),
      start_date TEXT NOT NULL,
      end_date TEXT,
      hour INTEGER NOT NULL CHECK(hour BETWEEN 0 AND 23),
      minute INTEGER NOT NULL CHECK(minute BETWEEN 0 AND 59),
      repeat_type TEXT NOT NULL CHECK(
        repeat_type IN ('once','daily','selected_weekdays')
      ),
      weekdays TEXT NOT NULL DEFAULT '[]',
      is_enabled INTEGER NOT NULL DEFAULT 1 CHECK(is_enabled IN (0,1)),
      medication_schedule_id TEXT
        REFERENCES medication_schedules(id) ON DELETE CASCADE,
      CHECK(end_date IS NULL OR end_date >= start_date),
      CHECK(medication_schedule_id IS NULL OR type = 'medication')
    )''',

    '''CREATE TABLE user_settings (
      user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
      water_goal_ml INTEGER NOT NULL DEFAULT 2000 CHECK(water_goal_ml > 0),
      step_goal INTEGER NOT NULL DEFAULT 10000 CHECK(step_goal > 0),
      activity_goal_minutes INTEGER NOT NULL DEFAULT 30
        CHECK(activity_goal_minutes > 0),
      sleep_goal_minutes INTEGER NOT NULL DEFAULT 480
        CHECK(sleep_goal_minutes > 0),
      diet_mode TEXT NOT NULL DEFAULT 'balanced' CHECK(diet_mode IN
        ('balanced','weight_loss','muscle_gain','vegetarian'))
    )''',

    _stockTable,
    _stockIndex,

    'CREATE INDEX idx_goals_user ON health_goals(user_id)',
    'CREATE INDEX idx_metrics_user_type_time '
        'ON health_metrics(user_id, metric_type, recorded_at)',
    'CREATE INDEX idx_activities_user_time '
        'ON activities(user_id, recorded_at)',
    'CREATE INDEX idx_foods_user ON foods(user_id)',
    'CREATE INDEX idx_meals_user_time ON meals(user_id, meal_date)',
    'CREATE INDEX idx_details_meal ON meal_details(meal_id)',
    'CREATE INDEX idx_details_food ON meal_details(food_id)',
    'CREATE INDEX idx_water_user_time '
        'ON water_records(user_id, recorded_at)',
    'CREATE INDEX idx_medications_user ON medications(user_id)',
    'CREATE INDEX idx_schedules_medication '
        'ON medication_schedules(medication_id)',
    'CREATE INDEX idx_logs_user_time '
        'ON medication_logs(user_id, scheduled_at)',
    'CREATE INDEX idx_reminders_user ON reminders(user_id)',
    'CREATE INDEX idx_reminders_schedule '
        'ON reminders(medication_schedule_id)',
  ];

  static const _stockTable = '''
    CREATE TABLE IF NOT EXISTS medication_stock_movements (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      medication_id TEXT NOT NULL
        REFERENCES medications(id) ON DELETE CASCADE,
      user_id INTEGER NOT NULL
        REFERENCES users(id) ON DELETE CASCADE,
      log_id TEXT
        REFERENCES medication_logs(id) ON DELETE SET NULL,
      delta REAL NOT NULL,
      balance_after REAL NOT NULL CHECK(balance_after >= 0),
      reason TEXT NOT NULL,
      recorded_at TEXT NOT NULL
    )
  ''';

  static const _stockIndex =
      'CREATE INDEX IF NOT EXISTS idx_stock_medication_time '
      'ON medication_stock_movements(medication_id, recorded_at)';
}
