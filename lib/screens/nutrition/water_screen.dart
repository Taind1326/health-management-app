import 'dart:async';

import 'package:flutter/material.dart';

import '../../controllers/water_controller.dart';
import '../../services/auth_service.dart';
import '../../widgets/aurora_page.dart';
import '../../widgets/tv1_glass_widgets.dart';
import 'water_history_screen.dart';

class WaterScreen extends StatefulWidget {
  const WaterScreen({super.key});

  @override
  State<WaterScreen> createState() => _WaterScreenState();
}

class _WaterScreenState extends State<WaterScreen>
    with WidgetsBindingObserver {
  final WaterController controller = WaterController();

  Timer? _dayTimer;

  DateTime _observedDate = DateUtils.dateOnly(DateTime.now());

  bool _initialLoading = true;
  bool _refreshing = false;
  bool _reloadPending = false;
  bool _saving = false;

  String? _error;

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
          'Không tìm thấy tài khoản đăng nhập.',
        );
      }

      await controller.ensureLoaded(
        userId: userId,
        force: force,
      );

      if (!mounted) return;

      setState(() {
        _initialLoading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _initialLoading = false;
        _error = errorText(e);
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

  Future<void> _addWater(int amount) async {
    if (_saving) return;

    setState(() {
      _saving = true;
    });

    try {
      final wasExceeded = controller.hasExceededWaterGoal;

      await controller.addWater(amount);

      if (!mounted) return;

      final message = !wasExceeded && controller.hasExceededWaterGoal
          ? 'Bạn đã vượt mục tiêu nước '
              '${controller.exceededWaterMl} ml hôm nay.'
          : 'Đã ghi nhận $amount ml nước.';

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } catch (e) {
      if (!mounted) return;

      showErrorSnack(
        context,
        'Không thể ghi nhận nước: ${errorText(e)}',
      );
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }

  Future<void> _addCustomWater() async {
    if (_saving) return;

    final amount = await showAuroraDialog<int>(
      context: context,
      builder: (_) => const _WaterAmountDialog(),
    );

    if (!mounted || amount == null) return;
    await _addWater(amount);
  }

  Future<void> _editGoal() async {
    final newGoal = await showAuroraDialog<int>(
      context: context,
      builder: (_) => _WaterGoalDialog(
        initialGoal: controller.waterGoalMl,
      ),
    );

    if (!mounted || newGoal == null) return;

    try {
      await controller.updateWaterGoal(newGoal);

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã cập nhật mục tiêu nước.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      showErrorSnack(
        context,
        'Không thể cập nhật mục tiêu: ${errorText(e)}',
      );
    }
  }

  Future<void> _openHistory() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => const WaterHistoryScreen(),
      ),
    );

    if (mounted) {
      await _load(force: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_initialLoading) {
      return const AuroraPage(
        title: 'Theo dõi nước',
        body: Center(
          child: CircularProgressIndicator(color: Colors.white),
        ),
      );
    }

    if (_error != null) {
      return AuroraPage(
        title: 'Theo dõi nước',
        body: AuroraErrorView(
          message: _error!,
          onRetry: () => _load(force: true),
        ),
      );
    }

    final current = controller.todayWaterTotalMl;
    final goal = controller.waterGoalMl;

    final progress = goal <= 0
        ? 0.0
        : (current / goal).clamp(0.0, 1.0).toDouble();

    return AuroraPage(
      title: 'Theo dõi nước',
      actions: [
        IconButton(
          onPressed: () => _load(force: true),
          icon: const Icon(Icons.refresh),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Tv1GlassCard(
            child: Column(
              children: [
                const Tv1LayeredBadge(
                  icon: Icons.water_drop,
                  size: 38,
                ),
                const SizedBox(height: 14),
                Text(
                  '$current ml',
                  style: const TextStyle(
                    fontSize: 34,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                Text(
                  'Mục tiêu: $goal ml',
                  style: const TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _editGoal,
                  icon: const Icon(Icons.edit),
                  label: const Text('Chỉnh mục tiêu'),
                ),
              ],
            ),
          ),
          if (controller.hasExceededWaterGoal) ...[
            const SizedBox(height: 12),
            Tv1GlassCard(
              surfaceColor: const Color(0x55B45309),
              child: Text(
                'Bạn đã vượt mục tiêu '
                '${controller.exceededWaterMl} ml hôm nay.',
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
          Tv1GlassCard(
            child: Column(
              children: [
                LinearProgressIndicator(
                  value: progress,
                  minHeight: 12,
                  borderRadius: BorderRadius.circular(10),
                ),
                const SizedBox(height: 10),
                Text(
                  '${(progress * 100).toInt()}% tiến độ',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const Text(
            'Thêm nước',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: _saving ? null : () => _addWater(250),
                  child: const Text('+250 ml'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: _saving ? null : () => _addWater(500),
                  child: const Text('+500 ml'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _saving ? null : _addCustomWater,
            icon: const Icon(Icons.edit_outlined),
            label: const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Text('Nhập lượng nước tùy chọn'),
            ),
          ),
          if (_saving) ...[
            const SizedBox(height: 10),
            const LinearProgressIndicator(),
          ],
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _openHistory,
            icon: const Icon(Icons.history),
            label: const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Xem lịch sử nước'),
            ),
          ),
        ],
      ),
    );
  }
}

class _WaterGoalDialog extends StatefulWidget {
  final int initialGoal;

  const _WaterGoalDialog({
    required this.initialGoal,
  });

  @override
  State<_WaterGoalDialog> createState() => _WaterGoalDialogState();
}

class _WaterGoalDialogState extends State<_WaterGoalDialog> {
  late final TextEditingController _controller;

  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();

    _controller = TextEditingController(
      text: widget.initialGoal.toString(),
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
      title: const Text('Chỉnh mục tiêu nước'),
      content: Form(
        key: _formKey,
        child: TextFormField(
          controller: _controller,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Mục tiêu nước (ml)',
          ),
          validator: (value) {
            final number = int.tryParse((value ?? '').trim());

            if (number == null || number <= 0 || number > 100000) {
              return 'Nhập số từ 1 đến 100000 ml.';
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
                int.parse(_controller.text.trim()),
              );
            }
          },
          child: const Text('Lưu mục tiêu'),
        ),
      ],
    );
  }
}

class _WaterAmountDialog extends StatefulWidget {
  const _WaterAmountDialog();

  @override
  State<_WaterAmountDialog> createState() => _WaterAmountDialogState();
}

class _WaterAmountDialogState extends State<_WaterAmountDialog> {
  final TextEditingController _amountController = TextEditingController();
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    Navigator.of(context).pop<int>(
      int.parse(_amountController.text.trim()),
    );
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Thêm nước vừa uống'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Nhập lượng nước của lần uống này. '
                'Lượng nước sẽ được cộng vào tổng hôm nay.',
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _amountController,
                autofocus: true,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                decoration: const InputDecoration(
                  labelText: 'Lượng nước vừa uống',
                  hintText: 'Ví dụ: 350',
                  suffixText: 'ml',
                  prefixIcon: Icon(Icons.water_drop_outlined),
                ),
                validator: (value) {
                  final text = (value ?? '').trim();
                  if (text.isEmpty) {
                    return 'Vui lòng nhập lượng nước.';
                  }

                  if (!RegExp(r'^[0-9]+$').hasMatch(text)) {
                    return 'Nhập số nguyên dương theo ml.';
                  }

                  final amount = int.tryParse(text);
                  // Giữ cùng giới hạn với WaterRepository hiện tại.
                  if (amount == null || amount < 1 || amount > 100000) {
                    return 'Nhập số từ 1 đến 100000 ml.';
                  }
                  return null;
                },
                onFieldSubmitted: (_) => _submit(),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton.icon(
          onPressed: _submit,
          icon: const Icon(Icons.add),
          label: const Text('Thêm nước'),
        ),
      ],
    );
  }
}
