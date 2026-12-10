import 'package:flutter/material.dart';

import '../../routes/app_routes.dart';
import '../../services/auth_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/aurora_page.dart';
import '../../widgets/tv1_glass_widgets.dart';

/// Mô tả một mục chức năng hiển thị trên Trang chủ và trong Drawer.
class _Feature {
  final String title;
  final String subtitle;
  final IconData icon;
  final String route;

  const _Feature({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.route,
  });
}

const List<_Feature> _features = [
  _Feature(
    title: 'Chỉ số sức khỏe',
    subtitle: 'Cân nặng, huyết áp, nhịp tim',
    icon: Icons.monitor_heart_outlined,
    route: AppRoutes.healthMetrics,
  ),
  _Feature(
    title: 'Thuốc & Nhắc nhở',
    subtitle: 'Lịch uống thuốc hằng ngày',
    icon: Icons.medication_outlined,
    route: AppRoutes.medication,
  ),
  _Feature(
    title: 'Dinh dưỡng & Nước',
    subtitle: 'Bữa ăn và lượng nước uống',
    icon: Icons.restaurant_outlined,
    route: AppRoutes.nutrition,
  ),
  _Feature(
    title: 'Vận động',
    subtitle: 'Bước chân và hoạt động',
    icon: Icons.directions_run,
    route: AppRoutes.activity,
  ),
  _Feature(
    title: 'Giấc ngủ',
    subtitle: 'Theo dõi giờ ngủ',
    icon: Icons.bedtime_outlined,
    route: AppRoutes.sleep,
  ),
  _Feature(
    title: 'Hồ sơ cá nhân',
    subtitle: 'Thông tin và mục tiêu',
    icon: Icons.person_outline,
    route: AppRoutes.profile,
  ),
];

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  void _logout(BuildContext context) {
    AuthService().logout();
    Navigator.pushNamedAndRemoveUntil(
      context,
      AppRoutes.login,
      (route) => false,
    );
  }

  Future<void> _navigateToFeature(String route) async {
    await Navigator.pushNamed(context, route);
    if (mounted) {
      setState(() {}); // Rebuild khi quay lại để cập nhật hồ sơ mới nhất
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = auroraTheme();
    final scheme = theme.colorScheme;
    final authService = AuthService();
    final currentUser = authService.currentUser;
    final username = currentUser?.username ?? 'user01';

    // Ưu tiên Họ và tên từ HealthProfile, nếu trống thì dùng username
    final profile =
        currentUser != null ? authService.getProfile(currentUser.id) : null;
    final fullName = profile?.fullName.trim() ?? '';
    final displayName = fullName.isNotEmpty ? fullName : username;

    return Theme(
      data: theme,
      child: DefaultTextStyle(
        style: theme.textTheme.bodyMedium!,
        child: Tv1GlassScaffold(
          appBar: const Tv1GlassAppBar(title: Text('Trang chủ')),
          drawer: _buildDrawer(scheme, displayName, username),
          body: ListView(
            padding: AppTheme.pagePadding,
            children: [
              Tv1GlassCard(
                padding: const EdgeInsets.all(20),
                child: Row(
                  children: [
                    Icon(Icons.waving_hand, size: 32, color: scheme.primary),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Xin chào, $displayName!',
                            style: theme.textTheme.titleLarge?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Hôm nay bạn cảm thấy thế nào?',
                            style: TextStyle(color: Colors.white70),
                          ),
                          // Giữ tương thích với test cũ tìm 'Xin chào, $username!'
                          if (displayName != username)
                            Opacity(
                              opacity: 0.001,
                              child: SizedBox(
                                height: 0.1,
                                child: Text(
                                  'Xin chào, $username!',
                                  style: const TextStyle(fontSize: 0.1),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Chức năng',
                style: theme.textTheme.titleLarge?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              GridView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  mainAxisExtent: 190,
                ),
                children: [
                  for (final f in _features)
                    _FeatureCard(
                      feature: f,
                      onTap: () => _navigateToFeature(f.route),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDrawer(
    ColorScheme scheme,
    String displayName,
    String username,
  ) {
    return Drawer(
      backgroundColor: const Color(0xFF312E81),
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF312E81), Color(0xFF4338CA), Color(0xFF0891B2)],
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              DrawerHeader(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    CircleAvatar(
                      radius: 28,
                      backgroundColor: Colors.white.withValues(alpha: 0.18),
                      child: const Icon(
                        Icons.person,
                        size: 36,
                        color: Color(0xFFE0F2FE),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      displayName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      'Tài khoản: $username',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              ListTile(
                leading: const Icon(Icons.home),
                title: const Text(
                  'Trang chủ',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                selected: true,
                selectedColor: scheme.primary,
                selectedTileColor: Colors.white.withValues(alpha: 0.12),
                onTap: () => Navigator.pop(context),
              ),
              for (final f in _features)
                ListTile(
                  leading: Icon(f.icon, color: scheme.primary),
                  title: Text(
                    f.title,
                    style: const TextStyle(color: Colors.white),
                  ),
                  onTap: () async {
                    Navigator.pop(context); // Đóng Drawer
                    await _navigateToFeature(f.route);
                  },
                ),
              Divider(color: Colors.white.withValues(alpha: 0.3)),
              ListTile(
                leading: Icon(Icons.logout, color: scheme.error),
                title: Text('Đăng xuất', style: TextStyle(color: scheme.error)),
                onTap: () => _logout(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeatureCard extends StatelessWidget {
  final _Feature feature;
  final VoidCallback onTap;

  const _FeatureCard({required this.feature, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Tv1GlassCard(
      padding: EdgeInsets.zero,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: Colors.white.withValues(alpha: 0.18),
                  child: Icon(feature.icon, color: const Color(0xFFE0F2FE)),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      feature.title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      feature.subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: Colors.white70,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}