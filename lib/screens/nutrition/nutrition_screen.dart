import 'dart:async';

import 'package:flutter/material.dart';

import '../../controllers/nutrition_controller.dart';
import '../../models/meal.dart';
import '../../services/auth_service.dart';
import '../../utils/nutrition_format.dart';
import '../../widgets/aurora_page.dart';
import '../../widgets/tv1_glass_widgets.dart';
import 'add_meal_screen.dart';
import 'diet_plan_screen.dart';
import 'food_image_analysis_screen.dart';
import 'food_list_screen.dart';
import 'meal_history_screen.dart';
import 'water_screen.dart';

class NutritionScreen extends StatefulWidget {
  const NutritionScreen({super.key});

  @override
  State<NutritionScreen> createState() => _NutritionScreenState();
}

class _NutritionScreenState extends State<NutritionScreen>
    with WidgetsBindingObserver {
  final NutritionController controller = NutritionController();

  Timer? _dayTimer;

  bool _initialLoading = true;
  bool _refreshing = false;
  bool _reloadPending = false;

  String? _loadError;

  DateTime _observedDate = DateUtils.dateOnly(DateTime.now());

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);
    controller.addListener(_onChanged);

    _load(force: true);

    _dayTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => _checkDayChange(),
    );
  }

  @override
  void dispose() {
    _dayTimer?.cancel();

    WidgetsBinding.instance.removeObserver(this);
    controller.removeListener(_onChanged);

    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load({bool force = false}) async {
    if (!mounted) return;

    if (_refreshing) {
      if (force) _reloadPending = true;
      return;
    }

    _refreshing = true;

    try {
      final userId = AuthService().currentUser?.id;

      if (userId == null) {
        throw StateError(
          'Không tìm thấy tài khoản đăng nhập. Vui lòng đăng nhập lại.',
        );
      }

      await controller.ensureLoaded(
        force: force,
        userId: userId,
      );

      if (!mounted) return;

      setState(() {
        _loadError = null;
        _initialLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _loadError = errorText(e);
        _initialLoading = false;
      });
    } finally {
      _refreshing = false;

      if (_reloadPending && mounted) {
        _reloadPending = false;
        _load(force: true);
      }
    }
  }

  void _checkDayChange() {
    final today = DateUtils.dateOnly(DateTime.now());

    if (today.year == _observedDate.year &&
        today.month == _observedDate.month &&
        today.day == _observedDate.day) {
      return;
    }

    _observedDate = today;
    _load(force: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _observedDate = DateUtils.dateOnly(DateTime.now());
      _load(force: true);
    }
  }

  Future<void> _open(Widget screen) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => screen,
      ),
    );

    if (!mounted) return;

    await _load(force: true);
  }

  String _unit(String key) => key == 'Calo' ? 'kcal' : 'g';

  Widget _nutritionTile(
    String label,
    String value,
    IconData icon,
  ) {
    return Expanded(
      child: Tv1GlassCard(
        padding: const EdgeInsets.symmetric(
          horizontal: 8,
          vertical: 14,
        ),
        child: Column(
          children: [
            Icon(
              icon,
              color: const Color(0xFF7DD3FC),
            ),
            const SizedBox(height: 7),
            Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _mealCard(Meal meal) {
    final details = controller.detailsForMeal(meal.id);

    final foods = details.map((detail) {
      final food = controller.foodById(detail.foodId);

      if (food == null) {
        return 'Không tìm thấy món ăn';
      }

      return '${food.name} × '
          '${formatNutritionValue(detail.quantity)}';
    }).join(', ');

    return Tv1GlassCard(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(
        horizontal: 14,
        vertical: 8,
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
          meal.mealType,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          foods.isEmpty ? 'Chưa có món ăn' : foods,
        ),
        trailing: Text(
          '${formatNutritionValue(controller.caloriesForMeal(meal))} kcal',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  Widget _action({
    required IconData icon,
    required String title,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: onTap,
          icon: Icon(icon),
          label: Padding(
            padding: const EdgeInsets.symmetric(vertical: 13),
            child: Text(title),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_initialLoading) {
      return const AuroraPage(
        title: 'Dinh dưỡng & Nước',
        body: Center(
          child: CircularProgressIndicator(color: Colors.white),
        ),
      );
    }

    if (_loadError != null) {
      return AuroraPage(
        title: 'Dinh dưỡng & Nước',
        body: AuroraErrorView(
          message: _loadError!,
          onRetry: () => _load(force: true),
        ),
      );
    }

    final exceeded = controller.exceededNutritionToday;

    return AuroraPage(
      title: 'Dinh dưỡng & Nước',
      actions: [
        IconButton(
          tooltip: 'Làm mới',
          onPressed: () => _load(force: true),
          icon: const Icon(Icons.refresh),
        ),
      ],
      body: RefreshIndicator(
        onRefresh: () => _load(force: true),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            const Text(
              'Dinh dưỡng hôm nay',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              'Chế độ hiện tại: ${controller.selectedDietMode}',
              style: const TextStyle(
                color: Color(0xFFDCEBFF),
              ),
            ),
            const SizedBox(height: 14),
            Tv1GlassCard(
              child: Column(
                children: [
                  const Tv1LayeredBadge(
                    icon: Icons.local_fire_department,
                    size: 34,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '${formatNutritionValue(controller.totalCaloriesToday)} kcal',
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  const Text(
                    'Tổng năng lượng đã ghi nhận',
                    style: TextStyle(color: Colors.white70),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                _nutritionTile(
                  'Protein',
                  '${formatNutritionValue(controller.totalProteinToday)} g',
                  Icons.fitness_center,
                ),
                const SizedBox(width: 8),
                _nutritionTile(
                  'Carb',
                  '${formatNutritionValue(controller.totalCarbToday)} g',
                  Icons.grain,
                ),
                const SizedBox(width: 8),
                _nutritionTile(
                  'Fat',
                  '${formatNutritionValue(controller.totalFatToday)} g',
                  Icons.opacity,
                ),
              ],
            ),
            if (exceeded.isNotEmpty) ...[
              const SizedBox(height: 14),
              Tv1GlassCard(
                surfaceColor: const Color(0x55B91C1C),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          color: Color(0xFFFFD0D0),
                        ),
                        SizedBox(width: 8),
                        Text(
                          'Đã vượt mục tiêu tham khảo',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ...exceeded.entries.map((entry) {
                      final target =
                          controller.dailyNutritionTargets[entry.key]!;

                      return Text(
                        '${entry.key}: '
                        '${formatNutritionValue(entry.value)} / '
                        '${formatNutritionValue(target)} '
                        '${_unit(entry.key)}',
                      );
                    }),
                  ],
                ),
              ),
            ],
            if (controller.refreshWarning != null) ...[
              const SizedBox(height: 12),
              Tv1GlassCard(
                surfaceColor: const Color(0x55B45309),
                child: Text(controller.refreshWarning!),
              ),
            ],
            const SizedBox(height: 22),
            const Text(
              'Các bữa ăn hôm nay',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 10),
            if (controller.todayMeals.isEmpty)
              const Tv1GlassCard(
                child: Text(
                  'Bạn chưa ghi nhận bữa ăn nào hôm nay.',
                ),
              )
            else
              ...controller.todayMeals.map(_mealCard),
            const SizedBox(height: 22),
            const Text(
              'Chức năng',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 10),
            _action(
              icon: Icons.add_circle_outline,
              title: 'Thêm bữa ăn',
              onTap: () => _open(const AddMealScreen()),
            ),
            _action(
              icon: Icons.camera_alt_outlined,
              title: 'Nhận diện món ăn bằng ảnh',
              onTap: () => _open(const FoodImageAnalysisScreen()),
            ),
            _action(
              icon: Icons.restaurant_menu,
              title: 'Chế độ dinh dưỡng',
              onTap: () => _open(const DietPlanScreen()),
            ),
            _action(
              icon: Icons.restaurant,
              title: 'Danh sách món ăn',
              onTap: () => _open(const FoodListScreen()),
            ),
            _action(
              icon: Icons.history,
              title: 'Nhật ký bữa ăn',
              onTap: () => _open(const MealHistoryScreen()),
            ),
            _action(
              icon: Icons.water_drop,
              title: 'Theo dõi nước',
              onTap: () => _open(const WaterScreen()),
            ),
          ],
        ),
      ),
    );
  }
}