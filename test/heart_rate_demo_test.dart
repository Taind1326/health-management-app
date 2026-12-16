import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_app/screens/health_metrics/add_metric_screen.dart';
import 'package:health_app/screens/health_metrics/heart_rate_measure_screen.dart';

void main() {
  testWidgets(
    'HeartRateMeasureScreen fake demo works on narrow Android Emulator screen (360x800) without overflow',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const MaterialApp(home: HeartRateMeasureScreen()),
      );
      await tester.pump();

      expect(find.text('Nhịp tim: Camera / Mô phỏng'), findsOneWidget);
      expect(find.text('Mô phỏng Cụm Camera Sau & Đèn Flash PPG'), findsOneWidget);
      expect(find.text('○ CHƯA ĐẶT TAY'), findsOneWidget);
      expect(find.text('Bảng giả lập cảm biến (Android Emulator)'), findsOneWidget);

      // Bấm nút Đặt ngón tay ảo -> tự động đặt tay & bắt đầu đo
      await tester.tap(find.text('Đặt ngón tay ảo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('● ĐÃ ĐẶT NGÓN TAY'), findsOneWidget);

      // Giả lập nhấc ngón tay ra giữa chừng -> tạm dừng & hiện cảnh báo
      await tester.tap(find.text('Nhấc ngón tay ra'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('Đã nhấc ngón tay khỏi Camera!'), findsOneWidget);

      // Đặt lại ngón tay và thử tắt đèn Flash -> hiện cảnh báo thiếu sáng Flash
      await tester.tap(find.text('Đặt ngón tay ảo'));
      await tester.pump();
      await tester.tap(find.byTooltip('Tắt đèn Flash'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('Đèn Flash đang TẮT'), findsOneWidget);

      // Bật lại đèn Flash và chạy hết 8 giây đo
      await tester.tap(find.byTooltip('Bật đèn Flash'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 8));

      expect(find.textContaining('Kết quả mô phỏng:'), findsOneWidget);
      expect(find.text('Chạy lại mô phỏng'), findsOneWidget);
    },
  );

  testWidgets(
    'AddMetricScreen receives BPM result from HeartRateMeasureScreen without type error',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: AddMetricScreen(initialType: 'heart_rate')),
      );
      await tester.pump();

      final flashBtn = find.text('Đo bằng đèn Flash Camera (PPG)');
      expect(flashBtn, findsOneWidget);

      await tester.tap(flashBtn);
      await tester.pumpAndSettle();

      // Chọn kịch bản Sau vận động (~112)
      final workoutChip = find.textContaining('Sau vận động');
      await tester.ensureVisible(workoutChip);
      await tester.tap(workoutChip);
      await tester.pump();

      // Bắt đầu đo 8 giây
      final startBtn = find.text('Đặt ngón tay ảo & Bắt đầu đo (8 giây)');
      await tester.ensureVisible(startBtn);
      await tester.tap(startBtn);
      await tester.pump(const Duration(seconds: 9));

      final useResultBtn = find.textContaining('Dùng mô phỏng');
      expect(useResultBtn, findsOneWidget);
      await tester.ensureVisible(useResultBtn);
      await tester.tap(useResultBtn);
      await tester.pumpAndSettle();

      // Đã quay lại AddMetricScreen và điền ghi chú PPG
      expect(find.textContaining('Đã điền Mô phỏng (dữ liệu giả lập):'), findsOneWidget);
    },
  );
}
