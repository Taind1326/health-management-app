import 'package:sqflite/sqflite.dart';

import '../models/food.dart';
import '../models/meal.dart';
import '../models/meal_detail.dart';
import '../utils/database_helper.dart';

class NutritionSnapshot {
  final List<Food> foods;
  final List<Meal> meals;
  final List<MealDetail> details;
  final String dietMode;

  const NutritionSnapshot({
    required this.foods,
    required this.meals,
    required this.details,
    required this.dietMode,
  });
}

class MealDaySnapshot {
  final List<Meal> meals;
  final List<MealDetail> details;

  const MealDaySnapshot({required this.meals, required this.details});
}

/// Repository Nutrition: SQLite là nguồn dữ liệu chính,
/// mỗi truy vấn đều lọc user_id.
class NutritionRepository {
  final int userId;
  final Future<Database> Function() _open;

  NutritionRepository(this.userId, {Future<Database> Function()? open})
    : _open = open ?? (() => DatabaseHelper.instance.database) {
    if (userId <= 0) {
      throw ArgumentError('User ID không hợp lệ.');
    }
  }

  static const Set<String> mealTypes = {
    'breakfast',
    'lunch',
    'dinner',
    'snack',
  };

  static String mealTypeToDatabase(String value) {
    switch (value.trim()) {
      case 'Bữa sáng':
      case 'breakfast':
        return 'breakfast';
      case 'Bữa trưa':
      case 'lunch':
        return 'lunch';
      case 'Bữa tối':
      case 'dinner':
        return 'dinner';
      case 'Bữa phụ':
      case 'snack':
        return 'snack';
      default:
        throw ArgumentError('Loại bữa ăn không hợp lệ.');
    }
  }

  static String mealTypeFromDatabase(String value) {
    switch (value) {
      case 'breakfast':
        return 'Bữa sáng';
      case 'lunch':
        return 'Bữa trưa';
      case 'dinner':
        return 'Bữa tối';
      case 'snack':
        return 'Bữa phụ';
      default:
        return value;
    }
  }

  static String dietModeToDatabase(String mode) {
    switch (mode.trim()) {
      case 'Ăn uống cân bằng':
      case 'balanced':
        return 'balanced';
      case 'Giảm cân':
      case 'weight_loss':
        return 'weight_loss';
      case 'Tăng cơ':
      case 'muscle_gain':
        return 'muscle_gain';
      case 'Ăn chay':
      case 'vegetarian':
        return 'vegetarian';
      default:
        throw ArgumentError('Chế độ dinh dưỡng không hợp lệ.');
    }
  }

  static String dietModeFromDatabase(String mode) {
    switch (mode) {
      case 'balanced':
        return 'Ăn uống cân bằng';
      case 'weight_loss':
        return 'Giảm cân';
      case 'muscle_gain':
        return 'Tăng cơ';
      case 'vegetarian':
        return 'Ăn chay';
      default:
        return 'Ăn uống cân bằng';
    }
  }

  static DateTime _startOfDay(DateTime date) =>
      DateTime(date.year, date.month, date.day);

  void _validateFood(Food food) {
    final name = food.name.trim();

    if (name.isEmpty || name.length > 100) {
      throw ArgumentError('Tên món ăn phải có từ 1 đến 100 ký tự.');
    }

    if (food.userId != userId) {
      throw StateError('Món ăn không thuộc tài khoản hiện tại.');
    }

    final values = [food.calories, food.protein, food.carb, food.fat];

    if (values.any((v) => !v.isFinite || v < 0)) {
      throw ArgumentError(
        'Thông tin dinh dưỡng phải là số hữu hạn và không âm.',
      );
    }

    if (food.calories > 100000 ||
        food.protein > 10000 ||
        food.carb > 10000 ||
        food.fat > 10000) {
      throw ArgumentError('Giá trị dinh dưỡng vượt giới hạn cho phép.');
    }

    final portion = food.portionGrams;

    if (portion != null &&
        (!portion.isFinite || portion <= 0 || portion > 10000)) {
      throw ArgumentError(
        'Khối lượng khẩu phần phải lớn hơn 0 và không quá 10000 g.',
      );
    }
  }

  void _validateQuantity(double quantity) {
    if (!quantity.isFinite || quantity <= 0 || quantity > 100) {
      throw ArgumentError('Số khẩu phần phải lớn hơn 0 và không vượt quá 100.');
    }
  }

  Future<void> _ensureUser(DatabaseExecutor executor) async {
    final rows = await executor.query(
      'users',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [userId],
      limit: 1,
    );

    if (rows.isEmpty) {
      throw StateError('Tài khoản không còn tồn tại.');
    }

    await DatabaseHelper.ensureUserSettings(executor, userId);
  }

