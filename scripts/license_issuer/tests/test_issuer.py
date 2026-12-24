"""Black-box tests; all signing material lives in disposable EXTERNAL dirs."""
import base64
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec, ed25519

ROOT = Path(__file__).resolve().parents[3]
ISSUER = Path(os.environ.get("LICENSE_ISSUER_UNDER_TEST",
                             ROOT / "scripts/license_issuer/issuer.py"))
FIELDS = {"format_version", "key_id", "product", "license_id",
          "subject_id", "device_key_hash", "issued_at", "not_before",
          "expires_at", "revision", "features"}


class IssuerTests(unittest.TestCase):
    def setUp(self):
        self.assertTrue(ISSUER.is_file(), "standalone issuer CLI not implemented")
        self.tmp = tempfile.TemporaryDirectory(prefix="JIEMEI-ISSUER-TEST-")
        self.addCleanup(self.tmp.cleanup)
        self.external = Path(self.tmp.name).resolve()
        self.assertFalse(self.external.is_relative_to(ROOT))
        self.private = ed25519.Ed25519PrivateKey.generate()
        self.key = self.external / "TEST_ONLY.pem"
        self.key.write_bytes(self.private.private_bytes(
            serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
            serialization.NoEncryption()))
        self.output = self.external / "TEST_ONLY.license.json"

    def cli(self, *args):
        return subprocess.run([sys.executable, "-B", str(ISSUER), *map(str, args)],
                              cwd=ROOT, capture_output=True, text=True,
                              encoding="utf-8", timeout=15)

    def issue_args(self, **overrides):
        values = {"private-key": self.key, "output": self.output,
                  "key-id": "test-key-1", "license-id": "lic-001",
                  "subject-id": "opaque-001", "device-key-hash": "ab" * 32,
                  "issued-at": "2026-12-24T00:00:00Z",
                  "not-before": "2026-12-24T00:00:00Z",
                  "expires-at": "2027-03-24T00:00:00Z", "revision": 1}
        values.update(overrides)
        args = ["issue"]
        for name, value in values.items():
            if value is not None:
                args.extend(["--" + name, str(value)])
        return args

    def success(self, args):
        result = self.cli(*args)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, "")
        return result

    def reject_issue(self, **overrides):
        result = self.cli(*self.issue_args(**overrides))
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertNotIn("Traceback", result.stderr)
        self.assertFalse(self.output.exists())

    def decode(self):
        data = self.output.read_bytes()
        self.assertLessEqual(len(data), 65536)
        envelope = json.loads(data)
        self.assertEqual(set(envelope), {"payload_b64", "signature_b64"})
        raw = base64.b64decode(envelope["payload_b64"], validate=True)
        signature = base64.b64decode(envelope["signature_b64"], validate=True)
        self.assertEqual(len(signature), 64)
        self.private.public_key().verify(signature, b"JIEMEI-LICENSE-V1\0" + raw)
        return raw, signature, json.loads(raw.decode("utf-8"))

    def test_help_exposes_only_keygen_and_issue(self):
        result = self.success(["--help"])
        self.assertIn("keygen", result.stdout)
        self.assertIn("issue", result.stdout)

    def test_keygen_requires_explicit_output_directory(self):
        self.assertEqual(self.cli("keygen").returncode, 2)

    def test_keygen_rejects_repository_and_relative_directory(self):
        for directory in (ROOT, ROOT / "scripts/license_issuer", Path(".")):
            with self.subTest(directory=directory):
                result = self.cli("keygen", "--output-dir", directory)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertNotIn("Traceback", result.stderr)

    def test_keygen_requires_existing_external_directory(self):
        missing = self.external / "missing"
        self.assertEqual(self.cli("keygen", "--output-dir", missing).returncode, 2)
        self.assertFalse(missing.exists())

    def test_keygen_writes_matching_ed25519_pem_pair_externally(self):
        self.success(["keygen", "--output-dir", self.external])
        private_path = self.external / "issuer_private.pem"
        private = serialization.load_pem_private_key(private_path.read_bytes(), None)
        public = serialization.load_pem_public_key(
            (self.external / "issuer_public.pem").read_bytes())
        self.assertIsInstance(private, ed25519.Ed25519PrivateKey)
        public.verify(private.sign(b"TEST ONLY"), b"TEST ONLY")
        if os.name != "nt":
            self.assertEqual(private_path.stat().st_mode & 0o777, 0o600)

    def test_keygen_does_not_overwrite_either_existing_key(self):
        for filename in ("issuer_private.pem", "issuer_public.pem"):
            with self.subTest(filename=filename):
                existing = self.external / filename
                existing.write_bytes(b"KEEP")
                result = self.cli("keygen", "--output-dir", self.external)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertEqual(existing.read_bytes(), b"KEEP")
                other = (self.external / ("issuer_public.pem" if "private" in filename
                                          else "issuer_private.pem"))
                self.assertFalse(other.exists())
                existing.unlink()

    def test_keygen_rejects_symlink_resolving_into_repository(self):
        alias = self.external / "repo-alias"
        try:
            alias.symlink_to(ROOT, target_is_directory=True)
        except OSError as exc:
            self.skipTest(f"directory symlinks unavailable: {exc}")
        self.assertEqual(self.cli("keygen", "--output-dir", alias).returncode, 2)

    def test_explicit_dates_sign_exact_raw_utf8_payload_and_fields(self):
        self.success(self.issue_args() + ["--feature", "inventory",
                                         "--feature", "backup"])
        raw, _, payload = self.decode()
        self.assertEqual(set(payload), FIELDS)
        self.assertEqual(payload, {"format_version": 1, "key_id": "test-key-1",
            "product": "jiemei-windows", "license_id": "lic-001",
            "subject_id": "opaque-001", "device_key_hash": "ab" * 32,
            "issued_at": "2026-12-24T00:00:00Z",
            "not_before": "2026-12-24T00:00:00Z",
            "expires_at": "2027-03-24T00:00:00Z", "revision": 1,
            "features": ["inventory", "backup"]})
        self.assertTrue(raw.startswith(b'{"format_version":1,"key_id":'))

    def test_empty_features_are_explicit_empty_list(self):
        self.success(self.issue_args())
        self.assertEqual(self.decode()[2]["features"], [])

    def test_device_hash_is_normalized_lowercase(self):
        self.success(self.issue_args(**{"device-key-hash": "AB" * 32}))
        self.assertEqual(self.decode()[2]["device_key_hash"], "ab" * 32)

    def test_three_calendar_months_clamp_and_preserve_utc_time(self):
        examples = [("2026-12-24T00:00:00Z", "2027-03-24T00:00:00Z"),
                    ("2026-11-30T12:34:56Z", "2027-02-28T12:34:56Z"),
                    ("2023-11-30T12:34:56Z", "2024-02-29T12:34:56Z"),
                    ("2026-01-31T00:00:00Z", "2026-04-30T00:00:00Z"),
                    ("2026-08-31T00:00:00Z", "2026-11-30T00:00:00Z")]
        for start, expected in examples:
            with self.subTest(start=start):
                self.success(self.issue_args(**{"issued-at": start,
                    "not-before": start, "expires-at": None, "months": 3}))
                self.assertEqual(self.decode()[2]["expires_at"], expected)
                self.output.unlink()

    def test_duration_must_be_explicit_and_mutually_exclusive(self):
        self.reject_issue(**{"expires-at": None})
        self.reject_issue(**{"months": 3})
        self.reject_issue(**{"expires-at": None, "months": 90})

    def test_explicit_expiry_rejects_over_three_calendar_months(self):
        examples = [("2026-12-24T00:00:00Z", "2027-03-24T00:00:01Z"),
                    ("2026-11-30T12:34:56Z", "2027-02-28T12:34:57Z"),
                    ("2023-11-30T12:34:56Z", "2024-03-01T12:34:56Z"),
                    ("2026-01-31T00:00:00Z", "2026-05-01T00:00:00Z")]
        for start, expiry in examples:
            with self.subTest(start=start, expiry=expiry):
                self.reject_issue(**{"issued-at": start, "not-before": start,
                                     "expires-at": expiry})
            if self.output.exists():
                self.output.unlink()

    def test_explicit_expiry_accepts_exact_calendar_month_clamp(self):
        examples = [("2026-12-24T00:00:00Z", "2027-03-24T00:00:00Z"),
                    ("2026-11-30T12:34:56Z", "2027-02-28T12:34:56Z"),
                    ("2023-11-30T12:34:56Z", "2024-02-29T12:34:56Z"),
                    ("2026-01-31T00:00:00Z", "2026-04-30T00:00:00Z")]
        for start, expiry in examples:
            with self.subTest(start=start, expiry=expiry):
                self.success(self.issue_args(**{"issued-at": start,
                    "not-before": start, "expires-at": expiry}))
                self.assertEqual(self.decode()[2]["expires_at"], expiry)
                self.output.unlink()

    def test_explicit_expiry_accepts_shorter_term(self):
        self.success(self.issue_args(**{"expires-at": "2027-01-24T00:00:00Z"}))
        self.assertEqual(self.decode()[2]["expires_at"], "2027-01-24T00:00:00Z")

    def test_issued_at_after_not_before_is_rejected_in_both_expiry_modes(self):
        for mode in ({}, {"expires-at": None, "months": 3}):
            with self.subTest(mode=mode):
                self.reject_issue(**{**mode, "issued-at": "2026-12-24T00:00:01Z"})
            if self.output.exists():
                self.output.unlink()

    def test_issue_requires_issued_at_and_not_before(self):
        self.reject_issue(**{"issued-at": None})
        self.reject_issue(**{"not-before": None})

    def test_invalid_or_non_utc_timestamps_are_rejected(self):
        for value in ("2026-12-24", "2026-12-24T00:00:00",
                      "2026-12-24T08:00:00+08:00", "2026-02-30T00:00:00Z",
                      "2026-12-24T00:00:00.5Z"):
            for field in ("issued-at", "not-before", "expires-at"):
                with self.subTest(field=field, value=value):
                    self.reject_issue(**{field: value})

    def test_expiry_must_follow_start_and_issuance(self):
        for expiry in ("2026-12-24T00:00:00Z", "2026-12-23T00:00:00Z"):
            self.reject_issue(**{"expires-at": expiry})
        self.reject_issue(**{"issued-at": "2027-03-24T00:00:00Z"})

    def test_future_not_before_is_allowed(self):
        self.success(self.issue_args(**{"not-before": "2027-01-01T00:00:00Z"}))
        self.decode()

    def test_calendar_overflow_is_clean_error(self):
        self.reject_issue(**{"issued-at": "9999-12-01T00:00:00Z",
            "not-before": "9999-12-01T00:00:00Z", "expires-at": None,
            "months": 3})

    def test_invalid_opaque_identifiers_are_rejected(self):
        for field in ("key-id", "license-id", "subject-id"):
            for value in ("", "../other", "contains space", "x" * 129):
                with self.subTest(field=field, value=value):
                    self.reject_issue(**{field: value})

    def test_device_binding_requires_sha256_hex(self):
        for value in ("", "ab" * 31, "gg" * 32, "ab" * 33):
            self.reject_issue(**{"device-key-hash": value})

    def test_revision_requires_positive_safe_integer(self):
        for value in (0, -1, "1.5", "true", 9007199254740992):
            self.reject_issue(**{"revision": value})

    def test_features_reject_duplicates_invalid_names_and_excess(self):
        for features in (["inventory", "inventory"], [""], ["../bad"],
                         ["x" * 65], [f"feature-{i}" for i in range(33)]):
            args = self.issue_args()
            for feature in features:
                args.extend(["--feature", feature])
            result = self.cli(*args)
            self.assertEqual(result.returncode, 2, result.stderr)
            self.assertFalse(self.output.exists())

    def test_features_reject_uppercase_dot_and_non_lowercase_pattern(self):
        for feature in ("Inventory", "inventory.Backup", "1inventory", "_inventory",
                        "-inventory", "inventory+backup", "库存", "inventory\n"):
            with self.subTest(feature=feature):
                result = self.cli(*self.issue_args(), "--feature", feature)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertFalse(self.output.exists())
                # A defective issuer must not make subsequent subtests fail only
                # because its previously accepted invalid output already exists.
            if self.output.exists():
                self.output.unlink()

    def test_features_accept_lowercase_digits_underscore_hyphen_and_length_limit(self):
        features = ["a", "inventory", "backup_v2", "feature-1", "z" * 64]
        args = self.issue_args()
        for feature in features:
            args.extend(["--feature", feature])
        self.success(args)
        self.assertEqual(self.decode()[2]["features"], features)

    def test_output_collision_preserves_existing_bytes(self):
        self.output.write_bytes(b"KEEP")
        self.assertEqual(self.cli(*self.issue_args()).returncode, 2)
        self.assertEqual(self.output.read_bytes(), b"KEEP")

    def test_missing_output_directory_is_clean_error(self):
        self.reject_issue(**{"output": self.external / "missing/license.json"})

    def test_private_key_must_be_external_and_existing(self):
        self.reject_issue(**{"private-key": ROOT / "NO_PRIVATE_KEY.pem"})
        self.reject_issue(**{"private-key": self.external / "missing.pem"})

    def test_invalid_encrypted_or_non_ed25519_key_is_rejected(self):
        wrong = ec.generate_private_key(ec.SECP256R1())
        samples = [b"NOT A KEY", wrong.private_bytes(serialization.Encoding.PEM,
            serialization.PrivateFormat.PKCS8, serialization.NoEncryption()),
            self.private.private_bytes(serialization.Encoding.PEM,
                serialization.PrivateFormat.PKCS8,
                serialization.BestAvailableEncryption(b"TEST_ONLY"))]
        for data in samples:
            self.key.write_bytes(data)
            self.reject_issue()

    def test_signed_payload_tampering_in_every_field_fails_verification(self):
        self.success(self.issue_args())
        _, signature, payload = self.decode()
        for field in FIELDS:
            with self.subTest(field=field):
                changed = dict(payload)
                changed[field] = ["changed"] if field == "features" else "changed"
                raw = json.dumps(changed, separators=(",", ":")).encode("utf-8")
                with self.assertRaises(InvalidSignature):
                    self.private.public_key().verify(signature,
                                                    b"JIEMEI-LICENSE-V1\0" + raw)

    def test_raw_bytes_domain_signature_and_trust_key_are_not_interchangeable(self):
        self.success(self.issue_args())
        raw, signature, payload = self.decode()
        public = self.private.public_key()
        reordered = json.dumps(payload, sort_keys=True).encode("utf-8")
        for signed in (raw, b"OTHER-PRODUCT\0" + raw,
                       b"JIEMEI-LICENSE-V1" + raw,
                       b"JIEMEI-LICENSE-V1\0" + reordered):
            with self.assertRaises(InvalidSignature):
                public.verify(signature, signed)
        corrupted = bytes([signature[0] ^ 1]) + signature[1:]
        with self.assertRaises(InvalidSignature):
            public.verify(corrupted, b"JIEMEI-LICENSE-V1\0" + raw)
        with self.assertRaises(InvalidSignature):
            ed25519.Ed25519PrivateKey.generate().public_key().verify(
                signature, b"JIEMEI-LICENSE-V1\0" + raw)

    def test_account_scope_real_signature_all_approved_subjects(self):
        for subject in ["jm", *[f"jm{i:02d}" for i in range(1, 11)]]:
            with self.subTest(subject=subject):
                self.success(self.issue_args(**{"scope": "account",
                    "subject-id": subject, "device-key-hash": None,
                    "expires-at": None}))
                _, _, payload = self.decode()  # Real Ed25519 TEST signature.
                self.assertEqual(set(payload), FIELDS | {"scope"})
                self.assertEqual(payload["format_version"], 2)
                self.assertEqual(payload["scope"], "account")
                self.assertIsNone(payload["device_key_hash"])
                self.assertEqual(payload["subject_id"], subject)
                self.assertEqual(payload["expires_at"], "2027-03-24T00:00:00Z")
                self.output.unlink()

    def test_account_scope_uses_exact_three_months_from_issuance(self):
        for issued, start, expected in [
            ("2026-12-24T00:00:00Z", "2027-01-01T00:00:00Z", "2027-03-24T00:00:00Z"),
            ("2026-01-31T12:34:56Z", "2026-01-31T12:34:56Z", "2026-04-30T12:34:56Z"),
            ("2023-11-30T12:34:56Z", "2023-11-30T12:34:56Z", "2024-02-29T12:34:56Z"),
        ]:
            with self.subTest(issued=issued):
                self.success(self.issue_args(**{"scope": "account",
                    "subject-id": "jm01", "device-key-hash": None,
                    "issued-at": issued, "not-before": start, "expires-at": None,
                    "months": 3}))
                self.assertEqual(self.decode()[2]["expires_at"], expected)
                self.output.unlink()

    def test_account_scope_rejects_nonapproved_subjects_and_device_hash(self):
        for subject in ["A", "account-a", "*", "jm00", "jm11", "jm1", "JM"]:
            with self.subTest(subject=subject):
                self.reject_issue(**{"scope": "account", "subject-id": subject,
                    "device-key-hash": None, "expires-at": None})
        self.reject_issue(**{"scope": "account", "subject-id": "jm"})

    def test_account_scope_rejects_changed_dates_and_other_terms(self):
        for expiry in ["2027-01-24T00:00:00Z", "2027-03-24T00:00:01Z"]:
            self.reject_issue(**{"scope": "account", "subject-id": "jm",
                "device-key-hash": None, "expires-at": expiry})
        self.reject_issue(**{"scope": "account", "subject-id": "jm",
            "device-key-hash": None, "expires-at": None,
            "not-before": "2027-04-01T00:00:00Z"})

    def test_account_scope_and_dates_are_inside_the_real_signature(self):
        self.success(self.issue_args(**{"scope": "account", "subject-id": "jm",
            "device-key-hash": None, "expires-at": None}))
        _, signature, payload = self.decode()
        for field, value in [("scope", "device"), ("format_version", 1),
            ("device_key_hash", "ab" * 32), ("subject_id", "A"),
            ("issued_at", "2026-12-25T00:00:00Z"),
            ("not_before", "2026-12-25T00:00:00Z"),
            ("expires_at", "2028-03-24T00:00:00Z")]:
            with self.subTest(field=field):
                changed = {**payload, field: value}
                raw = json.dumps(changed, separators=(",", ":")).encode()
                with self.assertRaises(InvalidSignature):
                    self.private.public_key().verify(signature, b"JIEMEI-LICENSE-V1\0" + raw)

    def test_explicit_device_scope_preserves_v1_and_requires_device_hash(self):
        self.success(self.issue_args(**{"scope": "device"}))
        _, _, payload = self.decode()
        self.assertEqual(set(payload), FIELDS)
        self.assertEqual(payload["format_version"], 1)
        self.assertEqual(payload["device_key_hash"], "ab" * 32)
        self.output.unlink()
        self.reject_issue(**{"scope": "device", "device-key-hash": None})


if __name__ == "__main__":
    unittest.main()
