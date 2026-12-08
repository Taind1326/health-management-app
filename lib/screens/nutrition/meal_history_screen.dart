import 'package:flutter/material.dart';

import '../../controllers/nutrition_controller.dart';
import '../../models/food.dart';
import '../../models/meal.dart';
import '../../models/meal_detail.dart';
import '../../services/auth_service.dart';
import '../../utils/nutrition_format.dart';
import '../../widgets/aurora_page.dart';
import '../../widgets/tv1_glass_widgets.dart';

class MealHistoryScreen extends StatefulWidget {
  const MealHistoryScreen({super.key});

  @override
  State<MealHistoryScreen> createState() => _MealHistoryScreenState();
}

class _MealHistoryScreenState extends State<MealHistoryScreen> {
  final NutritionController controller = NutritionController();

  DateTime _selectedDate = DateUtils.dateOnly(DateTime.now());

  List<Meal> _meals = [];
  List<MealDetail> _details = [];

  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();

    controller.addListener(_onControllerChanged);
    _load();
  }

  @override
  void dispose() {
    controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final userId = AuthService().currentUser?.id;

      if (userId == null) {
        throw StateError('Không tìm thấy tài khoản đăng nhập.');
      }

      await controller.ensureLoaded(userId: userId);

      final snapshot = await controller.loadMealsForDate(_selectedDate);

      if (!mounted) return;

      setState(() {
        _meals = snapshot.meals;
        _details = snapshot.details;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _loading = false;
        _error = errorText(e);
      });
    }
  }

  Future<void> _pickDate() async {
    final now = DateUtils.dateOnly(DateTime.now());

    final date = await showDatePicker(
      context: context,
      initialDate: _selectedDate.isAfter(now) ? now : _selectedDate,
      firstDate: DateTime(2000),
      lastDate: now,
      builder: auroraPickerBuilder,
    );

    if (date == null || !mounted) return;

    setState(() {
      _selectedDate = date;
    });

    await _load();
  }

  List<MealDetail> _mealDetails(int mealId) {
    return _details.where((detail) => detail.mealId == mealId).toList();
  }

  Food? _food(int foodId) => controller.foodById(foodId);

  String _dateLabel(DateTime date) {
    return '${date.day.toString().padLeft(2, '0')}/'
        '${date.month.toString().padLeft(2, '0')}/'
        '${date.year}';
  }

  String _timeLabel(DateTime date) {
    return '${date.hour.toString().padLeft(2, '0')}:'
        '${date.minute.toString().padLeft(2, '0')}';
  }

  double _mealCalories(Meal meal) {
    var total = 0.0;

    for (final detail in _mealDetails(meal.id)) {
      final food = _food(detail.foodId);

      if (food != null) {
        final contribution = food.calories * detail.quantity;

        if (!contribution.isFinite) {
          return double.infinity;
        }

        total += contribution;

        if (!total.isFinite) {
          return double.infinity;
        }
      }
    }

    return total;
  }

  Future<void> _editQuantity(Meal meal, MealDetail detail) async {
    final quantity = await showAuroraDialog<double>(
      context: context,
      builder: (_) => _QuantityDialog(initialQuantity: detail.quantity),
    );

    if (!mounted || quantity == null) return;

    try {
      await controller.updateMealQuantity(
        mealId: meal.id,
        detailId: detail.id,
        quantity: quantity,
      );

      await _load();
    } catch (e) {
      if (!mounted) return;

      showErrorSnack(context, 'Không thể cập nhật khẩu phần: ${errorText(e)}');
    }
  }

  Future<void> _editMeal(Meal meal) async {
    final result = await showAuroraDialog<_MealEditValue>(
      context: context,
      builder: (_) => _EditMealDialog(meal: meal),
    );

    if (!mounted || result == null) return;

    try {
      await controller.updateMeal(
        mealId: meal.id,
        mealType: result.mealType,
        mealDate: result.mealDate,
      );

      await _load();
      if (!mounted) return;

      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Đã cập nhật bữa ăn.')));
    } catch (e) {
      if (!mounted) return;

      showErrorSnack(context, 'Không thể cập nhật bữa ăn: ${errorText(e)}');
    }
  }

  Future<void> _deleteMeal(Meal meal) async {
    final confirmed = await showAuroraDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Xóa bữa ăn?'),
        content: Text(
          'Xóa ${meal.mealType} lúc '
          '${_timeLabel(meal.mealDate)} khỏi nhật ký?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    try {
      await controller.deleteMeal(meal.id);
      await _load();
    } catch (e) {
      if (!mounted) return;

      showErrorSnack(context, 'Không thể xóa bữa ăn: ${errorText(e)}');
    }
  }

  Widget _mealCard(Meal meal) {
    final details = _mealDetails(meal.id);

    return Tv1GlassCard(
      margin: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${meal.mealType} • ${_timeLabel(meal.mealDate)}',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Sửa bữa ăn',
                onPressed: () => _editMeal(meal),
                icon: const Icon(Icons.edit_calendar_outlined),
              ),
              IconButton(
                tooltip: 'Xóa bữa ăn',
                onPressed: () => _deleteMeal(meal),
                icon: const Icon(
                  Icons.delete_outline,
                  color: Color(0xFFFFB4B4),
                ),
              ),
            ],
          ),
          Text('${formatNutritionValue(_mealCalories(meal))} kcal'),
          const Divider(color: Colors.white30),
          ...details.map((detail) {
            final food = _food(detail.foodId);

            return ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(food?.name ?? 'Món ăn không còn tồn tại'),
              subtitle: Text(
                'Khẩu phần: ${formatNutritionValue(detail.quantity)}',
              ),
              trailing: IconButton(
                tooltip: 'Chỉnh khẩu phần',
                onPressed: () => _editQuantity(meal, detail),
                icon: const Icon(Icons.edit_outlined),
              ),
            );
          }),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AuroraPage(
      title: 'Nhật ký bữa ăn',
      actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh))],
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Colors.white))
          : _error != null
          ? AuroraErrorView(message: _error!, onRetry: _load)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  OutlinedButton.icon(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.calendar_month),
                    label: Text('Ngày ${_dateLabel(_selectedDate)}'),
                  ),
                  const SizedBox(height: 14),
                  if (controller.refreshWarning != null) ...[
                    Tv1GlassCard(
                      surfaceColor: const Color(0x55B45309),
                      child: Text(controller.refreshWarning!),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (_meals.isEmpty)
                    const Tv1GlassCard(
                      child: Text('Không có bữa ăn nào trong ngày này.'),
                    )
                  else
                    ..._meals.map(_mealCard),
                ],
              ),
            ),
    );
  }
}