  Future<NutritionSnapshot> fetchSnapshot({DateTime? date}) async {
    final db = await _open();

    await db.transaction((txn) => _ensureUser(txn));

    final day = _startOfDay(date ?? DateTime.now());
    final end = day.add(const Duration(days: 1));

    final foodRows = await db.query(
      'foods',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'name COLLATE NOCASE ASC',
    );

    final mealRows = await db.query(
      'meals',
      where: 'user_id = ? AND meal_date >= ? AND meal_date < ?',
      whereArgs: [userId, day.toIso8601String(), end.toIso8601String()],
      orderBy: 'meal_date ASC, id ASC',
    );

    final detailRows = await db.rawQuery(
      '''
      SELECT d.*
      FROM meal_details d
      INNER JOIN meals m ON m.id = d.meal_id
      WHERE m.user_id = ? AND m.meal_date >= ? AND m.meal_date < ?
      ORDER BY d.id ASC
      ''',
      [userId, day.toIso8601String(), end.toIso8601String()],
    );

    final settingRows = await db.query(
      'user_settings',
      columns: ['diet_mode'],
      where: 'user_id = ?',
      whereArgs: [userId],
      limit: 1,
    );

    return NutritionSnapshot(
      foods: foodRows.map(Food.fromMap).toList(),
      meals: mealRows.map((row) => _mealFromRow(row)).toList(),
      details: detailRows
          .map((row) => MealDetail.fromMap(row, userId: userId))
          .toList(),
      dietMode: settingRows.isEmpty
          ? 'balanced'
          : settingRows.first['diet_mode'] as String,
    );
  }

  Meal _mealFromRow(Map<String, Object?> row) {
    final meal = Meal.fromMap(row);

    return Meal(
      id: meal.id,
      userId: meal.userId,
      mealType: mealTypeFromDatabase(meal.mealType),
      mealDate: meal.mealDate,
    );
  }

  Future<MealDaySnapshot> fetchMealsForDate(DateTime date) async {
    final db = await _open();

    final start = _startOfDay(date);
    final end = start.add(const Duration(days: 1));

    final mealRows = await db.query(
      'meals',
      where: 'user_id = ? AND meal_date >= ? AND meal_date < ?',
      whereArgs: [userId, start.toIso8601String(), end.toIso8601String()],
      orderBy: 'meal_date ASC, id ASC',
    );

    final details = await db.rawQuery(
      '''
      SELECT d.* FROM meal_details d
      INNER JOIN meals m ON m.id = d.meal_id
      WHERE m.user_id = ? AND m.meal_date >= ? AND m.meal_date < ?
      ORDER BY d.id ASC
      ''',
      [userId, start.toIso8601String(), end.toIso8601String()],
    );

    return MealDaySnapshot(
      meals: mealRows.map(_mealFromRow).toList(),
      details: details
          .map((row) => MealDetail.fromMap(row, userId: userId))
          .toList(),
    );
  }

  Future<Food> addFood(Food food) async {
    _validateFood(food);

    final db = await _open();

    final id = await db.transaction((txn) async {
      await _ensureUser(txn);

      final duplicate = await txn.query(
        'foods',
        columns: ['id'],
        where: 'user_id = ? AND name = ? COLLATE NOCASE',
        whereArgs: [userId, food.name.trim()],
        limit: 1,
      );

      if (duplicate.isNotEmpty) {
        throw StateError('Món ăn này đã có trong danh sách.');
      }

      return txn.insert('foods', food.toMap());
    });

    return Food(
      id: id,
      userId: userId,
      name: food.name.trim(),
      calories: food.calories,
      protein: food.protein,
      carb: food.carb,
      fat: food.fat,
      portionGrams: food.portionGrams,
    );
  }

  Future<Food> updateFood(Food food) async {
    _validateFood(food);

    final db = await _open();

    await db.transaction((txn) async {
      await _ensureUser(txn);

      final exists = await txn.query(
        'foods',
        columns: ['id'],
        where: 'id = ? AND user_id = ?',
        whereArgs: [food.id, userId],
        limit: 1,
      );

      if (exists.isEmpty) {
        throw StateError('Không tìm thấy món ăn.');
      }

      final used = await txn.query(
        'meal_details',
        columns: ['id'],
        where: 'food_id = ?',
        whereArgs: [food.id],
        limit: 1,
      );

      if (used.isNotEmpty) {
        throw StateError(
          'Món ăn đã có trong nhật ký. Không thể sửa để tránh làm thay đổi '
          'dữ liệu dinh dưỡng của những ngày trước.',
        );
      }

      final duplicate = await txn.query(
        'foods',
        columns: ['id'],
        where: 'user_id = ? AND id <> ? AND name = ? COLLATE NOCASE',
        whereArgs: [userId, food.id, food.name.trim()],
        limit: 1,
      );

      if (duplicate.isNotEmpty) {
        throw StateError('Tên món ăn đã tồn tại.');
      }

      await txn.update(
        'foods',
        food.toMap()..remove('user_id'),
        where: 'id = ? AND user_id = ?',
        whereArgs: [food.id, userId],
      );
    });

    return food;
  }

