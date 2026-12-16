import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../models/health_metric.dart';
import '../utils/database_helper.dart';

/// Lớp Repository phụ trách truy vấn và thao tác dữ liệu bảng `health_metrics` trên SQLite.
/// Đồng thời duy trì bộ đệm đồng bộ theo `user_id` để hỗ trợ truy xuất tức thì
/// (tương thích với `CalorieCalculator`).
class HealthMetricRepository extends ChangeNotifier {
  static final HealthMetricRepository _instance =
      HealthMetricRepository._internal();

  factory HealthMetricRepository() => _instance;

  final Future<Database> Function() _open;
  HealthMetricRepository._internal()
    : _open = (() => DatabaseHelper().database);

  /// Dùng cùng logic chạy thật với database kiểm thử riêng.
  HealthMetricRepository.forTesting(this._open);

  List<HealthMetric> _metrics = [];

  /// Chỉ đưa mẫu vào RAM khi test chủ động gọi, không ghi vào SQLite.
  void resetForTesting({int userId = 1}) {
    _metrics = HealthMetric.sampleData(userId: userId);
    notifyListeners();
  }

  /// SQLite là nguồn dữ liệu chính; đọc lỗi phải báo cho nơi gọi.
  Future<List<HealthMetric>> fetchAllByUser(int userId) async {
    final db = await _open();
    final rows = await db.query(
      'health_metrics',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'recorded_at DESC, id DESC',
    );
    final loaded = rows.map((r) => HealthMetric.fromMap(r)).toList();
    _replaceUserCache(userId, loaded);
    return loaded;
  }

