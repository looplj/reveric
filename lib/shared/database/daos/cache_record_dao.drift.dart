// dart format width=80
// ignore_for_file: type=lint
part of 'cache_record_dao.dart';

mixin _$CacheRecordDaoMixin on DatabaseAccessor<AppDatabase> {
  $CacheRecordsTable get cacheRecords => attachedDatabase.cacheRecords;
  CacheRecordDaoManager get managers => CacheRecordDaoManager(this);
}

class CacheRecordDaoManager {
  final _$CacheRecordDaoMixin _db;
  CacheRecordDaoManager(this._db);
  $$CacheRecordsTableTableManager get cacheRecords =>
      $$CacheRecordsTableTableManager(_db.attachedDatabase, _db.cacheRecords);
}
