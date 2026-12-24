#!/usr/bin/env python3
"""Publish only the issuer public key using the explicitly selected Booyong account."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import subprocess
import sys

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey

REPOSITORY = "Booyong/JIEMEI-LICENSES"
KEY_ID = "jiemei-issuer-v1"
ACCELERATORS = ["https://githubproxy.cc/", "https://ghproxy.net/", "https://gh-proxy.com/"]
ROOT = Path(__file__).resolve().parents[2]


def api(endpoint, body=None):
    args = ["gh", "api", endpoint]
    if body is not None:
        args += ["--method", "PUT", "--input", "-"]
    result = subprocess.run(args, input=None if body is None else json.dumps(body),
                            capture_output=True, text=True, encoding="utf-8")
    if result.returncode:
        raise RuntimeError(result.stderr.strip() or result.stdout.strip())
    return json.loads(result.stdout)


def publish(name, data, *, allow_update=False):
    endpoint = f"repos/{REPOSITORY}/contents/{name}"
    result = subprocess.run(["gh", "api", endpoint], capture_output=True,
                            text=True, encoding="utf-8")
    if result.returncode == 0:
        previous = json.loads(result.stdout)
        if base64.b64decode(previous["content"]) != data and not allow_update:
            raise RuntimeError(f"existing {name} differs; key rotation needs explicit approval")
        if base64.b64decode(previous["content"]) != data:
            api(endpoint, {"message": f"Update public configuration: {name}", "branch": "main",
                           "sha": previous["sha"], "content": base64.b64encode(data).decode("ascii")})
    elif "404" in result.stderr or "404" in result.stdout:
        api(endpoint, {"message": f"Configure public issuer: {name}", "branch": "main",
                       "content": base64.b64encode(data).decode("ascii")})
    elif result.returncode != 0:
        raise RuntimeError(result.stderr.strip())
    observed = api(endpoint + "?ref=main")
    if base64.b64decode(observed["content"]) != data:
        raise RuntimeError(f"readback mismatch: {name}")
    print(f"VERIFIED {name} sha256={hashlib.sha256(data).hexdigest()} bytes={len(data)}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--public-key", required=True)
    args = parser.parse_args()
    if api("user")["login"] != "Booyong":
        raise RuntimeError("select the authorized Booyong gh account first")
    repo = api(f"repos/{REPOSITORY}")
    if repo["private"] or not repo["permissions"]["push"]:
        raise RuntimeError("public repository and write permission required")
    public_pem = Path(args.public_key).read_bytes()
    key = serialization.load_pem_public_key(public_pem)
    if not isinstance(key, Ed25519PublicKey):
        raise RuntimeError("Ed25519 public key required")
    raw = key.public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    encoded = base64.b64encode(raw).decode("ascii")
    fingerprint = hashlib.sha256(raw).hexdigest()
    config = {"format_version": 1, "repository": REPOSITORY, "key_id": KEY_ID,
              "algorithm": "Ed25519", "public_key_b64": encoded,
              "public_key_sha256": fingerprint, "license_path": "licenses/{sha256_subject}.json",
              "maximum_term": "3 calendar months", "accelerators": ACCELERATORS,
              "default_accounts": ["jm"] + [f"jm{i:02d}" for i in range(1, 11)],
              "default_license_scope": "account", "default_device_limit": None}
    readme = ("# 洁美 Windows 授权分发\n\n"
              "此仓库只存放公开验证公钥和签名授权文件，不是云端账号登录或客户资料库。\n\n"
              "- 首次使用和到期续期联网获取；有效期内可以离线使用。\n"
              "- 默认 jm、jm01～jm10 共11个预授权账号，最长三个自然月，不限制设备数量；额外的设备绑定授权仍支持设备请求码。\n"
              "- licenses/ 下文件名是账号的 UTF-8 SHA-256；签名包中的账号和有效期仍为公开信息，不要使用手机号等隐私账号。\n"
              "- 私钥只由发行方离线保管，严禁上传；公钥无需保密，客户端内置并固定信任它。\n"
              "- 未签发的账号没有试用权限；此配置不自动给任何客户签发授权。\n"
              "- 公钥更换必须发布新的客户端信任配置，不能由远端文件自行替换。\n\n"
              f"公钥指纹（SHA-256）：{fingerprint}\n")
    publish("issuer_public.pem", public_pem)
    publish("public-config.json", (json.dumps(config, ensure_ascii=False, indent=2) + "\n").encode(), allow_update=True)
    publish("README.md", readme.encode(), allow_update=True)
    publish("licenses/.gitkeep", b"")
    dart = ("// Public verification trust root. Never include an issuer private key here.\n"
            f"const licenseRepository = '{REPOSITORY}';\n"
            f"const licensePublicKey = '{KEY_ID}:{encoded}';\n"
            "const licenseAccelerators = <String>[" + ", ".join(repr(x) for x in ACCELERATORS) + "];\n"
            f"const licensePublicKeySha256 = '{fingerprint}';\n")
    dart += "const approvedLicenseAccounts = <String>[" + ", ".join(repr(x) for x in config["default_accounts"]) + "];\n"
    target = ROOT / "windows_app/lib/features/security/license_public_config.dart"
    if target.exists():
        old = target.read_text(encoding="utf-8")
        if f"{KEY_ID}:{encoded}" not in old or REPOSITORY not in old:
            raise RuntimeError("local trust root differs; refusing implicit rotation")
    target.write_text(dart, encoding="utf-8", newline="\n")
    if target.read_text(encoding="utf-8") != dart:
        raise RuntimeError("local configuration readback mismatch")
    sha = api(f"repos/{REPOSITORY}/git/ref/heads/main")["object"]["sha"]
    print(f"PUBLIC_CONFIG={target.resolve()} sha256={hashlib.sha256(target.read_bytes()).hexdigest()}")
    print(f"PUBLIC_KEY_SHA256={fingerprint}")
    print(f"REMOTE_MAIN={sha} https://github.com/{REPOSITORY}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError) as error:
        print(f"error: {error}", file=sys.stderr)
        sys.exit(2)