  /// Giữ tham số sqliteOnly để tương thích nơi gọi cũ.
  /// Luôn đọc SQLite; không có bản ghi trả null, đọc lỗi thì ném lỗi.
  Future<HealthMetric?> fetchLatestByUser(
    int userId,
    String metricType, {
    bool sqliteOnly = false,
  }) async {
    final db = await _open();
    final rows = await db.query(
      'health_metrics',
      where: 'user_id = ? AND metric_type = ?',
      whereArgs: [userId, metricType],
      orderBy: 'recorded_at DESC, id DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : HealthMetric.fromMap(rows.first);
  }

  Future<List<HealthMetric>> fetchFilteredByUser({
    required int userId,
    required String metricType,
    required DateTime since,
  }) async {
    final db = await _open();
    final rows = await db.query(
      'health_metrics',
      where: 'user_id = ? AND metric_type = ? AND recorded_at >= ?',
      whereArgs: [userId, metricType, since.toIso8601String()],
      orderBy: 'recorded_at ASC, id ASC',
    );
    return rows.map((r) => HealthMetric.fromMap(r)).toList();
  }

  /// Chỉ cập nhật RAM sau khi SQLite ghi thành công.
  Future<HealthMetric> insertMetric(HealthMetric metric) async {
    final db = await _open();
    final values = Map<String, Object?>.from(metric.toMap())..remove('id');
    final insertedId = await db.insert('health_metrics', values);
    final saved = metric.copyWith(id: insertedId);
    _upsertCache(saved);
    notifyListeners();
    return saved;
  }

  /// Publish a row only after its enclosing SQLite transaction committed.
  void cacheCommittedMetric(HealthMetric metric) {
    _upsertCache(metric);
    notifyListeners();
  }

  Future<HealthMetric> updateMetric(HealthMetric metric) async {
    if (metric.id == null) {
      throw ArgumentError('Không thể cập nhật bản ghi chưa có ID.');
    }
    final updated = metric.copyWith(updatedAt: DateTime.now());
    final db = await _open();
    final values = Map<String, Object?>.from(updated.toMap())..remove('id');
    final count = await db.update(
      'health_metrics',
      values,
      where: 'id = ? AND user_id = ?',
      whereArgs: [updated.id, updated.userId],
    );
    if (count == 0) {
      throw StateError('Chỉ số sức khỏe không tồn tại trong tài khoản.');
    }
    _upsertCache(updated);
    notifyListeners();
    return updated;
  }

  Future<bool> deleteMetric(int id, {int? userId}) async {
    final db = await _open();
    final count = await db.delete(
      'health_metrics',
      where: userId != null ? 'id = ? AND user_id = ?' : 'id = ?',
      whereArgs: userId != null ? [id, userId] : [id],
    );
    if (count == 0) {
      throw StateError('Chỉ số sức khỏe không tồn tại trong tài khoản.');
    }
    _removeFromCache(id, userId: userId);
    notifyListeners();
    // Thành công được xác định bằng SQLite, kể cả RAM chưa tải bản ghi.
    return true;
  }

  // ---------------------------------------------------------------------------
  // ĐỒNG BỘ CACHE & CÁC HÀM TRUY XUẤT TỨC THÌ (TƯƠNG THÍCH NGƯỢC)
  // ---------------------------------------------------------------------------

  void _replaceUserCache(int userId, List<HealthMetric> userMetrics) {
    _metrics.removeWhere((m) => m.userId == userId);
    _metrics.addAll(userMetrics);
    notifyListeners();
  }

  void _upsertCache(HealthMetric metric) {
    final index = _metrics.indexWhere((m) => m.id == metric.id);
    if (index != -1) {
      _metrics[index] = metric;
    } else {
      _metrics.add(metric);
    }
  }

  bool _removeFromCache(int id, {int? userId}) {
    final index = _metrics.indexWhere(
      (m) => m.id == id && (userId == null || m.userId == userId),
    );
    if (index != -1) {
      _metrics.removeAt(index);
      return true;
    }
    return false;
  }

  /// Lấy toàn bộ bản ghi của một tài khoản cụ thể, sắp xếp mới nhất trước.
  List<HealthMetric> getAllForUser(int userId) {
    final list = _metrics.where((m) => m.userId == userId).toList();
    list.sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    return list;
  }

  /// Lấy toàn bộ bản ghi trong bộ đệm, sắp xếp mới nhất trước.
  List<HealthMetric> getAll({int? userId}) {
    final list = userId != null
        ? _metrics.where((m) => m.userId == userId).toList()
        : List<HealthMetric>.from(_metrics);
    list.sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    return list;
  }

  /// Lấy bản ghi gần nhất theo loại chỉ số.
  HealthMetric? getLatest(String type, {int? userId}) {
    final filtered = _metrics
        .where(
          (m) => m.metricType == type && (userId == null || m.userId == userId),
        )
        .toList();
    if (filtered.isEmpty) return null;
    filtered.sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    return filtered.first;
  }

  /// Chỉ số mới nhất của một tài khoản cụ thể (được gọi bởi `CalorieCalculator`).
  HealthMetric? getLatestForUser(int userId, String type) {
    final filtered = _metrics
        .where((m) => m.userId == userId && m.metricType == type)
        .toList();
    if (filtered.isEmpty) return null;
    filtered.sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    return filtered.first;
  }

  /// Các tên hàm cũ vẫn dùng được; nơi gọi cần await để nhận lỗi lưu.
  Future<HealthMetric> add(HealthMetric metric) => insertMetric(metric);

  Future<HealthMetric> update(HealthMetric metric) => updateMetric(metric);

  Future<bool> delete(int id, {int? userId}) =>
      deleteMetric(id, userId: userId);

  /// Lọc dữ liệu theo loại chỉ số và mốc thời gian, sắp xếp tăng dần cho biểu đồ.
  List<HealthMetric> getFiltered({
    required String metricType,
    required DateTime since,
    int? userId,
  }) {
    final filtered = _metrics
        .where(
          (m) =>
              m.metricType == metricType &&
              (userId == null || m.userId == userId) &&
              (m.recordedAt.isAfter(since) ||
                  m.recordedAt.isAtSameMomentAs(since)),
        )
        .toList();
    filtered.sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
    return filtered;
  }
}
