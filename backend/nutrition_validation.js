const MAX_FOODS = 20;
const MAX_NAME_LENGTH = 100;
const MAX_NOTE_LENGTH = 500;
const MAX_PORTION_GRAMS = 10000;
const MAX_CALORIES = 100000;
const MAX_MACRO_GRAMS = 10000;

function validateAnalysisData(data) {
  if (data === null || typeof data !== 'object' || Array.isArray(data)) {
    throw new Error('Kết quả AI không phải đối tượng JSON hợp lệ.');
  }

  if (!Array.isArray(data.foods)) {
    throw new Error('Danh sách foods không hợp lệ hoặc bị thiếu.');
  }

  if (data.foods.length > MAX_FOODS) {
    throw new Error(`AI chỉ được trả về tối đa ${MAX_FOODS} món.`);
  }

  if (typeof data.note !== 'string' || data.note.length > MAX_NOTE_LENGTH) {
    throw new Error('Ghi chú AI không hợp lệ hoặc vượt giới hạn.');
  }

  const foods = data.foods.map((food, index) => {
    const number = index + 1;

    if (food === null || typeof food !== 'object' || Array.isArray(food)) {
      throw new Error(`Thông tin món thứ ${number} không hợp lệ.`);
    }

    if (typeof food.name !== 'string') {
      throw new Error(`Món thứ ${number} thiếu tên dạng chuỗi.`);
    }

    const name = food.name.trim();

    if (!name || name.length > MAX_NAME_LENGTH) {
      throw new Error(
        `Tên món thứ ${number} phải có từ 1 đến ${MAX_NAME_LENGTH} ký tự.`,
      );
    }

    const limits = {
      portion_grams: MAX_PORTION_GRAMS,
      calories_kcal: MAX_CALORIES,
      protein_g: MAX_MACRO_GRAMS,
      carbs_g: MAX_MACRO_GRAMS,
      fat_g: MAX_MACRO_GRAMS,
    };

    const values = {};

    for (const [field, maximum] of Object.entries(limits)) {
      if (!Object.prototype.hasOwnProperty.call(food, field) || food[field] === null) {
        throw new Error(`Món thứ ${number} thiếu trường ${field}.`);
      }

      const value = food[field];

      if (
        typeof value !== 'number' ||
        !Number.isFinite(value) ||
        value < 0 ||
        value > maximum
      ) {
        throw new Error(
          `Trường ${field} của món thứ ${number} phải là số hữu hạn từ 0 đến ${maximum}.`,
        );
      }

      values[field] = value;
    }

    if (values.portion_grams <= 0) {
      throw new Error(
        `Khối lượng món thứ ${number} phải lớn hơn 0.`,
      );
    }

    return {
      name,
      portion_grams: values.portion_grams,
      calories_kcal: values.calories_kcal,
      protein_g: values.protein_g,
      carbs_g: values.carbs_g,
      fat_g: values.fat_g,
    };
  });

  return {
    foods,
    note: data.note.trim(),
  };
}

export { validateAnalysisData };