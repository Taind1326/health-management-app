
import test from 'node:test';
import assert from 'node:assert/strict';

import { validateAnalysisData } from '../nutrition_validation.js';

const validFood = (overrides = {}) => ({
  name: 'Sữa chua',
  portion_grams: 100,
  calories_kcal: 95,
  protein_g: 4.5,
  carbs_g: 12,
  fat_g: 3.2,
  ...overrides,
});

test('accepts a valid AI response and trims text fields', () => {
  const result = validateAnalysisData({
    note: '  Ước tính từ ảnh.  ',
    foods: [validFood({ name: '  Sữa chua  ' })],
  });

  assert.equal(result.note, 'Ước tính từ ảnh.');
  assert.equal(result.foods[0].name, 'Sữa chua');
  assert.equal(result.foods[0].calories_kcal, 95);
});

test('accepts explicit zero nutrition values and an empty foods list', () => {
  const result = validateAnalysisData({
    note: 'Không nhận diện được món ăn.',
    foods: [
      validFood({
        calories_kcal: 0,
        protein_g: 0,
        carbs_g: 0,
        fat_g: 0,
      }),
    ],
  });

  assert.equal(result.foods[0].calories_kcal, 0);
  assert.deepEqual(
    validateAnalysisData({ note: 'Không có món ăn.', foods: [] }).foods,
    [],
  );
});

test('rejects an invalid root value or a missing foods array', () => {
  for (const invalid of [null, [], 'json', 1]) {
    assert.throws(() => validateAnalysisData(invalid), /đối tượng JSON/);
  }

  assert.throws(
    () => validateAnalysisData({ note: 'Hợp lệ' }),
    /foods không hợp lệ hoặc bị thiếu/,
  );

  assert.throws(
    () => validateAnalysisData({ note: 'Hợp lệ', foods: {} }),
    /foods không hợp lệ hoặc bị thiếu/,
  );
});

test('rejects missing, non-string or overlong AI notes', () => {
  for (const payload of [
    { foods: [] },
    { note: null, foods: [] },
    { note: 123, foods: [] },
    { note: 'x'.repeat(501), foods: [] },
  ]) {
    assert.throws(() => validateAnalysisData(payload), /Ghi chú AI/);
  }
});

test('rejects too many foods and invalid food objects', () => {
  assert.throws(
    () => validateAnalysisData({
      note: '',
      foods: Array.from({ length: 21 }, (_, index) =>
        validFood({ name: `Món ${index}` }),
      ),
    }),
    /tối đa 20 món/,
  );

  for (const food of [null, [], 'Sữa chua']) {
    assert.throws(
      () => validateAnalysisData({ note: '', foods: [food] }),
      /Thông tin món thứ 1 không hợp lệ/,
    );
  }
});

test('rejects missing, invalid and overlong food names', () => {
  for (const food of [
    validFood({ name: undefined }),
    validFood({ name: null }),
    validFood({ name: 123 }),
    validFood({ name: '   ' }),
    validFood({ name: 'x'.repeat(101) }),
  ]) {
    assert.throws(
      () => validateAnalysisData({ note: '', foods: [food] }),
      /tên|Tên món/,
    );
  }
});

test('rejects missing or invalid values for every required numeric field', () => {
  const fields = [
    'portion_grams',
    'calories_kcal',
    'protein_g',
    'carbs_g',
    'fat_g',
  ];

  for (const field of fields) {
    const missing = validFood();
    delete missing[field];

    assert.throws(
      () => validateAnalysisData({ note: '', foods: [missing] }),
      new RegExp(`thiếu trường ${field}`),
    );

    for (const value of [
      null,
      '10',
      -1,
      Number.NaN,
      Infinity,
      -Infinity,
    ]) {
      assert.throws(
        () => validateAnalysisData({
          note: '',
          foods: [validFood({ [field]: value })],
        }),
        new RegExp(`thiếu trường ${field}|Trường ${field}`),
      );
    }
  }
});

test('enforces field-specific upper limits and positive portion size', () => {
  const overLimitCases = [
    ['portion_grams', 10001],
    ['calories_kcal', 100001],
    ['protein_g', 10001],
    ['carbs_g', 10001],
    ['fat_g', 10001],
  ];

  for (const [field, value] of overLimitCases) {
    assert.throws(
      () => validateAnalysisData({
        note: '',
        foods: [validFood({ [field]: value })],
      }),
      new RegExp(`thiếu trường ${field}|Trường ${field}`),
    );
  }

  assert.throws(
    () => validateAnalysisData({
      note: '',
      foods: [validFood({ portion_grams: 0 })],
    }),
    /Khối lượng món thứ 1 phải lớn hơn 0/,
  );
});

test('accepts exact numeric upper boundaries', () => {
  const result = validateAnalysisData({
    note: '',
    foods: [
      validFood({
        portion_grams: 10000,
        calories_kcal: 100000,
        protein_g: 10000,
        carbs_g: 10000,
        fat_g: 10000,
      }),
    ],
  });

  assert.equal(result.foods[0].portion_grams, 10000);
  assert.equal(result.foods[0].calories_kcal, 100000);
});
