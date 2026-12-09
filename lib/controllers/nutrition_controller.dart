import 'package:flutter/foundation.dart';

import '../models/food.dart';
import '../models/meal.dart';
import '../models/meal_detail.dart';
import '../repositories/nutrition_repository.dart';
import '../services/auth_service.dart';

/// Controller phân hệ Dinh dưỡng. Repository/SQLite là nguồn dữ liệu chính.
class NutritionController extends ChangeNotifier {
  NutritionController._internal()
    : _repositoryFactory = _createRepository,
      _now = DateTime.now;

  static final NutritionController _instance = NutritionController._internal();

  factory NutritionController() => _instance;

  NutritionController.forTesting(
    NutritionRepository repository, {
    DateTime Function()? now,
  }) : _repositoryFactory = _createTestingRepository(repository),
       _now = now ?? DateTime.now;

  static NutritionRepository _createRepository(int userId) {
    return NutritionRepository(userId);
  }

  static NutritionRepository Function(int) _createTestingRepository(
    NutritionRepository repository,
  ) {
    return (int userId) {
      return repository;
    };
  }

  final NutritionRepository Function(int userId) _repositoryFactory;
  final DateTime Function() _now;

  NutritionRepository? _repository;

  int? _userId;
  bool _isLoading = false;
  String? _errorMessage;
  String? _refreshWarning;
  DateTime? _loadedDate;

  List<Food> _foods = [];
  List<Meal> _todayMeals = [];
  List<MealDetail> _mealDetails = [];

  String _selectedDietMode = 'Ăn uống cân bằng';

  static const double maxMealQuantity = 100;
  static const int maxFoodNameLength = 100;
  static const double maxCalories = 100000;
  static const double maxMacroGrams = 10000;
  static const double maxPortionGrams = 10000;
  static const int maxRecognizedFoods = 20;

  int? get currentUserId => _userId;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  String? get refreshWarning => _refreshWarning;
  DateTime? get loadedDate => _loadedDate;
  String get selectedDietMode => _selectedDietMode;

  List<Food> get foods => List.unmodifiable(_foods);
  List<Meal> get todayMeals => List.unmodifiable(_todayMeals);
  List<MealDetail> get mealDetails => List.unmodifiable(_mealDetails);

  int _resolveUserId([int? userId]) {
    final resolved = userId ?? AuthService().currentUser?.id;

    if (resolved == null || resolved <= 0) {
      throw StateError(
        'Không tìm thấy tài khoản đăng nhập. Vui lòng đăng nhập lại.',
      );
    }

    return resolved;
  }

  DateTime _today() {
    final current = _now();

    return DateTime(current.year, current.month, current.day);
  }

  bool _sameDay(DateTime? first, DateTime second) {
    return first != null &&
        first.year == second.year &&
        first.month == second.month &&
        first.day == second.day;
  }

  Future<void> ensureLoaded({bool force = false, int? userId}) async {
    final uid = _resolveUserId(userId);
    final today = _today();

    if (!force &&
        _userId == uid &&
        _sameDay(_loadedDate, today) &&
        _errorMessage == null) {
      return;
    }

    await loadForUser(uid);
  }

