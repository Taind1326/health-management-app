import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show databaseFactoryFfi, sqfliteFfiInit;

import 'package:health_app/controllers/nutrition_controller.dart';
import 'package:health_app/controllers/water_controller.dart';
import 'package:health_app/models/food.dart';
import 'package:health_app/repositories/nutrition_repository.dart';
import 'package:health_app/repositories/water_repository.dart';
import 'package:health_app/utils/database_helper.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Khởi tạo SQLite FFI cho Windows.
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late DatabaseHelper helper;
  late Database db;
  late String path;

  late NutritionController nutrition;
  late WaterController water;

  Future<void> seedUsers(Database database) async {
    for (var id = 1; id <= 2; id++) {
      await database.insert('users', {
        'id': id,
        'username': 'nutrition_test_$id',
        'phone': '0910000000$id',
        'password_hash': 'test-hash',
        'password_salt': 'test-salt',
      });

      await DatabaseHelper.ensureUserSettings(database, id);
    }
  }

  setUp(() async {
    path = p.join(
      await getDatabasesPath(),
      'nutrition_test_${DateTime.now().microsecondsSinceEpoch}.db',
    );

    helper = DatabaseHelper.forTesting(path);

    db = await helper.database;

    await seedUsers(db);

    // Callback lấy database qua helper để bài test
    // có thể đóng/mở lại DB thật.
    nutrition = NutritionController.forTesting(
      NutritionRepository(1, open: () async => helper.database),
    );

    water = WaterController.forTesting(
      WaterRepository(1, open: () async => helper.database),
    );

    await nutrition.loadForUser(1);
    await water.loadForUser(1);
  });

  tearDown(() async {
    nutrition.dispose();
    water.dispose();
    await helper.close();
    await deleteDatabase(path);
  });

  test(
    'Food and meal data persist after closing and reopening SQLite',
    () async {
      final food = await nutrition.addFood(
        name: 'Cơm gà test',
        calories: 600,
        protein: 30,
        carb: 65,
        fat: 18,
        portionGrams: 400,
      );

      await nutrition.addMeal(
        mealType: 'Bữa trưa',
        foodId: food.id,
        quantity: 1.5,
      );

      await water.addWater(350);

      await helper.close();

      db = await helper.database;

      final reopenedNutrition = NutritionController.forTesting(
        NutritionRepository(1, open: () async => helper.database),
      );

      final reopenedWater = WaterController.forTesting(
        WaterRepository(1, open: () async => helper.database),
      );

      await reopenedNutrition.loadForUser(1);
      await reopenedWater.loadForUser(1);

      expect(
        reopenedNutrition.foods.any((item) => item.name == 'Cơm gà test'),
        isTrue,
      );

      expect(reopenedNutrition.todayMeals.length, 1);
      expect(reopenedNutrition.totalCaloriesToday, 900);
      expect(reopenedWater.todayWaterTotalMl, 350);

      reopenedNutrition.dispose();
      reopenedWater.dispose();
    },
  );

  test(
    'AI-recognized food supports snack and rejects invalid numbers',
    () async {
      await nutrition.addRecognizedMeal(
        mealType: 'Bữa phụ',
        recognizedFoods: [
          Food(
            id: 0,
            userId: 1,
            name: 'Sữa chua test',
            calories: 100,
            protein: 5,
            carb: 12,
            fat: 3,
            portionGrams: 100,
          ),
        ],
      );

      // Đóng và mở lại SQLite để xác nhận món AI không chỉ nằm trong cache.
      await helper.close();
      db = await helper.database;

      final reopenedNutrition = NutritionController.forTesting(
        NutritionRepository(1, open: () async => helper.database),
      );

      await reopenedNutrition.loadForUser(1);

      expect(reopenedNutrition.todayMeals.single.mealType, 'Bữa phụ');

      expect(
        reopenedNutrition.detailsForMeal(
          reopenedNutrition.todayMeals.single.id,
        ),
        hasLength(1),
      );

      expect(
        reopenedNutrition.foods.map((food) => food.name),
        contains('Sữa chua test'),
      );

      reopenedNutrition.dispose();

      await expectLater(
        nutrition.addFood(
          name: 'Giá trị quá lớn',
          calories: double.maxFinite,
          protein: 1,
          carb: 1,
          fat: 1,
        ),
        throwsArgumentError,
      );
    },
  );

  test('Diet mode persists in user_settings and updates targets', () async {
    await nutrition.updateDietMode('Giảm cân');

    await nutrition.loadForUser(1);

    expect(nutrition.selectedDietMode, 'Giảm cân');
    expect(nutrition.dailyNutritionTargets['Calo'], 1800);
  });

  test('Nutrition and water records are isolated by user_id', () async {
    await nutrition.addFood(
      name: 'Món của user 1',
      calories: 100,
      protein: 5,
      carb: 10,
      fat: 2,
    );

    await water.addWater(250);

    final otherNutrition = NutritionController.forTesting(
      NutritionRepository(2, open: () async => helper.database),
    );

    final otherWater = WaterController.forTesting(
      WaterRepository(2, open: () async => helper.database),
    );

    await otherNutrition.loadForUser(2);
    await otherWater.loadForUser(2);

    expect(otherNutrition.foods, isEmpty);
    expect(otherWater.waterHistory, isEmpty);

    otherNutrition.dispose();
    otherWater.dispose();
  });

  test('Meal metadata, quantity edits and meal delete update SQLite', () async {
    final food = await nutrition.addFood(
      name: 'Trứng test',
      calories: 78,
      protein: 6.3,
      carb: 0.6,
      fat: 5.3,
    );

    final meal = await nutrition.addMeal(
      mealType: 'Bữa sáng',
      foodId: food.id,
      quantity: 1,
    );

    final current = DateTime.now();

    final editedMeal = await nutrition.updateMeal(
      mealId: meal.id,
      mealType: 'Bữa tối',
      mealDate: DateTime(current.year, current.month, current.day, 18, 30),
    );

    expect(editedMeal.mealType, 'Bữa tối');
    expect(editedMeal.mealDate.hour, 18);

    final detail = nutrition.detailsForMeal(meal.id).single;

    await expectLater(
      nutrition.updateMealQuantity(
        mealId: meal.id,
        detailId: detail.id,
        quantity: 1e308,
      ),
      throwsArgumentError,
    );

    await nutrition.updateMealQuantity(
      mealId: meal.id,
      detailId: detail.id,
      quantity: 2,
    );

    await nutrition.loadForUser(1);

    expect(nutrition.detailsForMeal(meal.id).single.quantity, 2);
    expect(nutrition.todayMeals.single.mealType, 'Bữa tối');

    final otherUserRepository = NutritionRepository(
      2,
      open: () async => helper.database,
    );

    await expectLater(
      otherUserRepository.updateMeal(
        mealId: meal.id,
        mealType: 'Bữa sáng',
        mealDate: DateTime.now(),
      ),
      throwsA(isA<StateError>()),
    );

    await expectLater(
      otherUserRepository.deleteMeal(meal.id),
      throwsA(isA<StateError>()),
    );

    await nutrition.deleteMeal(meal.id);

    await nutrition.loadForUser(1);

    expect(nutrition.todayMeals, isEmpty);
  });

  test(
    'Water records and water goal persist and support corrections',
    () async {
      await water.updateWaterGoal(2500);

      final record = await water.addWater(350);

      await water.updateWaterRecord(recordId: record.id, amountMl: 400);

      await water.loadForUser(1);

      expect(water.waterGoalMl, 2500);
      expect(water.waterHistory.single.amountMl, 400);

      final otherUserRepository = WaterRepository(
        2,
        open: () async => helper.database,
      );

      await expectLater(
        otherUserRepository.updateWaterRecord(
          recordId: record.id,
          amountMl: 700,
        ),
        throwsA(isA<StateError>()),
      );

      await expectLater(
        otherUserRepository.deleteWaterRecord(record.id),
        throwsA(isA<StateError>()),
      );

      await water.deleteWaterRecord(record.id);

      await water.loadForUser(1);

      expect(water.waterHistory, isEmpty);
    },
  );

  test('A successful SQLite write is not reported as failed '
      'when cache reload fails', () async {
    var openCalls = 0;

    final repository = NutritionRepository(
      1,
      open: () async {
        openCalls++;

        // #1: initial load; #2: insert; #3: reload after
        // the committed insert.
        if (openCalls == 3) {
          throw StateError('Giả lập lỗi tải lại cache.');
        }

        return db;
      },
    );

    final controller = NutritionController.forTesting(repository);

    try {
      await controller.loadForUser(1);

      final result = await controller.addFood(
        name: 'Đã ghi SQLite',
        calories: 120,
        protein: 4,
        carb: 20,
        fat: 2,
      );

      expect(result.id, greaterThan(0));
      expect(controller.refreshWarning, isNotNull);

      final stored = await db.query(
        'foods',
        where: 'id = ? AND user_id = ?',
        whereArgs: [result.id, 1],
      );

      expect(stored, hasLength(1));
    } finally {
      controller.dispose();
    }
  });

  test('Nutrition and water reload their daily data after midnight', () async {
    var current = DateTime(2026, 12, 7, 23, 50);

    final nutritionRepository = NutritionRepository(
      1,
      open: () async => helper.database,
    );

    final nutritionController = NutritionController.forTesting(
      nutritionRepository,
      now: () => current,
    );

    final waterRepository = WaterRepository(
      1,
      open: () async => helper.database,
    );

    final waterController = WaterController.forTesting(
      waterRepository,
      now: () => current,
    );

    try {
      await nutritionController.loadForUser(1);

      final food = await nutritionController.addFood(
        name: 'Bánh mì ngày cũ',
        calories: 250,
        protein: 8,
        carb: 45,
        fat: 4,
        portionGrams: 100,
      );

      await nutritionController.addMeal(
        mealType: 'Bữa tối',
        foodId: food.id,
        quantity: 1,
        mealDate: DateTime(2026, 12, 7, 19),
      );

      expect(nutritionController.todayMeals, hasLength(1));

      await waterController.loadForUser(1);

      await waterRepository.addWater(
        400,
        recordedAt: DateTime(2026, 12, 7, 20),
      );

      await waterController.ensureLoaded(force: true, userId: 1);

      expect(waterController.todayWaterTotalMl, 400);

      // Mô phỏng app vẫn mở khi ngày chuyển từ 07 sang 08/12.
      current = DateTime(2026, 12, 8, 0, 10);

      await nutritionRepository.addMeal(
        mealType: 'Bữa sáng',
        foodId: food.id,
        quantity: 1,
        mealDate: DateTime(2026, 12, 8, 8),
      );

      await nutritionController.ensureLoaded(userId: 1);

      expect(nutritionController.loadedDate, DateTime(2026, 12, 8));
      expect(nutritionController.todayMeals, hasLength(1));
      expect(nutritionController.todayMeals.single.mealDate.day, 8);

      await waterRepository.addWater(650, recordedAt: DateTime(2026, 12, 8, 8));

      await waterController.ensureLoaded(userId: 1);

      expect(waterController.loadedDate, DateTime(2026, 12, 8));
      expect(waterController.todayWaterTotalMl, 650);
      expect(waterController.waterHistory, hasLength(2));
    } finally {
      nutritionController.dispose();
      waterController.dispose();
    }
  });

  test('v2 to v3 migration preserves meals and TV5 data', () async {
    await helper.close();
    await deleteDatabase(path);

    // Tạo database v2 mô phỏng lịch sử thực tế của nhánh:
    // đã hỗ trợ snack nhưng chưa có cấu trúc tồn kho TV5.
    final oldDb = await openDatabase(
      path,
      version: 2,
      onConfigure: (database) async {
        await database.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (database, version) async {
        await database.execute('''
            CREATE TABLE users (
              id INTEGER PRIMARY KEY,
              username TEXT NOT NULL,
              phone TEXT,
              email TEXT,
              password_hash TEXT NOT NULL,
              password_salt TEXT NOT NULL
            )
          ''');

        await database.execute('''
            CREATE TABLE foods (
              id INTEGER PRIMARY KEY,
              user_id INTEGER NOT NULL REFERENCES users(id),
              name TEXT NOT NULL
            )
          ''');

        // Database v2 đã có Bữa phụ.
        await database.execute('''
            CREATE TABLE meals (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              user_id INTEGER NOT NULL
                REFERENCES users(id) ON DELETE CASCADE,
              meal_type TEXT NOT NULL CHECK(meal_type IN
                ('breakfast','lunch','dinner','snack')),
              meal_date TEXT NOT NULL
            )
          ''');

        await database.execute('''
            CREATE TABLE meal_details (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              meal_id INTEGER NOT NULL
                REFERENCES meals(id) ON DELETE CASCADE,
              food_id INTEGER NOT NULL
                REFERENCES foods(id) ON DELETE RESTRICT,
              quantity REAL NOT NULL CHECK(quantity > 0)
            )
          ''');

        // Schema thuốc cũ chưa có stock_amount.
        await database.execute('''
            CREATE TABLE medications (
              id TEXT NOT NULL PRIMARY KEY,
              user_id INTEGER NOT NULL
                REFERENCES users(id) ON DELETE CASCADE,
              name TEXT NOT NULL CHECK(length(trim(name)) > 0),
              dosage REAL NOT NULL CHECK(dosage > 0),
              unit TEXT NOT NULL,
              note TEXT NOT NULL DEFAULT ''
            )
          ''');

        await database.execute('''
            CREATE TABLE medication_schedules (
              id TEXT NOT NULL PRIMARY KEY,
              medication_id TEXT NOT NULL
                REFERENCES medications(id) ON DELETE CASCADE,
              start_date TEXT NOT NULL,
              end_date TEXT,
              hour INTEGER NOT NULL CHECK(hour BETWEEN 0 AND 23),
              minute INTEGER NOT NULL CHECK(minute BETWEEN 0 AND 59),
              repeat_type TEXT NOT NULL,
              weekdays TEXT NOT NULL DEFAULT '[]',
              is_enabled INTEGER NOT NULL DEFAULT 1
            )
          ''');

        // Schema cũ chưa có medication_id và stock_deducted.
        await database.execute('''
            CREATE TABLE medication_logs (
              id TEXT NOT NULL PRIMARY KEY,
              user_id INTEGER NOT NULL
                REFERENCES users(id) ON DELETE CASCADE,
              schedule_id TEXT
                REFERENCES medication_schedules(id) ON DELETE SET NULL,
              scheduled_at TEXT NOT NULL,
              taken_at TEXT,
              status TEXT NOT NULL CHECK(status IN ('taken','skipped')),
              medication_name TEXT NOT NULL,
              dosage REAL NOT NULL CHECK(dosage > 0),
              unit TEXT NOT NULL,
              note TEXT NOT NULL DEFAULT '',
              UNIQUE(schedule_id, scheduled_at),
              CHECK((status = 'taken' AND taken_at IS NOT NULL)
                OR (status = 'skipped' AND taken_at IS NULL))
            )
          ''');

        await database.execute('''
            CREATE TABLE reminders (
              id TEXT NOT NULL PRIMARY KEY,
              user_id INTEGER NOT NULL
                REFERENCES users(id) ON DELETE CASCADE,
              title TEXT NOT NULL,
              type TEXT NOT NULL,
              start_date TEXT NOT NULL,
              end_date TEXT,
              hour INTEGER NOT NULL,
              minute INTEGER NOT NULL,
              repeat_type TEXT NOT NULL,
              weekdays TEXT NOT NULL DEFAULT '[]',
              is_enabled INTEGER NOT NULL DEFAULT 1,
              medication_schedule_id TEXT
                REFERENCES medication_schedules(id) ON DELETE CASCADE
            )
          ''');

        await database.insert('users', {
          'id': 1,
          'username': 'old',
          'phone': '0912345678',
          'email': 'old@example.com',
          'password_hash': 'test-hash',
          'password_salt': 'test-salt',
        });

        await database.insert('foods', {
          'id': 1,
          'user_id': 1,
          'name': 'Cơm cũ',
        });

        await database.insert('meals', {
          'id': 7,
          'user_id': 1,
          'meal_type': 'lunch',
          'meal_date': DateTime.now().toIso8601String(),
        });

        await database.insert('meal_details', {
          'id': 9,
          'meal_id': 7,
          'food_id': 1,
          'quantity': 1.5,
        });

        await database.insert('medications', {
          'id': 'med-1',
          'user_id': 1,
          'name': 'Thuốc kiểm thử',
          'dosage': 1,
          'unit': 'viên',
          'note': 'Dữ liệu TV5 cũ',
        });

        await database.insert('medication_schedules', {
          'id': 'schedule-1',
          'medication_id': 'med-1',
          'start_date': '2026-12-01',
          'end_date': null,
          'hour': 8,
          'minute': 0,
          'repeat_type': 'daily',
          'weekdays': '[]',
          'is_enabled': 1,
        });

        await database.insert('medication_logs', {
          'id': 'log-1',
          'user_id': 1,
          'schedule_id': 'schedule-1',
          'scheduled_at': '2026-12-08T08:00:00',
          'taken_at': '2026-12-08T08:05:00',
          'status': 'taken',
          'medication_name': 'Thuốc kiểm thử',
          'dosage': 1,
          'unit': 'viên',
          'note': 'Đã uống',
        });

        await database.insert('reminders', {
          'id': 'reminder-1',
          'user_id': 1,
          'title': 'Nhắc uống thuốc',
          'type': 'medication',
          'start_date': '2026-12-08',
          'end_date': null,
          'hour': 8,
          'minute': 0,
          'repeat_type': 'daily',
          'weekdays': '[]',
          'is_enabled': 1,
          'medication_schedule_id': 'schedule-1',
        });
      },
    );

    await oldDb.close();

    // Mở bằng helper v3 để kích hoạt migration.
    helper = DatabaseHelper.forTesting(path);
    db = await helper.database;

    // Kiểm tra phiên bản database.
    expect(await db.getVersion(), 3);

    // Kiểm tra bữa ăn và chi tiết được giữ nguyên.
    final meals = await db.query('meals');
    expect(meals, hasLength(1));
    expect(meals.single['id'], 7);
    expect(meals.single['meal_type'], 'lunch');

    final details = await db.query('meal_details');
    expect(details, hasLength(1));
    expect(details.single['id'], 9);
    expect(details.single['meal_id'], 7);
    expect(details.single['food_id'], 1);
    expect(details.single['quantity'], 1.5);

    // Kiểm tra cột tồn kho của thuốc đã được bổ sung.
    final medicationColumns = await db.rawQuery(
      'PRAGMA table_info(medications)',
    );

    expect(
      medicationColumns.any((row) => row['name'] == 'stock_amount'),
      isTrue,
    );

    // Kiểm tra hai cột mới trong lịch sử uống thuốc.
    final logColumns = await db.rawQuery('PRAGMA table_info(medication_logs)');

    expect(logColumns.any((row) => row['name'] == 'medication_id'), isTrue);

    expect(logColumns.any((row) => row['name'] == 'stock_deducted'), isTrue);

    // Kiểm tra dữ liệu thuốc cũ không bị mất.
    final medications = await db.query('medications');

    expect(medications, hasLength(1));
    expect(medications.single['id'], 'med-1');
    expect(medications.single['name'], 'Thuốc kiểm thử');
    expect(medications.single['stock_amount'], isNull);

    // Kiểm tra liên kết thuốc trong lịch sử được bổ sung.
    final logs = await db.query('medication_logs');

    expect(logs, hasLength(1));
    expect(logs.single['id'], 'log-1');
    expect(logs.single['medication_id'], 'med-1');
    expect(logs.single['stock_deducted'], 0);

    // Kiểm tra lịch uống và nhắc nhở vẫn còn.
    final schedules = await db.query('medication_schedules');

    expect(schedules, hasLength(1));
    expect(schedules.single['id'], 'schedule-1');

    final reminders = await db.query('reminders');

    expect(reminders, hasLength(1));
    expect(reminders.single['id'], 'reminder-1');
    expect(reminders.single['medication_schedule_id'], 'schedule-1');

    // Kiểm tra bảng tồn kho đã được tạo.
    final stockTables = await db.rawQuery('''
        SELECT name FROM sqlite_master
        WHERE type = 'table'
          AND name = 'medication_stock_movements'
      ''');

    expect(stockTables, hasLength(1));

    // Kiểm tra bảng tồn kho có thể ghi dữ liệu.
    await db.insert('medication_stock_movements', {
      'medication_id': 'med-1',
      'user_id': 1,
      'log_id': 'log-1',
      'delta': 10,
      'balance_after': 10,
      'reason': 'Kiểm thử migration',
      'recorded_at': DateTime.now().toIso8601String(),
    });

    final stockMovements = await db.query('medication_stock_movements');

    expect(stockMovements, hasLength(1));
    expect(stockMovements.single['medication_id'], 'med-1');

    // Database v2 đã có snack nên v3 vẫn phải hỗ trợ.
    await db.insert('meals', {
      'user_id': 1,
      'meal_type': 'snack',
      'meal_date': DateTime.now().toIso8601String(),
    });

    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });
}