class _QuantityDialog extends StatefulWidget {
  final double initialQuantity;

  const _QuantityDialog({required this.initialQuantity});

  @override
  State<_QuantityDialog> createState() => _QuantityDialogState();
}

class _QuantityDialogState extends State<_QuantityDialog> {
  late final TextEditingController _controller;

  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();

    _controller = TextEditingController(
      text: widget.initialQuantity.toString(),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Chỉnh khẩu phần'),
      content: Form(
        key: _formKey,
        child: TextFormField(
          controller: _controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Số khẩu phần (tối đa 100)',
          ),
          validator: (value) {
            final number = double.tryParse(
              (value ?? '').trim().replaceAll(',', '.'),
            );

            if (number == null ||
                !number.isFinite ||
                number <= 0 ||
                number > 100) {
              return 'Nhập số hữu hạn từ lớn hơn 0 đến 100.';
            }

            return null;
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () {
            if (_formKey.currentState!.validate()) {
              Navigator.pop(
                context,
                double.parse(_controller.text.trim().replaceAll(',', '.')),
              );
            }
          },
          child: const Text('Lưu'),
        ),
      ],
    );
  }
}

class _MealEditValue {
  final String mealType;
  final DateTime mealDate;

  const _MealEditValue({required this.mealType, required this.mealDate});
}

class _EditMealDialog extends StatefulWidget {
  final Meal meal;

  const _EditMealDialog({required this.meal});

  @override
  State<_EditMealDialog> createState() => _EditMealDialogState();
}

class _EditMealDialogState extends State<_EditMealDialog> {
  static const List<String> _mealTypes = [
    'Bữa sáng',
    'Bữa trưa',
    'Bữa tối',
    'Bữa phụ',
  ];

  late String _selectedMealType;
  late DateTime _selectedMealDate;

  @override
  void initState() {
    super.initState();
    _selectedMealType = widget.meal.mealType;
    _selectedMealDate = widget.meal.mealDate;
  }

  String _dateLabel(DateTime date) {
    return '${date.day.toString().padLeft(2, '0')}/'
        '${date.month.toString().padLeft(2, '0')}/'
        '${date.year}';
  }

  String _timeLabel(DateTime date) {
    return '${date.hour.toString().padLeft(2, '0')}:'
        '${date.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _pickDate() async {
    final now = DateUtils.dateOnly(DateTime.now());
    final initialDate = DateUtils.dateOnly(_selectedMealDate);

    final selected = await showDatePicker(
      context: context,
      initialDate: initialDate.isAfter(now) ? now : initialDate,
      firstDate: DateTime(2000),
      lastDate: now,
      builder: auroraPickerBuilder,
    );

    if (selected == null || !mounted) return;

    setState(() {
      _selectedMealDate = DateTime(
        selected.year,
        selected.month,
        selected.day,
        _selectedMealDate.hour,
        _selectedMealDate.minute,
      );
    });
  }

  Future<void> _pickTime() async {
    final selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_selectedMealDate),
      builder: auroraPickerBuilder,
    );

    if (selected == null || !mounted) return;

    setState(() {
      _selectedMealDate = DateTime(
        _selectedMealDate.year,
        _selectedMealDate.month,
        _selectedMealDate.day,
        selected.hour,
        selected.minute,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Sửa bữa ăn'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            value: _selectedMealType,
            decoration: const InputDecoration(labelText: 'Loại bữa ăn'),
            dropdownColor: const Color(0xFF312E81),
            items: _mealTypes.map((type) {
              return DropdownMenuItem<String>(value: type, child: Text(type));
            }).toList(),
            onChanged: (value) {
              if (value == null) return;
              setState(() => _selectedMealType = value);
            },
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _pickDate,
            icon: const Icon(Icons.calendar_month),
            label: Text('Ngày ${_dateLabel(_selectedMealDate)}'),
          ),
          OutlinedButton.icon(
            onPressed: _pickTime,
            icon: const Icon(Icons.schedule),
            label: Text('Giờ ${_timeLabel(_selectedMealDate)}'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.pop(
              context,
              _MealEditValue(
                mealType: _selectedMealType,
                mealDate: _selectedMealDate,
              ),
            );
          },
          child: const Text('Lưu'),
        ),
      ],
    );
  }
}
