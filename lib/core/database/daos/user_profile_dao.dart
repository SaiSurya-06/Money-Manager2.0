import '../database.dart';
import '../../../models/user_profile.dart';

class UserProfileDao {
  final AppDatabase _dbProvider = AppDatabase.instance;

  Future<int> insertProfile(
    UserProfile profile, {
    required Future<void> Function(int id) saveCredentials,
  }) async {
    try {
      final db = await _dbProvider.database;
      return await db.transaction((txn) async {
        final id = await txn.insert('user_profile', profile.toMap());
        await saveCredentials(id);
        return id;
      });
    } catch (e) {
      throw Exception('UserProfileDao.insertProfile failed: $e');
    }
  }

  Future<int> updateProfile(UserProfile profile) async {
    try {
      final db = await _dbProvider.database;
      return await db.update(
        'user_profile',
        profile.toMap()..remove('pin_hash'),
        where: 'id = ?',
        whereArgs: [profile.id],
      );
    } catch (e) {
      throw Exception('UserProfileDao.updateProfile failed: $e');
    }
  }

  /// Every profile opens the same ledger, so they all show the same currency.
  Future<int> setLedgerCurrency(String currency) async {
    final db = await _dbProvider.database;
    return db.update('user_profile', {'preferred_currency': currency});
  }

  Future<int> replacePinHash(int id, String previous, String replacement) async {
    final db = await _dbProvider.database;
    return db.update(
      'user_profile',
      {'pin_hash': replacement},
      where: 'id = ? AND pin_hash = ?',
      whereArgs: [id, previous],
    );
  }

  Future<UserProfile?> getProfile() async {
    try {
      final db = await _dbProvider.database;
      final maps = await db.query(
        'user_profile',
        orderBy: 'id ASC',
        limit: 1,
      );
      if (maps.isEmpty) return null;
      return UserProfile.fromMap(maps.first);
    } catch (e) {
      throw Exception('UserProfileDao.getProfile failed: $e');
    }
  }

  Future<List<UserProfile>> getAllProfiles() async {
    try {
      final db = await _dbProvider.database;
      final maps = await db.query('user_profile', orderBy: 'id ASC');
      return maps.map((m) => UserProfile.fromMap(m)).toList();
    } on NewerDatabaseException {
      rethrow; // the lock screen needs the type to ask for an update
    } on DatabaseUpgradeException {
      rethrow; // the start screen explains that the data is safe and offers a retry
    } catch (e) {
      throw Exception('UserProfileDao.getAllProfiles failed: $e');
    }
  }

  Future<UserProfile?> getProfileById(int id) async {
    try {
      final db = await _dbProvider.database;
      final maps = await db.query(
        'user_profile',
        where: 'id = ?',
        whereArgs: [id],
      );
      if (maps.isEmpty) return null;
      return UserProfile.fromMap(maps.first);
    } catch (e) {
      throw Exception('UserProfileDao.getProfileById failed: $e');
    }
  }
}
