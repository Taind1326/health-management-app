import 'package:flutter/material.dart';

import '../../controllers/nutrition_controller.dart';
import '../../models/food.dart';
import '../../utils/nutrition_format.dart';
import '../../widgets/aurora_page.dart';
import '../../widgets/tv1_glass_widgets.dart';
import 'add_food_screen.dart';
import 'food_detail_screen.dart';

class FoodListScreen extends StatefulWidget {
  const FoodListScreen({super.key});

  @override
  State<FoodListScreen> createState() => _FoodListScreenState();
}

class _FoodListScreenState extends State<FoodListScreen> {
  final NutritionController controller = NutritionController();

  Future<void> _openAddFood() async {
    await Navigator.push<Food>(
      context,
      MaterialPageRoute<Food>(
        builder: (_) => const AddFoodScreen(),
      ),
    );
  }

  Future<void> _openDetail(Food food) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => FoodDetailScreen(food: food),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AuroraPage(
      title: 'Danh sách món ăn',
      actions: [
        IconButton(
          onPressed: _openAddFood,
          icon: const Icon(Icons.add),
        ),
      ],
      body: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final foods = controller.foods;

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (controller.refreshWarning != null) ...[
                Tv1GlassCard(
                  surfaceColor: const Color(0x55B45309),
                  child: Text(controller.refreshWarning!),
                ),
                const SizedBox(height: 10),
              ],
              if (foods.isEmpty)
                Tv1GlassCard(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Chưa có món ăn trong danh sách.',
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _openAddFood,
                        icon: const Icon(Icons.add),
                        label: const Text('Thêm món ăn'),
                      ),
                    ],
                  ),
                )
              else
                ...foods.map(
                  (food) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Tv1GlassCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 2,
                      ),
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const CircleAvatar(
                          backgroundColor: Color(0x3345D6E8),
                          child: Icon(
                            Icons.restaurant,
                            color: Colors.white,
                          ),
                        ),
                        title: Text(
                          food.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        subtitle: Text(
                          '${formatNutritionValue(food.calories)} '
                          'kcal / khẩu phần',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _openDetail(food),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}