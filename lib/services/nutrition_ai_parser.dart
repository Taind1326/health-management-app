import '../models/food.dart';

/// Kết quả đã được kiểm tra kiểu và giới hạn
/// từ API nhận diện món ăn.
class NutritionAiResult {
  final List<Food> foods;
  final String note;

  const NutritionAiResult({
    required this.foods,
    required this.note,
  });
}

/// Chuyển JSON của Backend thành Food;
/// không tự thay dữ liệu thiếu bằng 0.
class NutritionAiParser {
  static const int maxFoods = 20;
  static const int maxNameLength = 100;
  static const int maxNoteLength = 500;

  static const double maxPortionGrams = 10000;
  static const double maxCalories = 100000;
  static const double maxMacroGrams = 10000;

  const NutritionAiParser();

  NutritionAiResult parseResponse(
    Map<String, dynamic> data, {
    required int userId,
  }) {
    if (userId <= 0) {
      throw ArgumentError('User ID không hợp lệ.');
    }

    if (!data.containsKey('note') || data['note'] is! String) {
      throw const FormatException(
        'Kết quả AI thiếu ghi chú hợp lệ.',
      );
    }

    if ((data['note'] as String).length > maxNoteLength) {
      throw FormatException(
        'Ghi chú AI vượt quá $maxNoteLength ký tự.',
      );
    }

    if (!data.containsKey('foods')) {
      throw const FormatException(
        'Kết quả AI thiếu danh sách foods.',
      );
    }

    return NutritionAiResult(
      foods: _parseFoods(data['foods'], userId),
      note: (data['note'] as String).trim(),
    );
  }

  List<Food> _parseFoods(dynamic rawFoods, int userId) {
    if (rawFoods is! List) {
      throw const FormatException(
        'Danh sách foods không hợp lệ.',
      );
    }

    if (rawFoods.length > maxFoods) {
      throw FormatException(
        'AI trả về quá $maxFoods món ăn.',
      );
    }

    final foods = <Food>[];

    for (var index = 0; index < rawFoods.length; index++) {
      final itemNumber = index + 1;
      final raw = rawFoods[index];

      if (raw is! Map) {
        throw FormatException(
          'Thông tin món thứ $itemNumber không hợp lệ.',
        );
      }

      final item = Map<String, dynamic>.from(raw);

      if (!item.containsKey('name') || item['name'] is! String) {
        throw FormatException(
          'Món thứ $itemNumber thiếu tên hợp lệ.',
        );
      }

      final name = (item['name'] as String).trim();

      if (name.isEmpty || name.length > maxNameLength) {
        throw FormatException(
          'Tên món thứ $itemNumber phải có từ 1 '
          'đến $maxNameLength ký tự.',
        );
      }

      final portion = _requiredNumber(
        item,
        'portion_grams',
        itemNumber,
        maxPortionGrams,
      );

      if (portion <= 0) {
        throw FormatException(
          'Khối lượng món thứ $itemNumber phải lớn hơn 0.',
        );
      }

      final calories = _requiredNumber(
        item,
        'calories_kcal',
        itemNumber,
        maxCalories,
      );

      final protein = _requiredNumber(
        item,
        'protein_g',
        itemNumber,
        maxMacroGrams,
      );

      final carbs = _requiredNumber(
        item,
        'carbs_g',
        itemNumber,
        maxMacroGrams,
      );

      final fat = _requiredNumber(
        item,
        'fat_g',
        itemNumber,
        maxMacroGrams,
      );

      foods.add(
        Food(
          id: 0,
          userId: userId,
          name: name,
          calories: calories,
          protein: protein,
          carb: carbs,
          fat: fat,
          portionGrams: portion,
        ),
      );
    }

    return foods;
  }

  double _requiredNumber(
    Map<String, dynamic> item,
    String key,
    int itemNumber,
    double maximum,
  ) {
    if (!item.containsKey(key) || item[key] == null) {
      throw FormatException(
        'Món thứ $itemNumber thiếu trường $key.',
      );
    }

    final raw = item[key];

    if (raw is! num) {
      throw FormatException(
        'Trường $key của món thứ $itemNumber không phải kiểu số.',
      );
    }

    final value = raw.toDouble();

    if (!value.isFinite || value < 0 || value > maximum) {
      throw FormatException(
        'Trường $key của món thứ $itemNumber phải là số hữu hạn '
        'từ 0 đến $maximum.',
      );
    }

    return value;
  }
}