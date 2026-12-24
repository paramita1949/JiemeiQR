# 洁美双端加密核心（实施中）

本包是实际功能代码，不是演示密码算法：libsodium 的 Ed25519 / Argon2id / XChaCha20-Poly1305 / secretstream，SQLCipher 的密文连接与一致快照。两端使用同一个 path dependency。

## 已有接口

- `NativeCrypto`：显式加载原生库或由应用注入打包的 SodiumSumo，随机密钥在安全原生内存中持有。
- `VaultKeys`：本地密码、独立恢复码对同一主密钥作认证包装；恢复不产生授权。
- `CipherDatabase.open/exportSnapshot`：正确密钥打开密文库，错误/空密钥拒绝；快照支持独立目标密钥和 WAL 一致数据。
- `SecureBackupCodec.encode/encodeStream/decode`：JMBK2 认证包，独立单包密钥，认证公共头/块序号/FINAL，拒绝错误恢复码、篡改与截断。当前 decode 整包上限 128 MiB；后续需接入受控加密临时存储实现大包恢复。
- `SecureBackupCodec.encodeSnapshot/readSnapshot`：由K_package派生SQLCipher快照密钥；接收端仅凭包与备份恢复码打开认证后的临时密文快照，不另行传输exportKey。当前是核心接口，尚未替换两端实际业务导入入口。
- `LicenseVerifier`、`GithubLicenseRepository`、`LicenseClock`：固定公钥验签、账号/设备/期限/revision 验证、限定 HTTPS 传输和缓存、防普通时间回拨。配置与高水位持久化仍由实际安全会话负责。

应用 `initializeSecurityCrypto()` 使用打包的 sodium_libs 初始化，测试通过显式原生 DLL 路径，不在生产里读取测试环境变量。

## 重要：尚未启用客户资料加密

两端旧的数据库连接、登录 UI 和导入/云恢复业务入口仍待接安全会话，Android 真机、Windows 锁定/托盘、全部配置/附件迁移和生产许可分发未验收。因此本批**不能作为整套加密功能发布**，也不能说现有客户数据库已被加密。

SQLCipher 官方 hook 库未导出 sqlite3_key，本实现使用支持的 raw-key PRAGMA；密钥短时变成 Dart hex 字符串，无法保证字符串擦除。原生零拷贝加固待定制受支持导出库，不能把此实现宣传为绝对防内存取钥。签名私钥不下发；算法公开不影响签名安全，但改程序/完整系统快照/合法解锁时取钥不能绝对杜绝。

候选 sqlite3 3.9.3 因 hooks/record_use 要求 meta^1.19 与当前 Flutter meta1.17 冲突，实际冻结 3.5.2，并重新做原生加密测试；不通过 dependency_overrides 强行绕过 SDK约束。

## 开发验证

`dart test` / `dart analyze` 从本目录执行。原生测试需要 `JIEMEI_TEST_SODIUM_DLL` 指向官方 libsodium x64 Release DLL；测试文件显式将路径传入，生产不会读取这个变量。SDK路径为 C:/tools/flutter/bin/dart.bat。

当前真实证据、原始失败与重试在 D:/img/QRSCAN/artifacts/security-implementation-20261224。测试仅证明共用核心与 Windows 宿主上的原生 SQLCipher，不替代 Android 真机、整套业务互导或防破解验收。
