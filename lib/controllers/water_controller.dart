import 'package:flutter/foundation.dart';

import '../models/water_record.dart';
import '../repositories/water_repository.dart';
import '../services/auth_service.dart';

/// Controller theo dõi nước. Không sử dụng user ID mặc định.
class WaterController extends ChangeNotifier {
  WaterController._internal()
    : _repositoryFactory = _createRepository,
      _now = DateTime.now;

  static final WaterController _instance = WaterController._internal();

  factory WaterController() => _instance;

  WaterController.forTesting(
    WaterRepository repository, {
    DateTime Function()? now,
  }) : _repositoryFactory = _createTestingRepository(repository),
       _now = now ?? DateTime.now;

  static WaterRepository _createRepository(int userId) {
    return WaterRepository(userId);
  }

  static WaterRepository Function(int) _createTestingRepository(
    WaterRepository repository,
  ) {
    return (int userId) {
      return repository;
    };
  }

  final WaterRepository Function(int userId) _repositoryFactory;
  final DateTime Function() _now;

  WaterRepository? _repository;

  int? _userId;
  bool _isLoading = false;
  String? _errorMessage;
  String? _refreshWarning;
  DateTime? _loadedDate;

  int waterGoalMl = 2000;

  List<WaterRecord> _waterHistory = [];

  int? get currentUserId => _userId;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  String? get refreshWarning => _refreshWarning;
  DateTime? get loadedDate => _loadedDate;

  List<WaterRecord> get waterHistory => List.unmodifiable(_waterHistory);

  int get todayWaterTotalMl {
    final now = _now();

    return _waterHistory
        .where((record) {
          final date = record.recordedAt;

          return date.year == now.year &&
              date.month == now.month &&
              date.day == now.day;
        })
        .fold<int>(0, (total, record) => total + record.amountMl);
  }

  bool get hasExceededWaterGoal => todayWaterTotalMl > waterGoalMl;

  int get exceededWaterMl {
    return hasExceededWaterGoal ? todayWaterTotalMl - waterGoalMl : 0;
  }

  int _resolveUserId([int? userId]) {
    final uid = userId ?? AuthService().currentUser?.id;

    if (uid == null || uid <= 0) {
      throw StateError(
        'Không tìm thấy tài khoản đăng nhập. Vui lòng đăng nhập lại.',
      );
    }

    return uid;
  }

  DateTime _today() {
    final current = _now();

    return DateTime(current.year, current.month, current.day);
  }

  Future<void> ensureLoaded({bool force = false, int? userId}) async {
    final uid = _resolveUserId(userId);
    final loaded = _loadedDate;
    final today = _today();

    final sameDay =
        loaded != null &&
        loaded.year == today.year &&
        loaded.month == today.month &&
        loaded.day == today.day;

    if (!force && _userId == uid && sameDay && _errorMessage == null) {
      return;
    }

    await loadForUser(uid);
  }

  Future<void> loadForUser(int userId) async {
    if (userId <= 0) {
      throw ArgumentError('User ID không hợp lệ.');
    }

    final changedUser = _userId != userId;

    _isLoading = true;
    _errorMessage = null;
    _refreshWarning = null;

    if (changedUser) {
      _userId = null;
      _loadedDate = null;
      _waterHistory = [];
      waterGoalMl = 2000;
      _repository = null;
    }

    notifyListeners();

    try {
      final repository = _repositoryFactory(userId);
      final snapshot = await repository.fetchSnapshot();

      _repository = repository;
      _userId = userId;
      waterGoalMl = snapshot.goalMl;
      _waterHistory = snapshot.records;
      _loadedDate = _today();
    } catch (e) {
      _errorMessage = e.toString();
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  WaterRepository get _activeRepository {
    final repository = _repository;

    if (_userId == null || repository == null) {
      throw StateError(
        'WaterController chưa được khởi tạo cho tài khoản hiện tại.',
      );
    }

    return repository;
  }

  int get _requiredUserId {
    final userId = _userId;

    if (userId == null || userId <= 0 || _repository == null) {
      throw StateError(
        'WaterController chưa được khởi tạo cho tài khoản hiện tại.',
      );
    }

    return userId;
  }

  Future<void> _refreshAfterSuccessfulWrite(int userId) async {
    if (_userId != userId) return;

    try {
      await loadForUser(userId);
      _refreshWarning = null;
    } catch (_) {
      // Việc ghi DB đã thành công; refresh thất bại không được
      // báo là ghi thất bại.
      _refreshWarning =
          'Dữ liệu đã lưu thành công nhưng chưa tải lại được. '
          'Không cần lưu lại lần nữa.';

      notifyListeners();
    }
  }

  Future<WaterRecord> addWater(int amountMl) async {
    final uid = _requiredUserId;
    final repository = _activeRepository;

    final record = await repository.addWater(amountMl);

    // Cập nhật cache ngay; sau đó thử đồng bộ lại.
    if (_userId == uid && identical(_repository, repository)) {
      _waterHistory.insert(0, record);
      _loadedDate = _today();
      notifyListeners();
    }

    await _refreshAfterSuccessfulWrite(uid);

    return record;
  }

  Future<void> updateWaterRecord({
    required int recordId,
    required int amountMl,
  }) async {
    final uid = _requiredUserId;
    final repository = _activeRepository;

    await repository.updateWaterRecord(recordId: recordId, amountMl: amountMl);

    // SQLite đã cập nhật thành công: cập nhật cache ngay.
    if (_userId == uid && identical(_repository, repository)) {
      _waterHistory = _waterHistory
          .map(
            (record) => record.id == recordId
                ? WaterRecord(
                    id: record.id,
                    userId: record.userId,
                    amountMl: amountMl,
                    recordedAt: record.recordedAt,
                  )
                : record,
          )
          .toList();

      notifyListeners();
    }

    await _refreshAfterSuccessfulWrite(uid);
  }

  Future<void> deleteWaterRecord(int recordId) async {
    final uid = _requiredUserId;
    final repository = _activeRepository;

    await repository.deleteWaterRecord(recordId);

    if (_userId == uid && identical(_repository, repository)) {
      _waterHistory.removeWhere((record) => record.id == recordId);
      notifyListeners();
    }

    await _refreshAfterSuccessfulWrite(uid);
  }

  Future<void> updateWaterGoal(int goalMl) async {
    final userId = _requiredUserId;
    final repository = _activeRepository;

    await repository.updateGoal(goalMl);

    // Không ghi đè cache của tài khoản khác nếu người dùng đổi
    // tài khoản trong lúc thao tác SQLite đang thực hiện.
    if (_userId != userId || !identical(_repository, repository)) {
      return;
    }

    waterGoalMl = goalMl;
    notifyListeners();
  }

  Future<void> refresh() async {
    await loadForUser(_resolveUserId());
  }
}
