import 'package:flutter_test/flutter_test.dart';
import 'package:health_app/services/nutrition_ai_parser.dart';

void main() {
  const parser = NutritionAiParser();

  Map<String, dynamic> validFood({
    Object? calories = 0,
    Object? protein = 0,
    Object? carbs = 0,
    Object? fat = 0,
    Object? portion = 100,
  }) {
    return {
      'name': 'Sữa chua',
      'portion_grams': portion,
      'calories_kcal': calories,
      'protein_g': protein,
      'carbs_g': carbs,
      'fat_g': fat,
    };
  }

  test('accepts explicit zero values but preserves them as zero', () {
    final result = parser.parseResponse(
      {
        'note': 'Ước tính từ ảnh.',
        'foods': [validFood()],
      },
      userId: 12,
    );

    expect(result.foods.single.userId, 12);
    expect(result.foods.single.calories, 0);
    expect(result.foods.single.protein, 0);
    expect(result.foods.single.carb, 0);
    expect(result.foods.single.fat, 0);
    expect(result.foods.single.portionGrams, 100);
  });

  test('rejects missing numeric field instead of defaulting it to zero', () {
    final food = validFood()..remove('carbs_g');

    expect(
      () => parser.parseResponse(
        {
          'note': '',
          'foods': [food],
        },
        userId: 1,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects null, string, negative, non-finite, and over-limit values', () {
    for (final invalid in <Object?>[
      null,
      '0',
      -1,
      double.nan,
      double.infinity,
      100001,
    ]) {
      expect(
        () => parser.parseResponse(
          {
            'note': '',
            'foods': [
              validFood(calories: invalid),
            ],
          },
          userId: 1,
        ),
        throwsA(isA<FormatException>()),
      );
    }
  });

  test('rejects an excessively long AI note', () {
    expect(
      () => parser.parseResponse(
        {
          'note': List<String>.filled(501, 'x').join(),
          'foods': [],
        },
        userId: 1,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects zero portion, missing foods, and missing note', () {
    expect(
      () => parser.parseResponse(
        {
          'note': '',
          'foods': [
            validFood(portion: 0),
          ],
        },
        userId: 1,
      ),
      throwsA(isA<FormatException>()),
    );

    expect(
      () => parser.parseResponse(
        {'note': ''},
        userId: 1,
      ),
      throwsA(isA<FormatException>()),
    );

    expect(
      () => parser.parseResponse(
        {'foods': []},
        userId: 1,
      ),
      throwsA(isA<FormatException>()),
    );
  });
}