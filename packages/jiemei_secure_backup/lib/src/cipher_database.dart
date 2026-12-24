import 'dart:io';
import 'dart:ffi';
import 'package:ffi/ffi.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:sqlite3/sqlite3.dart';
import 'native_crypto.dart';

/// SQLCipher连接：禁止普通SQLite或错误密钥自动回退。
class CipherDatabase {
  /// 用SQLCipher导出一致的密文快照，可使用不同于本机库的单包密钥。
  /// 调用者必须在同一安全会话中串行执行，不复制活动主文件遗漏WAL。
  static void exportSnapshot(Database source, String path, SecureKey key) {
    if (key.length != 32 ||
        !File(path).isAbsolute ||
        FileSystemEntity.typeSync(path, followLinks: false) !=
            FileSystemEntityType.notFound) {
      throw ArgumentError('快照须为不存在的绝对路径且密钥为256位');
    }
    final temporary = File(
      path,
    ).parent.createTempSync('.jiemei-encrypted-snapshot-');
    final staged = File('${temporary.path}/snapshot.sqlite');
    final version =
        source.select('PRAGMA user_version').first.values.first as int;
    var attached = false;
    var transaction = false;
    try {
      key.runUnlockedSync((bytes) {
        final hex = bytes
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join();
        try {
          source.execute("ATTACH DATABASE ? AS jmbk_export KEY \"x'$hex'\"", [
            staged.path,
          ]);
        } catch (_) {
          // SqliteException.causingStatement可能包含完整密钥，禁止向外传播。
          throw StateError('SQLCipher快照连接失败');
        }
      });
      attached = true;
      source.execute('BEGIN');
      transaction = true;
      source.select("SELECT sqlcipher_export('jmbk_export')");
      source.execute('PRAGMA jmbk_export.user_version = $version');
      source.execute('COMMIT');
      transaction = false;
      source.execute('DETACH DATABASE jmbk_export');
      attached = false;
      final check = open(staged.path, key, readOnly: true);
      try {
        if (check.select('PRAGMA integrity_check').first.values.first != 'ok') {
          throw StateError('密文快照完整性检查失败');
        }
      } finally {
        check.close();
      }
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw StateError('快照目标出现竞争文件，拒绝覆盖');
      }
      publishNoReplace(staged, path);
    } catch (_) {
      if (transaction) {
        source.execute('ROLLBACK');
      }
      if (attached) {
        source.execute('DETACH DATABASE jmbk_export');
      }
      rethrow;
    } finally {
      temporary.deleteSync(recursive: true);
    }
  }

  /// 原子无覆盖发布。Windows MoveFileEx不设置REPLACE_EXISTING；其他
  /// 平台用同卷link的EEXIST语义，避免检查后rename覆盖竞争文件。
  static void publishNoReplace(File staged, String destination) {
    if (Platform.isWindows) {
      final move = DynamicLibrary.open('kernel32.dll')
          .lookupFunction<
            Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Uint32),
            int Function(Pointer<Utf16>, Pointer<Utf16>, int)
          >('MoveFileExW');
      final from = staged.path.toNativeUtf16();
      final to = destination.toNativeUtf16();
      try {
        if (move(from, to, 8) == 0) {
          throw FileSystemException('密文发布失败：目标已存在或不可写', destination);
        }
      } finally {
        calloc.free(from);
        calloc.free(to);
      }
    } else if (Platform.isAndroid) {
      publishExclusiveCopy(staged, destination);
    } else {
      final library = Platform.isMacOS
          ? '/usr/lib/libSystem.B.dylib'
          : 'libc.so.6';
      final link = DynamicLibrary.open(library)
          .lookupFunction<
            Int32 Function(Pointer<Utf8>, Pointer<Utf8>),
            int Function(Pointer<Utf8>, Pointer<Utf8>)
          >('link');
      final from = staged.path.toNativeUtf8();
      final to = destination.toNativeUtf8();
      try {
        if (link(from, to) != 0) {
          throw FileSystemException('密文发布失败：目标已存在或不可写', destination);
        }
        staged.deleteSync();
      } finally {
        calloc.free(from);
        calloc.free(to);
      }
    }
  }

  /// Android code_cache volume may reject hard links. Create the destination
  /// exclusively, copy and flush bytes, and remove only our partial output.
  static void publishExclusiveCopy(File staged, String destination) {
    RandomAccessFile? output;
    var created = false;
    try {
      File(destination).createSync(exclusive: true);
      created = true;
      output = File(destination).openSync(mode: FileMode.writeOnly);
      final input = staged.openSync(mode: FileMode.read);
      try {
        while (true) {
          final chunk = input.readSync(64 * 1024);
          if (chunk.isEmpty) break;
          output.writeFromSync(chunk);
        }
      } finally {
        input.closeSync();
      }
      output.flushSync();
      output.closeSync();
      output = null;
      staged.deleteSync();
    } catch (_) {
      try {
        output?.closeSync();
      } catch (_) {}
      if (created) {
        try {
          File(destination).deleteSync();
        } catch (_) {}
      }
      throw FileSystemException('密文发布失败：目标已存在或不可写', destination);
    }
  }

  static Database open(String path, SecureKey key, {bool readOnly = false}) {
    if (key.length != 32) throw ArgumentError('资料库密钥须为256位');
    final database = sqlite3.open(
      path,
      mode: readOnly ? OpenMode.readOnly : OpenMode.readWriteCreate,
    );
    try {
      // 官方hook预编译库未导出sqlite3_key；使用SQLCipher支持的raw-key
      // PRAGMA。只在此同步作用域短时生成hex，不持久化/记录。Dart字符串
      // 无法保证擦除；原生密钥零拷贝加固须使用定制导出库，不能虚称完成。
      key.runUnlockedSync((bytes) {
        final hex = bytes
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join();
        try {
          database.execute("PRAGMA key = \"x'$hex'\"");
        } catch (_) {
          throw StateError('SQLCipher密钥设置失败');
        }
      });
      final version = database.select('PRAGMA cipher_version');
      if (version.isEmpty || version.first.values.first.toString().isEmpty) {
        throw StateError('未加载SQLCipher，拒绝打开资料库');
      }
      database.select('SELECT count(*) FROM sqlite_master');
      database.execute('PRAGMA temp_store = MEMORY');
      return database;
    } catch (_) {
      database.close();
      rethrow;
    }
  }

  /// 隔离临时目录上的真实原生验证，不触及客户数据库。
  static Future<CipherProbe> probe(NativeCrypto crypto) async {
    final directory = await Directory.systemTemp.createTemp(
      'jiemei-cipher-probe-',
    );
    final file = File('${directory.path}/test.sqlite');
    final key = crypto.newKey();
    final wrong = crypto.newKey();
    try {
      final db = open(file.path, key);
      final version = db
          .select('PRAGMA cipher_version')
          .first
          .values
          .first
          .toString();
      db.execute('CREATE TABLE secret(value TEXT NOT NULL)');
      db.execute('INSERT INTO secret VALUES (?)', ['洁美库存资料']);
      db.close();
      final reopened = open(file.path, key, readOnly: true);
      final correct =
          reopened.select('SELECT value FROM secret').first['value'] ==
          '洁美库存资料';
      reopened.close();
      var wrongRejected = false;
      try {
        open(file.path, wrong, readOnly: true).close();
      } catch (_) {
        wrongRejected = true;
      }
      var emptyRejected = false;
      final plain = sqlite3.open(file.path, mode: OpenMode.readOnly);
      try {
        plain.select('SELECT value FROM secret');
      } catch (_) {
        emptyRejected = true;
      } finally {
        plain.close();
      }
      return CipherProbe(version, correct, wrongRejected, emptyRejected);
    } finally {
      key.dispose();
      wrong.dispose();
      await directory.delete(recursive: true);
    }
  }
}

/// 原生密文读写观察值，不等同平台UI/设备接受证明。
class CipherProbe {
  const CipherProbe(
    this.cipherVersion,
    this.correctKeyRead,
    this.wrongKeyRejected,
    this.emptyKeyRejected,
  );
  final String cipherVersion;
  final bool correctKeyRead;
  final bool wrongKeyRejected;
  final bool emptyKeyRejected;
}
