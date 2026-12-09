/// Định dạng số liệu dinh dưỡng; không biến NaN/Infinity
/// thành văn bản khó hiểu.
String formatNutritionValue(double value) {
  if (!value.isFinite) return 'Không hợp lệ';

  if (value.abs() < 9007199254740991 &&
      value == value.roundToDouble()) {
    return value.toInt().toString();
  }

  return value.toStringAsFixed(1);
}