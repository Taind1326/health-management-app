import 'package:flutter/material.dart';

import '../../controllers/nutrition_controller.dart';
import '../../models/food.dart';
import '../../widgets/aurora_page.dart';
import '../../widgets/tv1_glass_widgets.dart';

class AddFoodScreen extends StatefulWidget {
  final Food? food;

  const AddFoodScreen({
    super.key,
    this.food,
  });

  @override
  State<AddFoodScreen> createState() => _AddFoodScreenState();
}

class _AddFoodScreenState extends State<AddFoodScreen> {
  final NutritionController controller = NutritionController();

  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  late final TextEditingController _name;
  late final TextEditingController _portion;
  late final TextEditingController _calories;
  late final TextEditingController _protein;
  late final TextEditingController _carb;
  late final TextEditingController _fat;

  bool _saving = false;
  String? _error;

  bool get _editing => widget.food != null;

  @override
  void initState() {
    super.initState();

    final food = widget.food;

    _name = TextEditingController(text: food?.name ?? '');
    _portion = TextEditingController(
      text: food?.portionGrams?.toString() ?? '',
    );
    _calories = TextEditingController(
      text: food?.calories.toString() ?? '',
    );
    _protein = TextEditingController(
      text: food?.protein.toString() ?? '',
    );
    _carb = TextEditingController(
      text: food?.carb.toString() ?? '',
    );
    _fat = TextEditingController(
      text: food?.fat.toString() ?? '',
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _portion.dispose();
    _calories.dispose();
    _protein.dispose();
    _carb.dispose();
    _fat.dispose();

    super.dispose();
  }

  double? _parse(String text) {
    return double.tryParse(
      text.trim().replaceAll(',', '.'),
    );
  }

  String? _validateNumber(
    String? value,
    String label, {
    bool optional = false,
    bool positive = false,
  }) {
    final text = (value ?? '').trim();

    if (text.isEmpty && optional) return null;

    if (text.isEmpty) {
      return 'Vui lòng nhập $label.';
    }

    final number = _parse(text);

    if (number == null || !number.isFinite) {
      return '$label phải là số hữu hạn.';
    }

    if (positive ? number <= 0 : number < 0) {
      return positive
          ? '$label phải lớn hơn 0.'
          : '$label không được âm.';
    }

    final limit = label == 'Calo'
        ? 100000.0
        : label == 'Khối lượng'
            ? 10000.0
            : 10000.0;

    if (number > limit) {
      return '$label không được vượt quá $limit.';
    }

    return null;
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final portionText = _portion.text.trim();

      final double? portion =
          portionText.isEmpty ? null : _parse(portionText);

      final Food result;

      if (_editing) {
        result = await controller.updateFood(
          foodId: widget.food!.id,
          name: _name.text.trim(),
          calories: _parse(_calories.text)!,
          protein: _parse(_protein.text)!,
          carb: _parse(_carb.text)!,
          fat: _parse(_fat.text)!,
          portionGrams: portion,
        );
      } else {
        result = await controller.addFood(
          name: _name.text.trim(),
          calories: _parse(_calories.text)!,
          protein: _parse(_protein.text)!,
          carb: _parse(_carb.text)!,
          fat: _parse(_fat.text)!,
          portionGrams: portion,
        );
      }

      if (!mounted) return;

      final warning = controller.refreshWarning;

      if (warning != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Đã lưu món ăn. $warning'),
          ),
        );
      }

      Navigator.pop<Food>(context, result);
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _saving = false;
        _error = errorText(e);
      });
    }
  }

  Widget _field(
    String label,
    TextEditingController textController,
    String suffix, {
    bool optional = false,
    bool positive = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: textController,
        enabled: !_saving,
        keyboardType: const TextInputType.numberWithOptions(
          decimal: true,
        ),
        decoration: Tv1GlassTheme.inputDecoration(
          labelText: label,
          suffixText: suffix,
        ),
        validator: (value) => _validateNumber(
          value,
          label,
          optional: optional,
          positive: positive,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AuroraPage(
      title: _editing ? 'Chỉnh sửa món ăn' : 'Thêm món ăn',
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Tv1GlassCard(
              child: Column(
                children: [
                  TextFormField(
                    controller: _name,
                    enabled: !_saving,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: Tv1GlassTheme.inputDecoration(
                      labelText: 'Tên món ăn',
                    ),
                    validator: (value) {
                      final name = (value ?? '').trim();

                      if (name.isEmpty || name.length > 100) {
                        return 'Tên món ăn phải có từ 1 đến 100 ký tự.';
                      }

                      return null;
                    },
                  ),
                  const SizedBox(height: 14),
                  _field(
                    'Khối lượng',
                    _portion,
                    'g',
                    optional: true,
                    positive: true,
                  ),
                  _field('Calo', _calories, 'kcal'),
                  _field('Protein', _protein, 'g'),
                  _field('Carb', _carb, 'g'),
                  _field('Fat', _fat, 'g'),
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
              onPressed: _saving ? null : _save,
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
                  _saving
                      ? 'Đang lưu...'
                      : _editing
                          ? 'Cập nhật món ăn'
                          : 'Lưu món ăn',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}