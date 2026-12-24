# Offline license issuer (standalone sidecar)

Requires Python 3.10+ and cryptography >=50.0.0,<51. Tested with Python
3.12.10 / cryptography 50.0.0. This directory does not change app dependencies.
Use a separately provisioned issuer environment; approved offline wheels can
be installed with:

~~~powershell
python -m pip install --no-index --find-links EXTERNAL_WHEEL_DIR -r scripts/license_issuer/requirements.txt
~~~

The implementation run used the already-installed library, with no download.

## Commands (PowerShell, from repository root)

Key generation is **opt-in only**. Replace EXTERNAL_KEY_DIR with an existing
absolute directory OUTSIDE the repository, on the issuer's protected offline
machine. There is no default directory, automatic key generation or embedded key.
Do not run this example to create a production key during development.

~~~powershell
python -B scripts/license_issuer/issuer.py keygen --output-dir EXTERNAL_KEY_DIR
~~~

Creates issuer_private.pem (unencrypted Ed25519 PKCS8) and issuer_public.pem
(SubjectPublicKeyInfo). Neither existing file is overwritten; on a public-file
write failure, the newly created private file is removed. POSIX creation mode
is 0600; on Windows protect the directory using restrictive NTFS ACLs and
offline/encrypted storage. Python mode bits do not secure Windows ACLs. Keep
backups controlled. Never copy a private key into this repository, the
application, a license file, logs or GitHub. Symlink paths are resolved before
the external-directory check. This is not a hardware/HSM key vault.

Issuance requires an existing external private key and explicit UTC timestamps.
Replace every uppercase slot below with the issuer-approved value.

~~~powershell
$issueArgs = @(
  'issue', '--private-key', 'EXTERNAL_PRIVATE_PEM', '--output', 'LICENSE_OUTPUT_JSON',
  '--key-id', 'KEY_ID', '--license-id', 'LICENSE_ID', '--subject-id', 'SUBJECT_ID',
  '--device-key-hash', 'DEVICE_PUBLIC_KEY_SHA256_HEX',
  '--issued-at', '2026-12-24T00:00:00Z', '--not-before', '2026-12-24T00:00:00Z',
  '--months', '3', '--revision', '1', '--feature', 'inventory', '--feature', 'backup'
)
python -B scripts/license_issuer/issuer.py @issueArgs
~~~

Alternatively replace --months 3 with --expires-at 2027-03-24T00:00:00Z.
Exactly one expiry mode is required. --months accepts only 3, adds three
**calendar months to not_before**, and clamps to the target month's last day,
preserving UTC time: 2026-11-30 → 2027-02-28, 2023-11-30 → 2024-02-29,
2026-01-31 → 2026-04-30. It is not 90 days or a client-generated trial.
Expiry is exclusive and must follow both not_before and issued_at. Future
not_before is allowed; no current clock or network time is consulted. Dates
use exactly YYYY-MM-DDTHH:MM:SSZ (no local dates, offsets or fractions).

Identifiers are opaque ASCII [A-Za-z0-9][A-Za-z0-9._-]*, 1–128 characters;
do not substitute customer names, account passwords or hardware serial numbers.
Device binding is the 64-hex SHA-256 digest supplied for the device public key,
normalized to lowercase. The tool does not collect hardware or prove possession.
Revision is 1–9007199254740991; the operator must approve monotonic revisions
for the subject/device. There is deliberately no local registry/database.
Features are repeatable --feature, unique ASCII identifiers of 1–64 characters,
at most 32; omission gives []. Feature policy remains a client responsibility.
Output must have an existing parent directory and must not already exist.
Success exits 0; validation/filesystem errors exit 2 without a traceback.

## Wire contract

The outer JSON contains **only** payload_b64 and signature_b64, using standard
Base64. The payload is raw compact UTF-8 JSON, with these exact fields:

~~~text
format_version = 1
key_id
product = "jiemei-windows"
license_id
subject_id
device_key_hash
issued_at
not_before
expires_at
revision
features
~~~

Ed25519 signs exactly b"JIEMEI-LICENSE-V1" + b"\x00" + raw_payload_bytes.
The entire outer file is limited to 64 KiB. There are no additional public keys,
algorithm selectors, passwords, recovery codes or database keys in the payload.
Clients must verify the decoded **original bytes**, not reserialized JSON,
against a separately trusted Ed25519 public key/key_id allowlist before parsing
and validating product, types, duplicate fields, subject, device, dates and
revision. This sidecar is not a client verifier or license-fetch implementation.

## Verification and boundaries

~~~powershell
python -B -m unittest discover -s scripts/license_issuer/tests -v
~~~

Tests execute the real CLI and independently verify signatures through
cryptography. All test keys are ephemeral, generated only in memory or
explicit disposable external temporary directories, which are removed after
testing; no private-key fixture is committed. Tests include calendar clamps,
invalid inputs, collisions, external-path/symlink checks and changes to every
signed field, signature, trust key, domain and raw JSON formatting.

Evidence lives in artifacts/security-implementation-20261224/issuer/.
The four transaction roles are this source, issuer.patch, VERIFICATION.txt
and ROLLBACK.sh. The baseline source was absent: rollback removes an
explicitly supplied, hash-matching **copy** of the new source to restore absence,
not an invented prior implementation. The patch reconstructs all four new
sidecar files from an empty directory.

## 当前正式配置

公开仓库：https://github.com/Booyong/JIEMEI-LICENSES 。使用 Booyong 账户管理。
真实 Ed25519 公钥已经内置到 Windows 客户端；远端文件不能自行替换信任根。
私钥在仓库外的受限目录保存，未上传 GitHub，也不在应用或发布包内。

默认预授权账号：jm、jm01、jm02、jm03、jm04、jm05、jm06、jm07、jm08、jm09、jm10。
v2 账号级授权不限制设备数量，仅允许上述11个账号；签名、产品、期限和修订号仍需校验。
到期固定为签发时间之后三个自然月，不是每次重装或首次输入账号时重新计时。
未列入的自行创建账号不能获得权限。普通 v1 设备绑定授权格式仍可用于单独签发。
默认11账号不设共用密码；用户各自设置本机密码，并保存本机密码恢复码及备份恢复码。

配置/续期工具只在发行方电脑运行，并要求 gh 使用 Booyong 的认证环境。
只向 GitHub 写公钥、公开说明和签名授权；不写密码、私钥、客户资料或数据库主密钥。

~~~powershell
python scripts/license_issuer/configure_public.py --public-key EXTERNAL_PUBLIC_PEM
python scripts/license_issuer/publish_defaults.py --private-key EXTERNAL_PRIVATE_PEM
# 发行方批准续期后执行；不加 --renew 会复用已签发的期限，不暗中延长：
python scripts/license_issuer/publish_defaults.py --private-key EXTERNAL_PRIVATE_PEM --renew
~~~

忘记本机密码：在开屏界面选择恢复，输入本机密码恢复码，设置新密码；旧密码及旧恢复码失效。
跨设备文件/局域网/云恢复：输入原备份恢复码，目标端使用自己的密钥重新加密，授权与本机身份不随备份迁移。
两个恢复码都不在 GitHub 上；遗失密码和本机恢复码且无可用备份时，发行方不能绕过加密读取资料。

Ed25519 prevents forgery without the issuer key; it does not prevent patched
clients, runtime key extraction, offline clock/snapshot rollback or immediate
revocation of offline licenses (approved design sections 4/11).
