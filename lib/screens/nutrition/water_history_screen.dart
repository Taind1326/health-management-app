import 'package:flutter/material.dart';

import '../../controllers/water_controller.dart';
import '../../models/water_record.dart';
import '../../widgets/aurora_page.dart';
import '../../widgets/tv1_glass_widgets.dart';

class WaterHistoryScreen extends StatelessWidget {
  const WaterHistoryScreen({super.key});

  // =====================================================
  // ĐỊNH DẠNG NGÀY GIỜ
  // =====================================================

  String _formatDate(DateTime value) {
    final local = value.toLocal();

    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final year = local.year.toString();

    return '$day/$month/$year';
  }

  String _formatTime(DateTime value) {
    final local = value.toLocal();

    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');

    return '$hour:$minute';
  }

  String _formatDateTime(DateTime value) {
    return '${_formatDate(value)} ${_formatTime(value)}';
  }

  String _formatAmount(int value) {
    return value.toString().replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (match) => '.',
    );
  }

  DateTime _dateOnly(DateTime value) {
    final local = value.toLocal();

    return DateTime(local.year, local.month, local.day);
  }

  String _getDayLabel(DateTime date) {
    final today = _dateOnly(DateTime.now());

    final yesterday = today.subtract(const Duration(days: 1));

    if (date == today) {
      return 'Hôm nay';
    }

    if (date == yesterday) {
      return 'Hôm qua';
    }

    const weekdays = [
      'Thứ Hai',
      'Thứ Ba',
      'Thứ Tư',
      'Thứ Năm',
      'Thứ Sáu',
      'Thứ Bảy',
      'Chủ nhật',
    ];

    return weekdays[date.weekday - 1];
  }

  // =====================================================
  // GOM LỊCH SỬ THEO NGÀY
  // =====================================================

  List<MapEntry<DateTime, List<WaterRecord>>> _groupHistoryByDay(
    List<WaterRecord> history,
  ) {
    final grouped = <DateTime, List<WaterRecord>>{};

    for (final record in history) {
      final date = _dateOnly(record.recordedAt);

      grouped.putIfAbsent(date, () => []).add(record);
    }

    // Sắp xếp các lần uống trong từng ngày:
    // Mới nhất nằm trên cùng.
    for (final records in grouped.values) {
      records.sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    }

    // Sắp xếp các ngày:
    // Ngày mới nhất nằm trên cùng.
    final entries = grouped.entries.toList()
      ..sort((a, b) => b.key.compareTo(a.key));

    return entries;
  }

  // =====================================================
  // CHỈNH SỬA BẢN GHI NƯỚC
  // =====================================================

  Future<void> _edit(BuildContext context, WaterRecord record) async {
    final amount = await showAuroraDialog<int>(
      context: context,
      builder: (_) => _EditWaterDialog(initialAmount: record.amountMl),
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
          content: Text('Đã cập nhật lượng nước uống thành công!'),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;

      showErrorSnack(context, 'Không thể cập nhật: ${errorText(e)}');
    }
  }

  // =====================================================
  // XÓA BẢN GHI NƯỚC
  // =====================================================

  Future<void> _delete(BuildContext context, WaterRecord record) async {
    final confirmed = await showAuroraDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Xóa bản ghi nước?'),
        content: Text(
          'Bạn có chắc muốn xóa lần uống '
          '${_formatAmount(record.amountMl)} ml lúc '
          '${_formatDateTime(record.recordedAt)} không?',
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext, false);
            },
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(dialogContext, true);
            },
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
        const SnackBar(content: Text('Đã xóa lần ghi nhận nước thành công!')),
      );
    } catch (e) {
      if (!context.mounted) return;

      showErrorSnack(context, 'Không thể xóa: ${errorText(e)}');
    }
  }

  // =====================================================
  // CHI TIẾT TỪNG LẦN UỐNG NƯỚC
  // =====================================================

  Widget _buildWaterRecord(BuildContext context, WaterRecord record) {
    return Padding(
      padding: const EdgeInsets.only(left: 8, right: 4, bottom: 6),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        leading: const CircleAvatar(
          backgroundColor: Color(0x3345D6E8),
          child: Icon(Icons.water_drop_rounded, color: Color(0xFF7DD3FC)),
        ),
        title: Text(
          '${_formatAmount(record.amountMl)} ml',
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
        ),
        subtitle: Text(
          'Lúc ${_formatTime(record.recordedAt)}',
          style: const TextStyle(color: Colors.white70, fontSize: 12),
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
              child: Row(
                children: [
                  Icon(Icons.edit_outlined, size: 18),
                  SizedBox(width: 8),
                  Text('Chỉnh sửa'),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'delete',
              child: Row(
                children: [
                  Icon(Icons.delete_outline, size: 18),
                  SizedBox(width: 8),
                  Text('Xóa'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // =====================================================
  // MỘT NHÓM LỊCH SỬ CỦA MỘT NGÀY
  // =====================================================

  Widget _buildDaySection(
    BuildContext context,
    DateTime date,
    List<WaterRecord> records,
  ) {
    final total = records.fold<int>(0, (sum, record) => sum + record.amountMl);

    final dayKey = '${date.year}-${date.month}-${date.day}';

    return Tv1GlassCard(
      margin: const EdgeInsets.only(bottom: 10),
      padding: EdgeInsets.zero,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: PageStorageKey<String>('water-history-$dayKey'),
          initiallyExpanded: false,
          maintainState: true,
          tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          leading: const CircleAvatar(
            backgroundColor: Color(0x3345D6E8),
            child: Icon(Icons.calendar_month_rounded, color: Color(0xFF7DD3FC)),
          ),
          title: Text(
            _getDayLabel(date),
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '${_formatDate(date)} · '
              '${records.length} lần uống · '
              '${_formatAmount(total)} ml',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
          children: [
            const Divider(color: Colors.white24, height: 12),

            ...records.map((record) => _buildWaterRecord(context, record)),
          ],
        ),
      ),
    );
  }

  // =====================================================
  // GIAO DIỆN CHÍNH
  // =====================================================

  @override
  Widget build(BuildContext context) {
    final controller = WaterController();

    return AuroraPage(
      title: 'Lịch sử nước',
      body: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final history = controller.waterHistory;

          final groupedHistory = _groupHistoryByDay(history);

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
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(
                      child: Column(
                        children: [
                          Icon(
                            Icons.water_drop_outlined,
                            size: 42,
                            color: Color(0xFF7DD3FC),
                          ),
                          SizedBox(height: 10),
                          Text(
                            'Bạn chưa có lần ghi nhận uống nước nào.',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else ...[
                const Padding(
                  padding: EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    'Lịch sử theo ngày',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),

                ...groupedHistory.map(
                  (dayGroup) =>
                      _buildDaySection(context, dayGroup.key, dayGroup.value),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

// =======================================================
// HỘP THOẠI CHỈNH SỬA LƯỢNG NƯỚC
// =======================================================

class _EditWaterDialog extends StatefulWidget {
  final int initialAmount;

  const _EditWaterDialog({required this.initialAmount});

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
            suffixText: 'ml',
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
          onPressed: () {
            Navigator.pop(context);
          },
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () {
            if (_formKey.currentState!.validate()) {
              Navigator.pop(context, int.parse(_amountController.text.trim()));
            }
          },
          child: const Text('Lưu'),
        ),
      ],
    );
  }
}
