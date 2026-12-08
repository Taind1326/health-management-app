import 'package:sqflite/sqflite.dart';

import '../models/water_record.dart';
import '../utils/database_helper.dart';

class WaterSnapshot {
  final int goalMl;
  final List<WaterRecord> records;

  const WaterSnapshot({
    required this.goalMl,
    required this.records,
  });
}

/// Repository Water: mọi thao tác đọc/ghi đều ràng buộc với userId.
class WaterRepository {
  final int userId;
  final Future<Database> Function() _open;

  WaterRepository(
    this.userId, {
    Future<Database> Function()? open,
  }) : _open = open ?? (() => DatabaseHelper.instance.database) {
    if (userId <= 0) {
      throw ArgumentError('User ID không hợp lệ.');
    }
  }

  Future<void> _ensureUser(DatabaseExecutor executor) async {
    final rows = await executor.query(
      'users',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [userId],
      limit: 1,
    );

    if (rows.isEmpty) {
      throw StateError('Tài khoản không còn tồn tại.');
    }

    await DatabaseHelper.ensureUserSettings(executor, userId);
  }

  Future<WaterSnapshot> fetchSnapshot() async {
    final db = await _open();

    await db.transaction((txn) => _ensureUser(txn));

    final settings = await db.query(
      'user_settings',
      columns: ['water_goal_ml'],
      where: 'user_id = ?',
      whereArgs: [userId],
      limit: 1,
    );

    final rows = await db.query(
      'water_records',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'recorded_at DESC, id DESC',
    );

    return WaterSnapshot(
      goalMl: (settings.first['water_goal_ml'] as num).toInt(),
      records: rows.map(WaterRecord.fromMap).toList(),
    );
  }

  Future<WaterRecord> addWater(
    int amountMl, {
    DateTime? recordedAt,
  }) async {
    if (amountMl <= 0 || amountMl > 100000) {
      throw ArgumentError('Lượng nước phải từ 1 đến 100000 ml.');
    }

    final date = recordedAt ?? DateTime.now();
    final db = await _open();

    final id = await db.transaction((txn) async {
      await _ensureUser(txn);

      return txn.insert('water_records', {
        'user_id': userId,
        'amount_ml': amountMl,
        'recorded_at': date.toIso8601String(),
      });
    });

    return WaterRecord(
      id: id,
      userId: userId,
      amountMl: amountMl,
      recordedAt: date,
    );
  }

  Future<void> updateWaterRecord({
    required int recordId,
    required int amountMl,
  }) async {
    if (amountMl <= 0 || amountMl > 100000) {
      throw ArgumentError('Lượng nước phải từ 1 đến 100000 ml.');
    }

    final db = await _open();

    final changed = await db.update(
      'water_records',
      {'amount_ml': amountMl},
      where: 'id = ? AND user_id = ?',
      whereArgs: [recordId, userId],
    );

    if (changed != 1) {
      throw StateError(
        'Bản ghi nước không tồn tại hoặc không thuộc tài khoản.',
      );
    }
  }

  Future<void> deleteWaterRecord(int recordId) async {
    final db = await _open();

    final deleted = await db.delete(
      'water_records',
      where: 'id = ? AND user_id = ?',
      whereArgs: [recordId, userId],
    );

    if (deleted != 1) {
      throw StateError(
        'Bản ghi nước không tồn tại hoặc không thuộc tài khoản.',
      );
    }
  }

  Future<void> updateGoal(int goalMl) async {
    if (goalMl <= 0 || goalMl > 100000) {
      throw ArgumentError('Mục tiêu nước phải từ 1 đến 100000 ml.');
    }

    final db = await _open();

    await db.transaction((txn) async {
      await _ensureUser(txn);

      await txn.update(
        'user_settings',
        {'water_goal_ml': goalMl},
        where: 'user_id = ?',
        whereArgs: [userId],
      );
    });
  }
}