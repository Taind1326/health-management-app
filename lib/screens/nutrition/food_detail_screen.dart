import 'package:flutter/material.dart';

import '../../controllers/nutrition_controller.dart';
import '../../models/food.dart';
import '../../utils/nutrition_format.dart';
import '../../widgets/aurora_page.dart';
import '../../widgets/tv1_glass_widgets.dart';
import 'add_food_screen.dart';

class FoodDetailScreen extends StatefulWidget {
  final Food food;

  const FoodDetailScreen({
    super.key,
    required this.food,
  });

  @override
  State<FoodDetailScreen> createState() => _FoodDetailScreenState();
}

class _FoodDetailScreenState extends State<FoodDetailScreen> {
  final NutritionController controller = NutritionController();

  late Food _food = widget.food;

  Future<void> _edit() async {
    final updated = await Navigator.push<Food>(
      context,
      MaterialPageRoute<Food>(
        builder: (_) => AddFoodScreen(food: _food),
      ),
    );

    if (!mounted || updated == null) return;

    setState(() {
      _food = updated;
    });
  }

  Future<void> _delete() async {
    final confirmed = await showAuroraDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Xóa món ăn?'),
        content: Text('Bạn có chắc muốn xóa "${_food.name}"?'),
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
      await controller.deleteFood(_food.id);

      if (!mounted) return;

      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;

      showErrorSnack(context, errorText(e));
    }
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label),
          Text(
            value,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AuroraPage(
      title: 'Chi tiết món ăn',
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Tv1GlassCard(
            child: SizedBox(
              height: 110,
              child: Center(
                child: Tv1LayeredBadge(
                  icon: Icons.restaurant,
                  size: 38,
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Tv1GlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _food.name,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Giá trị dinh dưỡng trên một khẩu phần',
                ),
                if (_food.portionGrams != null)
                  _row(
                    'Khối lượng',
                    '${formatNutritionValue(_food.portionGrams!)} g',
                  ),
                _row(
                  'Calo',
                  '${formatNutritionValue(_food.calories)} kcal',
                ),
                _row(
                  'Protein',
                  '${formatNutritionValue(_food.protein)} g',
                ),
                _row(
                  'Carb',
                  '${formatNutritionValue(_food.carb)} g',
                ),
                _row(
                  'Fat',
                  '${formatNutritionValue(_food.fat)} g',
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _edit,
            icon: const Icon(Icons.edit),
            label: const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Chỉnh sửa món ăn'),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _delete,
            icon: const Icon(Icons.delete_outline),
            label: const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Xóa món ăn'),
            ),
          ),
        ],
      ),
    );
  }
}