  Future<void> deleteFood(int foodId) async {
    final db = await _open();

    await db.transaction((txn) async {
      final exists = await txn.query(
        'foods',
        columns: ['id'],
        where: 'id = ? AND user_id = ?',
        whereArgs: [foodId, userId],
        limit: 1,
      );

      if (exists.isEmpty) {
        throw StateError('Không tìm thấy món ăn.');
      }

      final used = await txn.query(
        'meal_details',
        columns: ['id'],
        where: 'food_id = ?',
        whereArgs: [foodId],
        limit: 1,
      );

      if (used.isNotEmpty) {
        throw StateError('Không thể xóa món đã được ghi nhận trong nhật ký.');
      }

      await txn.delete(
        'foods',
        where: 'id = ? AND user_id = ?',
        whereArgs: [foodId, userId],
      );
    });
  }

  Future<Meal> addMeal({
    required String mealType,
    required int foodId,
    required double quantity,
    DateTime? mealDate,
  }) async {
    _validateQuantity(quantity);

    final type = mealTypeToDatabase(mealType);
    final date = mealDate ?? DateTime.now();

    final db = await _open();

    final mealId = await db.transaction((txn) async {
      await _ensureUser(txn);

      final foodRows = await txn.query(
        'foods',
        columns: ['id'],
        where: 'id = ? AND user_id = ?',
        whereArgs: [foodId, userId],
        limit: 1,
      );

      if (foodRows.isEmpty) {
        throw StateError('Món ăn không thuộc tài khoản hiện tại.');
      }

      final id = await txn.insert('meals', {
        'user_id': userId,
        'meal_type': type,
        'meal_date': date.toIso8601String(),
      });

      await txn.insert('meal_details', {
        'meal_id': id,
        'food_id': foodId,
        'quantity': quantity,
      });

      return id;
    });

    return Meal(
      id: mealId,
      userId: userId,
      mealType: mealTypeFromDatabase(type),
      mealDate: date,
    );
  }

  Future<Meal> addRecognizedMeal({
    required String mealType,
    required List<Food> recognizedFoods,
    DateTime? mealDate,
  }) async {
    if (recognizedFoods.isEmpty) {
      throw ArgumentError('Không có món ăn để lưu.');
    }

    if (recognizedFoods.length > 20) {
      throw ArgumentError('Một lần chỉ lưu tối đa 20 món.');
    }

    for (final food in recognizedFoods) {
      _validateFood(food);
    }

    final type = mealTypeToDatabase(mealType);
    final date = mealDate ?? DateTime.now();

    final db = await _open();

    final mealId = await db.transaction((txn) async {
      await _ensureUser(txn);

      final id = await txn.insert('meals', {
        'user_id': userId,
        'meal_type': type,
        'meal_date': date.toIso8601String(),
      });

      for (final food in recognizedFoods) {
        final foodId = await txn.insert('foods', food.toMap());

        await txn.insert('meal_details', {
          'meal_id': id,
          'food_id': foodId,
          'quantity': 1.0,
        });
      }

      return id;
    });

    return Meal(
      id: mealId,
      userId: userId,
      mealType: mealTypeFromDatabase(type),
      mealDate: date,
    );
  }

  Future<Meal> updateMeal({
    required int mealId,
    required String mealType,
    required DateTime mealDate,
  }) async {
    final type = mealTypeToDatabase(mealType);
    final db = await _open();

    final changed = await db.update(
      'meals',
      {'meal_type': type, 'meal_date': mealDate.toIso8601String()},
      where: 'id = ? AND user_id = ?',
      whereArgs: [mealId, userId],
    );

    if (changed != 1) {
      throw StateError('Bữa ăn không tồn tại hoặc không thuộc tài khoản.');
    }

    return Meal(
      id: mealId,
      userId: userId,
      mealType: mealTypeFromDatabase(type),
      mealDate: mealDate,
    );
  }

  Future<void> updateMealQuantity({
    required int mealId,
    required int detailId,
    required double quantity,
  }) async {
    _validateQuantity(quantity);

    final db = await _open();

    final changed = await db.rawUpdate(
      '''
      UPDATE meal_details SET quantity = ?
      WHERE id = ? AND meal_id = ? AND EXISTS (
        SELECT 1 FROM meals WHERE meals.id = meal_details.meal_id
          AND meals.user_id = ?
      )
      ''',
      [quantity, detailId, mealId, userId],
    );

    if (changed != 1) {
      throw StateError('Không tìm thấy chi tiết bữa ăn.');
    }
  }

  Future<void> deleteMeal(int mealId) async {
    final db = await _open();

    final deleted = await db.delete(
      'meals',
      where: 'id = ? AND user_id = ?',
      whereArgs: [mealId, userId],
    );

    if (deleted != 1) {
      throw StateError('Bữa ăn không tồn tại hoặc không thuộc tài khoản.');
    }
  }

  Future<void> updateDietMode(String mode) async {
    final value = dietModeToDatabase(mode);
    final db = await _open();

    await db.transaction((txn) async {
      await _ensureUser(txn);

      await txn.update(
        'user_settings',
        {'diet_mode': value},
        where: 'user_id = ?',
        whereArgs: [userId],
      );
    });
  }
}
