import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/medication_schedule.dart';
import '../../repositories/health_metric_repository.dart';
import '../../repositories/medication_repository.dart';
import '../../repositories/sleep_repository.dart';
import '../../repositories/water_repository.dart';
import '../../routes/app_routes.dart';
import '../../services/auth_service.dart';
import '../../services/medication_rules.dart';
import '../medication/reminder_screen.dart';
import '../nutrition/water_screen.dart';

const _ink = Color(0xFFF7FAFF);
const _blue = Color(0xFF8DE6FF);
const _background = Color(0xFF242164);

class _Feature {
  final String title;
  final IconData icon;
  final Color color;
  final String route;
  const _Feature(this.title, this.icon, this.color, this.route);
}

const _features = [
  _Feature('Chỉ số sức khỏe', Icons.monitor_heart_outlined,
      Color(0xFF5EF1D5), AppRoutes.healthMetrics),
  _Feature('Thuốc & Nhắc nhở', Icons.medication_outlined,
      Color(0xFFFFD185), AppRoutes.medication),
  _Feature('Dinh dưỡng & Nước', Icons.restaurant_outlined,
      Color(0xFF7CDFFF), AppRoutes.nutrition),
  _Feature('Vận động', Icons.directions_run,
      Color(0xFF8CF0AC), AppRoutes.activity),
  _Feature('Giấc ngủ', Icons.bedtime_outlined,
      Color(0xFFD7B9FF), AppRoutes.sleep),
  _Feature('Hồ sơ cá nhân', Icons.person_outline,
      Color(0xFF9BD6FF), AppRoutes.profile),
];

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with WidgetsBindingObserver {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  Timer? _timer;
  int _request = 0;
  bool _loading = true;
  String _heart = 'Đang tải…';
  String _heartDetail = '';
  String _water = 'Đang tải…';
  String _sleep = 'Đang tải…';
  String _sleepDetail = '';
  String _medicine = 'Đang tải lịch uống…';
  bool _hasSchedules = false;
  String? _loadWarning;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
    // Cập nhật ngày, giờ và lịch sắp tới khi người dùng ở lại trang chủ.
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(_load());
    });
  }

  @override
  void dispose() {
    _request++;
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  String _number(int value) => value.toString().replaceAllMapped(
        RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]}.');

  String _clock(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:'
      '${time.minute.toString().padLeft(2, '0')}';

  String _stamp(DateTime time) =>
      '${_clock(time)} • ${time.day}/${time.month}';

  Future<void> _load() async {
    if (!mounted) return;
    final uid = AuthService().currentUser?.id;
    final ticket = ++_request;
    if (uid == null) {
      setState(() {
        _loading = false;
        _heart = _water = _sleep = 'Chưa đăng nhập';
        _heartDetail = _sleepDetail = '';
        _medicine = 'Vui lòng đăng nhập lại';
        _hasSchedules = false;
        _loadWarning = 'Không tìm thấy tài khoản đăng nhập.';
      });
      return;
    }

    final now = DateTime.now();
    var heart = 'Chưa ghi nhận';
    var heartDetail = '';
    var water = 'Chưa ghi nhận';
    var sleep = 'Chưa ghi nhận';
    var sleepDetail = '';
    var medicine = 'Chưa có lịch uống thuốc';
    var hasSchedules = false;
    final errors = <String>[];

    // Mỗi nguồn tải độc lập: một lỗi không làm mất các thẻ còn lại.
    await Future.wait<void>([
      (() async {
        try {
          final metric = await HealthMetricRepository()
              .fetchLatestByUser(uid, 'heart_rate');
          if (metric != null) {
            heart = '${metric.value.round()} bpm';
            final note = metric.note ?? '';
            final source = note.contains('[DEMO]')
                ? 'Mô phỏng'
                : note.contains('[CAMERA]') ? 'Camera' : 'Ghi nhận';
            heartDetail = '$source • ${_stamp(metric.recordedAt.toLocal())}';
          }
        } catch (_) {
          heart = 'Chưa tải được';
          errors.add('nhịp tim');
        }
      })(),
      (() async {
        try {
          final snapshot = await WaterRepository(uid).fetchSnapshot();
          final total = snapshot.records
              .where((r) => DateUtils.isSameDay(r.recordedAt.toLocal(), now))
              .fold<int>(0, (sum, r) => sum + r.amountMl);
          water = '${_number(total)} / ${_number(snapshot.goalMl)} ml';
        } catch (_) {
          water = 'Chưa tải được';
          errors.add('nước uống');
        }
      })(),
      (() async {
        try {
          final records = await SleepRepository(uid).getAll();
          final today = records.where((r) => r.isOn(now)).toList();
          if (today.isNotEmpty) {
            final record = today.first;
            final minutes = record.durationMinutes;
            sleep = '${minutes ~/ 60} giờ ${minutes % 60} phút';
            sleepDetail = '${_clock(record.sleepTime)} – ${_clock(record.wakeTime)}';
          }
        } catch (_) {
          sleep = 'Chưa tải được';
          errors.add('giấc ngủ');
        }
      })(),
      (() async {
        try {
          final repo = MedicationRepository(uid);
          final meds = await repo.medications();
          final schedules = await repo.schedules();
          final logs = await repo.logs();
          final names = {for (final med in meds) med.id: med.name};
          final active = schedules
              .where((s) => s.isEnabled && names.containsKey(s.medicationId))
              .toList();
          hasSchedules = active.isNotEmpty;
          DateTime? next;
          String? nextName;
          for (final schedule in active) {
            // Lịch lặp theo tuần: xét ngày bắt đầu hoặc hôm nay, thêm 7 ngày.
            final start = MedicationRules.day(schedule.startDate);
            final today = MedicationRules.day(now);
            final base = start.isAfter(today) ? start : today;
            for (var i = 0; i < 8; i++) {
              final day = DateTime(base.year, base.month, base.day + i);
              if (!MedicationRules.occursOn(schedule, day)) continue;
              final at = MedicationRules.at(schedule, day);
              if (at.isBefore(now)) continue;
              final done = logs.any((log) =>
                  log['schedule_id'] == schedule.id &&
                  log['scheduled_at'] == at.toIso8601String());
              if (done) continue;
              if (next == null || at.isBefore(next)) {
                next = at;
                nextName = names[schedule.medicationId];
              }
              break;
            }
          }
          if (next != null) {
            final day = DateUtils.isSameDay(next, now)
                ? 'Hôm nay' : '${next.day}/${next.month}';
            medicine = '$nextName • ${_clock(next)} • $day';
          } else if (hasSchedules) {
            medicine = 'Không có lần uống sắp tới theo lịch đang bật';
          }
        } catch (_) {
          medicine = 'Chưa tải được lịch uống thuốc';
          errors.add('lịch thuốc');
        }
      })(),
    ]);

    if (!mounted || ticket != _request ||
        AuthService().currentUser?.id != uid) return;
    setState(() {
      _loading = false;
      _heart = heart;
      _heartDetail = heartDetail;
      _water = water;
      _sleep = sleep;
      _sleepDetail = sleepDetail;
      _medicine = medicine;
      _hasSchedules = hasSchedules;
      _loadWarning = errors.isEmpty
          ? null : 'Chưa tải được ${errors.join(', ')}. Kéo xuống để thử lại.';
    });
  }

  Future<void> _navigate(String route) async {
    await Navigator.pushNamed(context, route);
    if (mounted) await _load();
  }

  Future<void> _openWater() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const WaterScreen()),
    );
    if (mounted) await _load();
  }

  Future<void> _openReminders() async {
    final uid = AuthService().currentUser?.id;
    if (uid == null) return;
    try {
      final repo = MedicationRepository(uid);
      final meds = await repo.medications();
      final schedules = await repo.schedules();
      final reminders = await repo.reminders();
      if (!mounted || AuthService().currentUser?.id != uid) return;
      final names = {for (final med in meds) med.id: med.name};
      await Navigator.of(context).push<void>(MaterialPageRoute<void>(
        builder: (_) => ReminderScreen(
          userId: uid,
          reminders: reminders,
          medicationSchedules: {
            for (final s in schedules)
              s.id: '${names[s.medicationId] ?? 'Thuốc'} • '
                  '${s.hour.toString().padLeft(2, '0')}:'
                  '${s.minute.toString().padLeft(2, '0')}',
          },
          scheduleDetails: <String, MedicationSchedule>{
            for (final s in schedules) s.id: s,
          },
          onChanged: (_) {},
        ),
      ));
      if (mounted) await _load();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Không thể tải lịch nhắc. Vui lòng thử lại.'),
      ));
    }
  }

  void _logout() {
    _request++;
    AuthService().logout();
    Navigator.pushNamedAndRemoveUntil(
      context, AppRoutes.login, (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = AuthService().currentUser;
    final profile = user == null ? null : AuthService().getProfile(user.id);
    final fullName = profile?.fullName.trim() ?? '';
    final name = fullName.isNotEmpty ? fullName : user?.username ?? 'bạn';
    final now = DateTime.now();
    const weekdays = ['Thứ Hai', 'Thứ Ba', 'Thứ Tư', 'Thứ Năm',
      'Thứ Sáu', 'Thứ Bảy', 'Chủ nhật'];
    final greeting = now.hour < 12 ? 'Chào buổi sáng'
        : now.hour < 18 ? 'Chào buổi chiều' : 'Chào buổi tối';
    final theme = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: ColorScheme.fromSeed(seedColor: _blue,
        brightness: Brightness.dark),
      scaffoldBackgroundColor: _background,
      navigationBarTheme: NavigationBarThemeData(
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>((states) =>
          TextStyle(
            color: states.contains(WidgetState.selected) ? _blue : const Color(0xFFD8E3F7),
            fontSize: 13,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700 : FontWeight.w500,
          )),
        iconTheme: WidgetStateProperty.resolveWith<IconThemeData>((states) =>
          IconThemeData(color: states.contains(WidgetState.selected)
              ? _blue : const Color(0xFFD8E3F7))),
      ),
    );

    return Theme(
      data: theme,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            stops: [0, 0.38, 0.72, 1],
            colors: [Color(0xFF342775), Color(0xFF4D36A6),
              Color(0xFF2364A5), Color(0xFF078B86)],
          ),
        ),
        child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light.copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: const Color(0xFF23245B),
        ),
        child: Scaffold(
          key: _scaffoldKey,
          backgroundColor: Colors.transparent,
          drawer: _drawer(name, user?.username ?? ''),
          body: SafeArea(
            bottom: false,
            child: RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                children: [
                  Row(children: [
                    Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${weekdays[now.weekday - 1]}, '
                            '${now.day} tháng ${now.month}',
                          style: const TextStyle(color: Color(0xFFDBE5FA), fontSize: 14)),
                        const SizedBox(height: 6),
                        Text('$greeting, $name',
                          style: const TextStyle(color: _ink, fontSize: 25,
                            height: 1.2, fontWeight: FontWeight.w800)),
                      ],
                    )),
                    IconButton(tooltip: 'Nhắc nhở', onPressed: _openReminders,
                      icon: const Icon(Icons.notifications_none_rounded, color: _ink)),
                    IconButton(tooltip: 'Mở menu',
                      onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                      icon: CircleAvatar(radius: 20,
                        backgroundColor: const Color(0xFF46479A),
                        child: Text(name.substring(0, 1).toUpperCase(),
                          style: const TextStyle(color: _blue, fontWeight: FontWeight.bold)))),
                  ]),
                  const SizedBox(height: 22),
                  _hero(),
                  const SizedBox(height: 26),
                  _heading('Tổng quan hôm nay'),
                  const SizedBox(height: 14),
                  LayoutBuilder(builder: (context, constraints) {
                    final columns = constraints.maxWidth < 480 ||
                        MediaQuery.textScalerOf(context).scale(1) > 1.25 ? 1 : 3;
                    final width = (constraints.maxWidth - (columns - 1) * 10) / columns;
                    return Wrap(spacing: 10, runSpacing: 10, children: [
                      SizedBox(width: width, child: _summary(
                        Icons.favorite_border, const Color(0xFFFFA8BE),
                        'Nhịp tim gần nhất', _heart, _heartDetail,
                        () => _navigate(AppRoutes.healthMetrics))),
                      SizedBox(width: width, child: _summary(
                        Icons.water_drop_outlined, _blue,
                        'Nước uống', _water, 'Chạm để ghi nhận', _openWater)),
                      SizedBox(width: width, child: _summary(
                        Icons.bedtime_outlined, const Color(0xFFD7B9FF),
                        'Giấc ngủ hôm nay', _sleep, _sleepDetail,
                        () => _navigate(AppRoutes.sleep))),
                    ]);
                  }),
                  if (_loading) ...[
                    const SizedBox(height: 10),
                    const LinearProgressIndicator(minHeight: 2),
                  ],
                  if (_loadWarning != null) ...[
                    const SizedBox(height: 12),
                    Text(_loadWarning!, style: const TextStyle(
                      color: Color(0xFFFFDFA2), fontSize: 13)),
                  ],
                  const SizedBox(height: 16),
                  _medicineCard(),
                  const SizedBox(height: 26),
                  _heading('Khám phá chức năng'),
                  const SizedBox(height: 14),
                  LayoutBuilder(builder: (context, constraints) {
                    final scaler = MediaQuery.textScalerOf(context);
                    final columns = constraints.maxWidth < 320 ||
                        scaler.scale(1) > 1.3 ? 1 : 2;
                    final width =
                        (constraints.maxWidth - (columns - 1) * 12) / columns;
                    // Trừ padding, icon, khoảng cách và mũi tên đúng như thẻ.
                    final textWidth = width - 24 - 38 - 10 - 3 - 18;
                    var contentHeight = 38.0;
                    for (final feature in _features) {
                      final painter = TextPainter(
                        text: TextSpan(
                          text: feature.title,
                          style: const TextStyle(
                            color: _ink, fontSize: 14, height: 1.3,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        textDirection: Directionality.of(context),
                        textScaler: scaler,
                      )..layout(maxWidth: textWidth > 1 ? textWidth : 1);
                      if (painter.height > contentHeight) {
                        contentHeight = painter.height;
                      }
                      painter.dispose();
                    }
                    final measuredHeight = contentHeight.ceilToDouble() + 38;
                    final cardHeight = measuredHeight < 104 ? 104.0 : measuredHeight;
                    return Wrap(spacing: 12, runSpacing: 12, children: [
                      for (final feature in _features)
                        SizedBox(
                          width: width,
                          height: cardHeight,
                          child: _featureCard(feature),
                        ),
                    ]);
                  }),
                ],
              ),
            ),
          ),
          bottomNavigationBar: NavigationBar(
            backgroundColor: const Color(0xFF23245B),
            surfaceTintColor: Colors.transparent,
            indicatorColor: const Color(0xFF414C91),
            selectedIndex: 0,
            onDestinationSelected: (index) {
              if (index == 0) { unawaited(_load()); }
              if (index == 1) { unawaited(_openReminders()); }
              if (index == 2) { unawaited(_navigate(AppRoutes.profile)); }
            },
            destinations: const [
              NavigationDestination(icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home, color: _blue), label: 'Trang chủ'),
              NavigationDestination(icon: Icon(Icons.notifications_none), label: 'Nhắc nhở'),
              NavigationDestination(icon: Icon(Icons.person_outline), label: 'Cá nhân'),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _heading(String text) => Text(text, style: const TextStyle(
    color: _ink, fontSize: 21, fontWeight: FontWeight.w800));

  Widget _hero() => Container(
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(borderRadius: BorderRadius.circular(24),
      gradient: const LinearGradient(begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF7560D9), Color(0xFF405FC6), Color(0xFF149BA8)])),
    child: Stack(children: [
      const Positioned(right: -5, bottom: -5,
        child: Icon(Icons.favorite_border_rounded, size: 112, color: Color(0x30FFFFFF))),
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: const Color(0xDEFFFFFF),
            borderRadius: BorderRadius.circular(20)),
          child: const Text('SỨC KHỎE HÔM NAY', style: TextStyle(
            color: Color(0xFF087F8D), fontSize: 11, fontWeight: FontWeight.w800))),
        const SizedBox(height: 20),
        const Text('Chăm sóc mình,\nmỗi ngày', style: TextStyle(color: Colors.white,
          fontSize: 26, height: 1.15, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        const Text('Bắt đầu từ những thói quen nhỏ.',
          style: TextStyle(color: Colors.white, fontSize: 14)),
      ]),
    ]),
  );

  Widget _surface({required Widget child, required VoidCallback onTap,
    EdgeInsets padding = const EdgeInsets.all(14)}) => Material(
      color: const Color(0xB51C2A60),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Color(0x667CC7ED))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
    );

  Widget _badge(IconData icon, Color color, {double size = 44}) => Container(
    width: size, height: size,
    decoration: BoxDecoration(color: color.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(14)),
    child: Icon(icon, color: color, size: 26),
  );

  Widget _summary(IconData icon, Color color, String label,
    String value, String detail, VoidCallback onTap) => LayoutBuilder(
      builder: (context, constraints) {
        final horizontal = constraints.maxWidth >= 220;
        final text = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: horizontal
              ? CrossAxisAlignment.start : CrossAxisAlignment.center,
          children: [
            Text(label,
              textAlign: horizontal ? TextAlign.start : TextAlign.center,
              style: const TextStyle(color: Color(0xFFCFDEF2), fontSize: 14)),
            const SizedBox(height: 5),
            Text(value,
              textAlign: horizontal ? TextAlign.start : TextAlign.center,
              style: TextStyle(color: _ink, fontSize: horizontal ? 22 : 18,
                height: 1.2, fontWeight: FontWeight.w800)),
            if (detail.isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(detail,
                textAlign: horizontal ? TextAlign.start : TextAlign.center,
                style: const TextStyle(color: Color(0xFFCFDEF2), fontSize: 12)),
            ],
          ],
        );
        return _surface(
          onTap: onTap,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: horizontal
              ? Row(children: [
                  _badge(icon, color, size: 52),
                  const SizedBox(width: 16),
                  Expanded(child: text),
                  const SizedBox(width: 6),
                  const Icon(Icons.chevron_right,
                    size: 20, color: Color(0xFFB9D5F5)),
                ])
              : Column(mainAxisSize: MainAxisSize.min, children: [
                  _badge(icon, color, size: 48),
                  const SizedBox(height: 12),
                  text,
                ]),
        );
      },
    );

  Widget _medicineCard() => _surface(
    onTap: () => _navigate(AppRoutes.medication),
    child: Row(children: [
      _badge(Icons.medication_outlined, const Color(0xFFFFD185)),
      const SizedBox(width: 12),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Lịch uống thuốc', style: TextStyle(color: _ink,
          fontSize: 17, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(_medicine, style: const TextStyle(color: Color(0xFFCFDEF2), fontSize: 13)),
        const SizedBox(height: 7),
        Text(_hasSchedules ? 'Xem lịch →' : 'Quản lý / tạo lịch →',
          style: const TextStyle(color: _blue, fontSize: 13, fontWeight: FontWeight.w700)),
      ])),
      const Icon(Icons.chevron_right, color: Color(0xFFB9D5F5)),
    ]),
  );

  Widget _featureCard(_Feature feature) => _surface(
    onTap: () => _navigate(feature.route),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 18),
    child: Row(children: [
      _badge(feature.icon, feature.color, size: 38),
      const SizedBox(width: 10),
      Expanded(child: Text(feature.title, style: const TextStyle(color: _ink,
        fontSize: 14, height: 1.3, fontWeight: FontWeight.w700))),
      const SizedBox(width: 3),
      const Icon(Icons.chevron_right, size: 18, color: Color(0xFFB9D5F5)),
    ]),
  );

  Widget _drawer(String name, String username) => Drawer(
    backgroundColor: const Color(0xFF28275F),
    child: SafeArea(child: ListView(padding: EdgeInsets.zero, children: [
      Padding(padding: const EdgeInsets.all(24), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          _badge(Icons.person_outline, _blue, size: 54),
          const SizedBox(height: 12),
          Text(name, style: const TextStyle(color: _ink, fontSize: 20,
            fontWeight: FontWeight.bold)),
          Text('Tài khoản: $username', style: const TextStyle(color: Color(0xFFCFDEF2))),
        ])),
      ListTile(leading: const Icon(Icons.home_outlined, color: _blue),
        title: const Text('Trang chủ'), selected: true,
        onTap: () => Navigator.of(context).pop()),
      for (final feature in _features)
        ListTile(leading: Icon(feature.icon, color: feature.color),
          title: Text(feature.title), onTap: () {
            Navigator.of(context).pop();
            unawaited(_navigate(feature.route));
          }),
      const Divider(),
      ListTile(leading: const Icon(Icons.logout, color: const Color(0xFFFFB1BD)),
        title: const Text('Đăng xuất', style: TextStyle(color: const Color(0xFFFFB1BD))),
        onTap: _logout),
    ])),
  );
}