  Future<void> loadForUser(int userId) async {
    if (userId <= 0) {
      throw ArgumentError('User ID không hợp lệ.');
    }

    final changedUser = _userId != userId;

    _isLoading = true;
    _errorMessage = null;
    _refreshWarning = null;

    if (changedUser) {
      _userId = null;
      _loadedDate = null;
      _foods = [];
      _todayMeals = [];
      _mealDetails = [];
      _selectedDietMode = 'Ăn uống cân bằng';
      _repository = null;
    }

    notifyListeners();

    try {
      final repository = _repositoryFactory(userId);

      final snapshot = await repository.fetchSnapshot(date: _now());

      _repository = repository;
      _userId = userId;
      _foods = snapshot.foods;
      _todayMeals = snapshot.meals;
      _mealDetails = snapshot.details;

      _selectedDietMode = NutritionRepository.dietModeFromDatabase(
        snapshot.dietMode,
      );

      _loadedDate = _today();
    } catch (e) {
      _errorMessage = e.toString();
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  NutritionRepository get _activeRepository {
    final repository = _repository;

    if (_userId == null || repository == null) {
      throw StateError(
        'NutritionController chưa được khởi tạo cho tài khoản hiện tại.',
      );
    }

    return repository;
  }

  int get _requiredUserId {
    final userId = _userId;

    if (userId == null || userId <= 0 || _repository == null) {
      throw StateError(
        'NutritionController chưa được khởi tạo cho tài khoản hiện tại.',
      );
    }

    return userId;
  }

  Future<void> _refreshAfterSuccessfulWrite(int userId) async {
    // Không đổi dữ liệu hiển thị nếu tài khoản đã chuyển
    // trong lúc ghi SQLite.
    if (_userId != userId) return;

    try {
      await loadForUser(userId);
      _refreshWarning = null;
    } catch (_) {
      // DB đã ghi thành công: không ném lỗi trở lại View
      // và không khiến người dùng nhấn Lưu lần nữa.
      _refreshWarning =
          'Dữ liệu đã lưu thành công nhưng chưa tải lại được. '
          'Hãy làm mới màn hình; không cần lưu lại lần nữa.';

      notifyListeners();
    }
  }

  Food? foodById(int id) {
    for (final food in _foods) {
      if (food.id == id) return food;
    }

    return null;
  }

  List<MealDetail> detailsForMeal(int mealId) {
    return _mealDetails
        .where((detail) => detail.mealId == mealId)
        .toList(growable: false);
  }

  Map<String, double> get dailyNutritionTargets {
    switch (_selectedDietMode) {
      case 'Giảm cân':
        return {'Calo': 1800, 'Protein': 100, 'Carb': 200, 'Chất béo': 60};

      case 'Tăng cơ':
        return {'Calo': 2500, 'Protein': 130, 'Carb': 300, 'Chất béo': 80};

      case 'Ăn chay':
      case 'Ăn uống cân bằng':
      default:
        return {'Calo': 2000, 'Protein': 75, 'Carb': 275, 'Chất béo': 65};
    }
  }

  double _nutrientForMeal(Meal meal, double Function(Food) selector) {
    var total = 0.0;

    for (final detail in detailsForMeal(meal.id)) {
      final food = foodById(detail.foodId);

      if (food == null) continue;

      final contribution = selector(food) * detail.quantity;

      if (!contribution.isFinite) {
        throw StateError('Kết quả tính dinh dưỡng không hợp lệ.');
      }

      total += contribution;

      if (!total.isFinite) {
        throw StateError('Tổng dinh dưỡng vượt giới hạn tính toán.');
      }
    }

    return total;
  }

  double caloriesForMeal(Meal meal) {
    return _nutrientForMeal(meal, (food) => food.calories);
  }

  double _totalToday(double Function(Food) selector) {
    var total = 0.0;

    for (final meal in _todayMeals) {
      total += _nutrientForMeal(meal, selector);

      if (!total.isFinite) {
        throw StateError('Tổng dinh dưỡng trong ngày không hợp lệ.');
      }
    }

    return total;
  }

  double get totalCaloriesToday {
    return _totalToday((food) => food.calories);
  }

  double get totalProteinToday {
    return _totalToday((food) => food.protein);
  }

  double get totalCarbToday {
    return _totalToday((food) => food.carb);
  }

  double get totalFatToday {
    return _totalToday((food) => food.fat);
  }

  Map<String, double> get todayNutritionValues {
    return {
      'Calo': totalCaloriesToday,
      'Protein': totalProteinToday,
      'Carb': totalCarbToday,
      'Chất béo': totalFatToday,
    };
  }

  Map<String, double> get exceededNutritionToday {
    final targets = dailyNutritionTargets;
    final actual = todayNutritionValues;

    return {
      for (final entry in actual.entries)
        if (entry.value > targets[entry.key]!) entry.key: entry.value,
    };
  }

  void _validateFoodInput({
    required String name,
    required double calories,
    required double protein,
    required double carb,
    required double fat,
    double? portionGrams,
  }) {
    final cleanName = name.trim();

    if (cleanName.isEmpty || cleanName.length > maxFoodNameLength) {
      throw ArgumentError(
        'Tên món ăn phải có từ 1 đến $maxFoodNameLength ký tự.',
      );
    }

    final values = [calories, protein, carb, fat];

    if (values.any((value) => !value.isFinite || value < 0)) {
      throw ArgumentError(
        'Thông tin dinh dưỡng phải là số hữu hạn và không âm.',
      );
    }

    if (calories > maxCalories ||
        protein > maxMacroGrams ||
        carb > maxMacroGrams ||
        fat > maxMacroGrams) {
      throw ArgumentError('Giá trị dinh dưỡng vượt giới hạn cho phép.');
    }

    if (portionGrams != null &&
        (!portionGrams.isFinite ||
            portionGrams <= 0 ||
            portionGrams > maxPortionGrams)) {
      throw ArgumentError(
        'Khối lượng khẩu phần phải lớn hơn 0 '
        'và không quá $maxPortionGrams g.',
      );
    }
  }

  Future<Food> addFood({
    required String name,
    required double calories,
    required double protein,
    required double carb,
    required double fat,
    double? portionGrams,
  }) async {
    final uid = _requiredUserId;

    _validateFoodInput(
      name: name,
      calories: calories,
      protein: protein,
      carb: carb,
      fat: fat,
      portionGrams: portionGrams,
    );

    final repository = _activeRepository;

    final food = await repository.addFood(
      Food(
        id: 0,
        userId: uid,
        name: name.trim(),
        calories: calories,
        protein: protein,
        carb: carb,
        fat: fat,
        portionGrams: portionGrams,
      ),
    );

    if (_userId == uid && identical(_repository, repository)) {
      _foods = [..._foods, food]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

      notifyListeners();
    }

    await _refreshAfterSuccessfulWrite(uid);

    return food;
  }

  Future<Food> updateFood({
    required int foodId,
    required String name,
    required double calories,
    required double protein,
    required double carb,
    required double fat,
    double? portionGrams,
  }) async {
    final uid = _requiredUserId;

    _validateFoodInput(
      name: name,
      calories: calories,
      protein: protein,
      carb: carb,
      fat: fat,
      portionGrams: portionGrams,
    );

    final repository = _activeRepository;

    final food = await repository.updateFood(
      Food(
        id: foodId,
        userId: uid,
        name: name.trim(),
        calories: calories,
        protein: protein,
        carb: carb,
        fat: fat,
        portionGrams: portionGrams,
      ),
    );

    if (_userId == uid && identical(_repository, repository)) {
      _foods = _foods.map((item) => item.id == food.id ? food : item).toList();

      notifyListeners();
    }

    await _refreshAfterSuccessfulWrite(uid);

    return food;
  }

  Future<void> deleteFood(int foodId) async {
    final uid = _requiredUserId;
    final repository = _activeRepository;

    await repository.deleteFood(foodId);

    if (_userId == uid && identical(_repository, repository)) {
      _foods = _foods.where((food) => food.id != foodId).toList();
      notifyListeners();
    }

    await _refreshAfterSuccessfulWrite(uid);
  }

  Future<Meal> addMeal({
    required String mealType,
    required int foodId,
    required double quantity,
    DateTime? mealDate,
  }) async {
    final uid = _requiredUserId;

    if (!quantity.isFinite || quantity <= 0 || quantity > maxMealQuantity) {
      throw ArgumentError(
        'Số khẩu phần phải lớn hơn 0 '
        'và không vượt quá $maxMealQuantity.',
      );
    }

    final meal = await _activeRepository.addMeal(
      mealType: mealType,
      foodId: foodId,
      quantity: quantity,
      mealDate: mealDate,
    );

    await _refreshAfterSuccessfulWrite(uid);

    return meal;
  }

  Future<Meal> addRecognizedMeal({
    required String mealType,
    required List<Food> recognizedFoods,
    DateTime? mealDate,
  }) async {
    final uid = _requiredUserId;

    if (recognizedFoods.isEmpty ||
        recognizedFoods.length > maxRecognizedFoods) {
      throw ArgumentError(
        'Số món ăn cần lưu phải từ 1 đến $maxRecognizedFoods.',
      );
    }

    for (final food in recognizedFoods) {
      if (food.userId != uid) {
        throw StateError('Món ăn không thuộc tài khoản hiện tại.');
      }

      _validateFoodInput(
        name: food.name,
        calories: food.calories,
        protein: food.protein,
        carb: food.carb,
        fat: food.fat,
        portionGrams: food.portionGrams,
      );
    }

    final meal = await _activeRepository.addRecognizedMeal(
      mealType: mealType,
      recognizedFoods: recognizedFoods,
      mealDate: mealDate,
    );

    await _refreshAfterSuccessfulWrite(uid);

    return meal;
  }

  Future<Meal> updateMeal({
    required int mealId,
    required String mealType,
    required DateTime mealDate,
  }) async {
    final uid = _requiredUserId;
    final repository = _activeRepository;

    final updatedMeal = await repository.updateMeal(
      mealId: mealId,
      mealType: mealType,
      mealDate: mealDate,
    );

    if (_userId == uid && identical(_repository, repository)) {
      await _refreshAfterSuccessfulWrite(uid);
    }

    return updatedMeal;
  }

  Future<void> updateMealQuantity({
    required int mealId,
    required int detailId,
    required double quantity,
  }) async {
    final uid = _requiredUserId;

    if (!quantity.isFinite || quantity <= 0 || quantity > maxMealQuantity) {
      throw ArgumentError(
        'Số khẩu phần phải lớn hơn 0 '
        'và không vượt quá $maxMealQuantity.',
      );
    }

    await _activeRepository.updateMealQuantity(
      mealId: mealId,
      detailId: detailId,
      quantity: quantity,
    );

    await _refreshAfterSuccessfulWrite(uid);
  }

  Future<void> deleteMeal(int mealId) async {
    final uid = _requiredUserId;

    await _activeRepository.deleteMeal(mealId);

    await _refreshAfterSuccessfulWrite(uid);
  }

  Future<MealDaySnapshot> loadMealsForDate(DateTime date) {
    return _activeRepository.fetchMealsForDate(date);
  }

  Future<void> updateDietMode(String mode) async {
    final uid = _requiredUserId;
    final repository = _activeRepository;

    await repository.updateDietMode(mode);

    if (_userId != uid || !identical(_repository, repository)) {
      return;
    }

    _selectedDietMode = NutritionRepository.dietModeFromDatabase(
      NutritionRepository.dietModeToDatabase(mode),
    );

    notifyListeners();
  }

  Future<void> refresh() async {
    await loadForUser(_resolveUserId());
  }
}
