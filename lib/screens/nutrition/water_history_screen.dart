import 'package:flutter/material.dart';

import '../../controllers/water_controller.dart';
import '../../models/water_record.dart';
import '../../widgets/aurora_page.dart';
import '../../widgets/tv1_glass_widgets.dart';

class WaterHistoryScreen extends StatelessWidget {
  const WaterHistoryScreen({super.key});

  String _formatDateTime(DateTime value) {
    final day = value.day.toString().padLeft(2, '0');
    final month = value.month.toString().padLeft(2, '0');
    final year = value.year.toString();

    final hour = value.hour.toString().padLeft(2, '0');
    final minute = value.minute.toString().padLeft(2, '0');

    return '$day/$month/$year $hour:$minute';
  }

  Future<void> _edit(
    BuildContext context,
    WaterRecord record,
  ) async {
    final amount = await showAuroraDialog<int>(
      context: context,
      builder: (_) => _EditWaterDialog(
        initialAmount: record.amountMl,
      ),
    );

    if (!context.mounted || amount == null) return;

    try {
      await WaterController().updateWaterRecord(
        recordId: record.id,
        amountMl: amount,
      );

      if (!context.mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã cập nhật bản ghi nước.'),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;

      showErrorSnack(
        context,
        'Không thể cập nhật: ${errorText(e)}',
      );
    }
  }

  Future<void> _delete(
    BuildContext context,
    WaterRecord record,
  ) async {
    final confirmed = await showAuroraDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Xóa bản ghi nước?'),
        content: Text(
          'Xóa lần uống ${record.amountMl} ml lúc '
          '${_formatDateTime(record.recordedAt)}?',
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

    if (confirmed != true || !context.mounted) return;

    try {
      await WaterController().deleteWaterRecord(record.id);

      if (!context.mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã xóa bản ghi nước.'),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;

      showErrorSnack(
        context,
        'Không thể xóa: ${errorText(e)}',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = WaterController();

    return AuroraPage(
      title: 'Lịch sử nước',
      body: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final history = controller.waterHistory;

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
              if (history.isEmpty)
                const Tv1GlassCard(
                  child: Text('Chưa có bản ghi uống nước.'),
                )
              else
                ...history.map(
                  (record) => Tv1GlassCard(
                    margin: const EdgeInsets.only(bottom: 9),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const CircleAvatar(
                        backgroundColor: Color(0x3345D6E8),
                        child: Icon(
                          Icons.water_drop,
                          color: Colors.white,
                        ),
                      ),
                      title: Text(
                        '${record.amountMl} ml',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      subtitle: Text(
                        _formatDateTime(record.recordedAt),
                      ),
                      trailing: PopupMenuButton<String>(
                        onSelected: (action) {
                          if (action == 'edit') {
                            _edit(context, record);
                          }

                          if (action == 'delete') {
                            _delete(context, record);
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'edit',
                            child: Text('Chỉnh sửa'),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text('Xóa'),
                          ),
                        ],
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

class _EditWaterDialog extends StatefulWidget {
  final int initialAmount;

  const _EditWaterDialog({
    required this.initialAmount,
  });

  @override
  State<_EditWaterDialog> createState() => _EditWaterDialogState();
}

class _EditWaterDialogState extends State<_EditWaterDialog> {
  late final TextEditingController _amountController;

  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();

    _amountController = TextEditingController(
      text: widget.initialAmount.toString(),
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
      title: const Text('Chỉnh lượng nước'),
      content: Form(
        key: _formKey,
        child: TextFormField(
          controller: _amountController,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Lượng nước (ml)',
          ),
          validator: (value) {
            final amount = int.tryParse((value ?? '').trim());

            if (amount == null || amount <= 0 || amount > 100000) {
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
                int.parse(_amountController.text.trim()),
              );
            }
          },
          child: const Text('Lưu'),
        ),
      ],
    );
  }
}