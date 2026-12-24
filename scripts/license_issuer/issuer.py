#!/usr/bin/env python3
"""Offline issuer only: no network, client policy, passwords or database keys."""
import argparse
import base64
import calendar
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import sys

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

REPOSITORY = Path(__file__).resolve().parents[2]
SIGNING_PREFIX = b"JIEMEI-LICENSE-V1\0"
MAX_LICENSE_BYTES = 64 * 1024
APPROVED_ACCOUNT_SUBJECTS = frozenset(["jm", *[f"jm{i:02d}" for i in range(1, 11)]])


def external_path(value, *, directory=False):
    path = Path(value).expanduser()
    if directory and not path.is_absolute():
        raise ValueError("--output-dir must be an explicit absolute EXTERNAL directory")
    path = path.resolve()
    if path.is_relative_to(REPOSITORY):
        raise ValueError("private-key storage must be outside the repository")
    if directory and not path.is_dir():
        raise ValueError("--output-dir must be an existing EXTERNAL directory")
    return path


def write_new(path, data):
    """Exclusive creation; remove only our new file if its write fails."""
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
    except BaseException:
        path.unlink()
        raise


def keygen(args):
    directory = external_path(args.output_dir, directory=True)
    private_path = directory / "issuer_private.pem"
    public_path = directory / "issuer_public.pem"
    for path in (private_path, public_path):
        if path.exists() or path.is_symlink():
            raise ValueError("key output already exists; nothing will be overwritten")
    private = Ed25519PrivateKey.generate()
    private_bytes = private.private_bytes(serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8, serialization.NoEncryption())
    public_bytes = private.public_key().public_bytes(serialization.Encoding.PEM,
        serialization.PublicFormat.SubjectPublicKeyInfo)
    write_new(private_path, private_bytes)
    try:
        write_new(public_path, public_bytes)
    except BaseException:
        private_path.unlink()
        raise
    print(f"Private key (keep offline): {private_path}")
    print(f"Public key: {public_path}")


def utc_timestamp(value):
    if not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z", value):
        raise ValueError("dates must be explicit UTC YYYY-MM-DDTHH:MM:SSZ")
    try:
        return datetime.fromisoformat(value[:-1] + "+00:00")
    except ValueError:
        raise ValueError("invalid UTC calendar date") from None


def three_calendar_months(start):
    month_index = start.year * 12 + start.month - 1 + 3
    year, month = divmod(month_index, 12)
    month += 1
    if year > 9999:
        raise ValueError("three-calendar-month expiry is out of range")
    day = min(start.day, calendar.monthrange(year, month)[1])
    return start.replace(year=year, month=month, day=day)


def identifier(value, name, limit=128):
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]{0," + str(limit - 1) + r"}", value):
        raise ValueError(f"{name} must be 1-{limit} ASCII identifier characters")
    return value


