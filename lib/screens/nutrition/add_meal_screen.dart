import 'package:flutter/material.dart';

import '../../controllers/nutrition_controller.dart';
import '../../models/food.dart';
import '../../services/auth_service.dart';
import '../../utils/nutrition_format.dart';
import '../../widgets/aurora_page.dart';
import '../../widgets/tv1_glass_widgets.dart';
import 'add_food_screen.dart';

class AddMealScreen extends StatefulWidget {
  const AddMealScreen({super.key});

  @override
  State<AddMealScreen> createState() => _AddMealScreenState();
}

class _AddMealScreenState extends State<AddMealScreen> {
  static const double _maxQuantity =
      NutritionController.maxMealQuantity;

  final NutritionController controller = NutritionController();

  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  final TextEditingController _quantityController =
      TextEditingController(text: '1');

  final List<String> _mealTypes = [
    'Bữa sáng',
    'Bữa trưa',
    'Bữa tối',
    'Bữa phụ',
  ];

  String _selectedMealType = 'Bữa sáng';
  int? _selectedFoodId;

  bool _loading = true;
  bool _saving = false;

  String? _error;

  List<Food> get _foods => controller.foods;

  Food? get _selectedFood {
    return _selectedFoodId == null
        ? null
        : controller.foodById(_selectedFoodId!);
  }

  double? get _parsedQuantity {
    return double.tryParse(
      _quantityController.text.trim().replaceAll(',', '.'),
    );
  }

  double get _quantity {
    final value = _parsedQuantity;

    if (value == null ||
        !value.isFinite ||
        value <= 0 ||
        value > _maxQuantity) {
      return 0;
    }

    return value;
  }

  @override
  void initState() {
    super.initState();

    controller.addListener(_onChanged);
    _initialize();
  }

  @override
  void dispose() {
    controller.removeListener(_onChanged);
    _quantityController.dispose();

    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _initialize() async {
    try {
      final userId = AuthService().currentUser?.id;

      if (userId == null) {
        throw StateError(
          'Không tìm thấy tài khoản đăng nhập.',
        );
      }

      await controller.ensureLoaded(userId: userId);

      if (!mounted) return;

      setState(() {
        _selectedFoodId ??= _foods.isEmpty ? null : _foods.first.id;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _loading = false;
        _error = errorText(e);
      });
    }
  }

  Future<void> _addFoodManually() async {
    final result = await Navigator.push<Food>(
      context,
      MaterialPageRoute<Food>(
        builder: (_) => const AddFoodScreen(),
      ),
    );

    if (!mounted || result == null) return;

    setState(() {
      _selectedFoodId = result.id;
    });
  }

  Future<void> _saveMeal() async {
    if (_saving || !_formKey.currentState!.validate()) return;

    final selectedFood = _selectedFood;

    if (selectedFood == null) {
      setState(() {
        _error = 'Vui lòng chọn món ăn.';
      });
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await controller.addMeal(
        mealType: _selectedMealType,
        foodId: selectedFood.id,
        quantity: _quantity,
      );

      if (!mounted) return;

      final warning = controller.refreshWarning;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            warning == null
                ? 'Đã lưu bữa ăn vào SQLite.'
                : 'Đã lưu bữa ăn. $warning',
          ),
        ),
      );

      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _saving = false;
        _error = errorText(e);
      });
    }
  }

  Widget _buildFoodSelector() {
    if (_foods.isEmpty) {
      return Tv1GlassCard(
        child: Column(
          children: [
            const Text('Danh sách món ăn đang trống.'),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _saving ? null : _addFoodManually,
              icon: const Icon(Icons.add),
              label: const Text('Thêm món ăn'),
            ),
          ],
        ),
      );
    }

    return DropdownButtonFormField<int>(
      value: _selectedFoodId,
      isExpanded: true,
      decoration: Tv1GlassTheme.inputDecoration(
        labelText: 'Món ăn',
      ),
      dropdownColor: const Color(0xFF312E81),
      items: _foods.map((food) {
        return DropdownMenuItem<int>(
          value: food.id,
          child: Text(food.name),
        );
      }).toList(),
      onChanged: _saving
          ? null
          : (value) {
              setState(() {
                _selectedFoodId = value;
              });
            },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const AuroraPage(
        title: 'Thêm bữa ăn',
        body: Center(
          child: CircularProgressIndicator(color: Colors.white),
        ),
      );
    }

    final food = _selectedFood;
    final quantity = _quantity;

    final previewIsValid = food != null &&
        quantity > 0 &&
        (food.calories * quantity).isFinite &&
        (food.protein * quantity).isFinite &&
        (food.carb * quantity).isFinite &&
        (food.fat * quantity).isFinite;

    return AuroraPage(
      title: 'Thêm bữa ăn',
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Tv1GlassCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<String>(
                    value: _selectedMealType,
                    decoration: Tv1GlassTheme.inputDecoration(
                      labelText: 'Loại bữa ăn',
                    ),
                    dropdownColor: const Color(0xFF312E81),
                    items: _mealTypes.map((type) {
                      return DropdownMenuItem(
                        value: type,
                        child: Text(type),
                      );
                    }).toList(),
                    onChanged: _saving
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() {
                                _selectedMealType = value;
                              });
                            }
                          },
                  ),
                  const SizedBox(height: 16),
                  _buildFoodSelector(),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: _saving ? null : _addFoodManually,
                      icon: const Icon(Icons.add),
                      label: const Text('Thêm món mới'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _quantityController,
                    enabled: !_saving,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: Tv1GlassTheme.inputDecoration(
                      labelText: 'Số khẩu phần',
                      hintText: 'Ví dụ: 1 hoặc 1.5 (tối đa 100)',
                    ),
                    onChanged: (_) => setState(() {}),
                    validator: (value) {
                      final number = double.tryParse(
                        (value ?? '').trim().replaceAll(',', '.'),
                      );

                      if (number == null ||
                          !number.isFinite ||
                          number <= 0) {
                        return 'Nhập số khẩu phần hữu hạn lớn hơn 0.';
                      }

                      if (number > _maxQuantity) {
                        return 'Số khẩu phần không được vượt quá 100.';
                      }

                      return null;
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (food != null)
              Tv1GlassCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Dinh dưỡng của ${food.name}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 17,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (!previewIsValid)
                      const Text(
                        'Không thể tính xem trước với khẩu phần hiện tại.',
                        style: TextStyle(
                          color: Color(0xFFFFB4B4),
                        ),
                      )
                    else ...[
                      Text(
                        'Calo: ${formatNutritionValue(food.calories * quantity)} kcal',
                      ),
                      Text(
                        'Protein: ${formatNutritionValue(food.protein * quantity)} g',
                      ),
                      Text(
                        'Carb: ${formatNutritionValue(food.carb * quantity)} g',
                      ),
                      Text(
                        'Fat: ${formatNutritionValue(food.fat * quantity)} g',
                      ),
                    ],
                  ],
                ),
              ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Tv1GlassCard(
                surfaceColor: const Color(0x55B91C1C),
                child: Text(_error!),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _saving || food == null || !previewIsValid
                  ? null
                  : _saveMeal,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save),
              label: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  _saving ? 'Đang lưu...' : 'Lưu bữa ăn',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}