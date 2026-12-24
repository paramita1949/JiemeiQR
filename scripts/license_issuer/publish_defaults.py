#!/usr/bin/env python3
"""Issuer-only: publish the eleven approved account licenses, never private keys."""
import argparse
import base64
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import subprocess
import sys
from types import SimpleNamespace

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
import issuer

REPOSITORY = "Booyong/JIEMEI-LICENSES"
ACCOUNTS = ["jm"] + [f"jm{i:02d}" for i in range(1, 11)]


def api(endpoint, body=None, method="POST"):
    args = ["gh", "api", endpoint]
    if body is not None:
        args += ["--method", method, "--input", "-"]
    result = subprocess.run(args, input=None if body is None else json.dumps(body),
                            capture_output=True, text=True, encoding="utf-8")
    if result.returncode:
        raise RuntimeError(result.stderr.strip() or result.stdout.strip())
    return json.loads(result.stdout)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--private-key", required=True)
    parser.add_argument("--renew", action="store_true", help="explicitly renew existing licenses")
    args = parser.parse_args()
    if api("user")["login"] != "Booyong":
        raise RuntimeError("authorized Booyong account must be selected")
    key_path = issuer.external_path(args.private_key)
    private = serialization.load_pem_private_key(key_path.read_bytes(), password=None)
    if not isinstance(private, Ed25519PrivateKey):
        raise RuntimeError("Ed25519 issuer key required")
    public = private.public_key()
    remote = api(f"repos/{REPOSITORY}/contents/issuer_public.pem?ref=main")
    pem = public.public_bytes(serialization.Encoding.PEM, serialization.PublicFormat.SubjectPublicKeyInfo)
    if base64.b64decode(remote["content"]) != pem:
        raise RuntimeError("private key does not match the published trust root")
    head = api(f"repos/{REPOSITORY}/git/ref/heads/main")["object"]["sha"]
    commit = api(f"repos/{REPOSITORY}/git/commits/{head}")
    tree = api(f"repos/{REPOSITORY}/git/trees/{commit['tree']['sha']}?recursive=1")
    if tree.get("truncated"):
        raise RuntimeError("unexpected oversized licensing tree")
    entries = {entry["path"]: entry for entry in tree["tree"]}
    now = datetime.now(timezone.utc).replace(microsecond=0)
    timestamp = now.isoformat().replace("+00:00", "Z")
    files = {}
    policy = {"format_version": 1, "accounts": ACCOUNTS, "scope": "account",
              "device_limit": None, "maximum_term": "3 calendar months",
              "note": "Local passwords are not distributed. New identities grant no license."}
    files["default-accounts.json"] = (json.dumps(policy, indent=2) + "\n").encode()
    for account in ACCOUNTS:
        path = f"licenses/{hashlib.sha256(account.encode()).hexdigest()}.json"
        revision = 1
        if path in entries:
            blob = api(f"repos/{REPOSITORY}/git/blobs/{entries[path]['sha']}")
            existing = base64.b64decode(blob["content"])
            envelope = json.loads(existing)
            raw = base64.b64decode(envelope["payload_b64"], validate=True)
            public.verify(base64.b64decode(envelope["signature_b64"], validate=True), issuer.SIGNING_PREFIX + raw)
            payload = json.loads(raw)
            if payload["subject_id"] != account or payload.get("scope") != "account":
                raise RuntimeError(f"unexpected existing authorization: {account}")
            if not args.renew:
                files[path] = existing
                print(f"REUSED {account} expires={payload['expires_at']} revision={payload['revision']}")
                continue
            revision = payload["revision"] + 1
        parameters = SimpleNamespace(key_id="jiemei-issuer-v1", license_id=f"default-{account}-r{revision}",
            subject_id=account, device_key_hash=None, scope="account", revision=revision,
            feature=["desktop", "backup"], issued_at=timestamp, not_before=timestamp, expires_at=None)
        payload = issuer.make_payload(parameters)
        if payload.get("scope") != "account" or payload.get("format_version") != 2:
            raise RuntimeError("issuer account-scoped implementation is not ready")
        raw = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode()
        signature = private.sign(issuer.SIGNING_PREFIX + raw)
        public.verify(signature, issuer.SIGNING_PREFIX + raw)
        files[path] = (json.dumps({"payload_b64": base64.b64encode(raw).decode(),
            "signature_b64": base64.b64encode(signature).decode()}, separators=(",", ":")) + "\n").encode()
        print(f"SIGNED {account} starts={payload['not_before']} expires={payload['expires_at']} revision={revision}")
    def upload(item):
        path, data = item
        sha = api(f"repos/{REPOSITORY}/git/blobs", {"content": base64.b64encode(data).decode(), "encoding": "base64"})["sha"]
        return {"path": path, "mode": "100644", "type": "blob", "sha": sha}
    with ThreadPoolExecutor(max_workers=4) as pool:
        updates = list(pool.map(upload, files.items()))
    new_tree = api(f"repos/{REPOSITORY}/git/trees", {"base_tree": commit['tree']['sha'], "tree": updates})["sha"]
    if new_tree == commit['tree']['sha']:
        new_sha = head
    else:
        if api(f"repos/{REPOSITORY}/git/ref/heads/main")["object"]["sha"] != head:
            raise RuntimeError("remote main changed; retry without force")
        new_sha = api(f"repos/{REPOSITORY}/git/commits", {"message": "Configure eleven signed default account licenses", "tree": new_tree, "parents": [head]})["sha"]
        api(f"repos/{REPOSITORY}/git/refs/heads/main", {"sha": new_sha, "force": False}, "PATCH")
    if api(f"repos/{REPOSITORY}/git/ref/heads/main")["object"]["sha"] != new_sha:
        raise RuntimeError("remote commit readback mismatch")
    def verify(item):
        path, expected = item
        result = api(f"repos/{REPOSITORY}/contents/{path}?ref={new_sha}")
        observed = base64.b64decode(result["content"])
        if observed != expected:
            raise RuntimeError(f"remote bytes mismatch: {path}")
        return f"VERIFIED {path} bytes={len(observed)} sha256={hashlib.sha256(observed).hexdigest()}"
    with ThreadPoolExecutor(max_workers=4) as pool:
        for result in pool.map(verify, files.items()):
            print(result)
    print(f"REMOTE_MAIN={new_sha}")
    print(f"PUBLISHED_ACCOUNTS={len(ACCOUNTS)} https://github.com/{REPOSITORY}")


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(f"error: {error}", file=sys.stderr)
        sys.exit(2)