def make_payload(args):
    key_id = identifier(args.key_id, "key_id")
    license_id = identifier(args.license_id, "license_id")
    subject_id = identifier(args.subject_id, "subject_id")
    scope = getattr(args, "scope", "device")
    if scope not in ("device", "account"):
        raise ValueError("scope must be device or account")
    if scope == "account":
        if subject_id not in APPROVED_ACCOUNT_SUBJECTS:
            raise ValueError("account scope subject must be jm or jm01 through jm10")
        if args.device_key_hash is not None:
            raise ValueError("account scope must not include --device-key-hash")
        device = None
    else:
        if not isinstance(args.device_key_hash, str) or not re.fullmatch(r"[0-9a-fA-F]{64}", args.device_key_hash):
            raise ValueError("device scope requires --device-key-hash as a 64-character SHA-256 hex digest")
        device = args.device_key_hash.lower()
    if not 1 <= args.revision <= 9007199254740991:
        raise ValueError("revision must be a positive JSON-safe integer")
    features = args.feature
    if len(features) > 32 or len(set(features)) != len(features):
        raise ValueError("features must be unique, with at most 32 entries")
    for feature in features:
        if not re.fullmatch(r"[a-z][a-z0-9_-]{0,63}", feature):
            raise ValueError("feature must match [a-z][a-z0-9_-]{0,63}")
    issued = utc_timestamp(args.issued_at)
    start = utc_timestamp(args.not_before)
    if issued > start:
        raise ValueError("issued_at must not be after not_before")
    maximum_expiry = three_calendar_months(issued if scope == "account" else start)
    if scope == "device" and args.expires_at is None and getattr(args, "months", None) != 3:
        raise ValueError("device scope requires --expires-at or --months 3")
    expiry = (utc_timestamp(args.expires_at) if args.expires_at is not None
              else maximum_expiry)
    if expiry <= start or expiry <= issued:
        raise ValueError("expires_at must be strictly after not_before and issued_at")
    if scope == "account" and expiry != maximum_expiry:
        raise ValueError("account scope expires exactly three calendar months from issued_at")
    if expiry > maximum_expiry:
        raise ValueError("expires_at must not exceed three calendar months from not_before")
    payload = {"format_version": 2 if scope == "account" else 1, "key_id": key_id,
            "product": "jiemei-windows", "license_id": license_id,
            "subject_id": subject_id,
            "device_key_hash": device,
            "issued_at": issued.astimezone(timezone.utc).isoformat().replace("+00:00", "Z"),
            "not_before": start.isoformat().replace("+00:00", "Z"),
            "expires_at": expiry.isoformat().replace("+00:00", "Z"),
            "revision": args.revision, "features": features}
    if scope == "account":
        payload["scope"] = "account"
    return payload


def issue(args):
    payload = make_payload(args)
    key_path = external_path(args.private_key)
    try:
        private = serialization.load_pem_private_key(key_path.read_bytes(), password=None)
    except (ValueError, TypeError):
        raise ValueError("private key must be an unencrypted Ed25519 PKCS8 PEM") from None
    if not isinstance(private, Ed25519PrivateKey):
        raise ValueError("private key must be Ed25519")
    raw_payload = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    signature = private.sign(SIGNING_PREFIX + raw_payload)
    envelope = {"payload_b64": base64.b64encode(raw_payload).decode("ascii"),
                "signature_b64": base64.b64encode(signature).decode("ascii")}
    encoded = (json.dumps(envelope, separators=(",", ":")) + "\n").encode("utf-8")
    if len(encoded) > MAX_LICENSE_BYTES:
        raise ValueError("license exceeds the 64 KiB limit")
    output = Path(args.output).expanduser().absolute()
    write_new(output, encoded)
    print(f"Signed license: {output}")


def main(argv=None):
    parser = argparse.ArgumentParser(description="Offline Jiemei Windows Ed25519 license issuer")
    commands = parser.add_subparsers(dest="command", required=True)
    generate = commands.add_parser("keygen", help="explicit external-only key generation")
    generate.add_argument("--output-dir", required=True)
    generate.set_defaults(action=keygen)
    sign = commands.add_parser("issue", help="sign a license using an existing EXTERNAL key")
    for name in ("private-key", "output", "key-id", "license-id", "subject-id",
                 "issued-at", "not-before"):
        sign.add_argument("--" + name, required=True)
    sign.add_argument("--scope", choices=["device", "account"], default="device")
    sign.add_argument("--device-key-hash", help="required only for device scope")
    duration = sign.add_mutually_exclusive_group()
    duration.add_argument("--expires-at")
    duration.add_argument("--months", type=int, choices=[3], help="three calendar months; account: from issued-at, device: from not-before")
    sign.add_argument("--revision", type=int, required=True)
    sign.add_argument("--feature", action="append", default=[])
    sign.set_defaults(action=issue)
    args = parser.parse_args(argv)
    try:
        args.action(args)
    except (OSError, ValueError, OverflowError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
