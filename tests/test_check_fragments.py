"""Unit tests for scripts/check_fragments.py pure core."""

from __future__ import annotations

import contextlib
import io
import json
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "scripts"))

import check_fragments  # noqa: E402


class ParseArgs(unittest.TestCase):
    def test_parses_verify_arguments(self) -> None:
        args = check_fragments.parse_args(
            [
                "verify",
                "--catalog",
                "linters/shell-hygiene/check-fragments.yaml",
                "--schema",
                "check-fragments.schema.json",
                "--policy",
                "tests/fixtures/norma-policy.yaml",
                "--harness-specs",
                "specs",
                "--wiring-dir",
                "tests/fixtures/wiring",
            ]
        )
        self.assertEqual(
            (args.command, args.catalog, args.harness_specs, args.wiring_dir),
            (
                "verify",
                Path("linters/shell-hygiene/check-fragments.yaml"),
                Path("specs"),
                Path("tests/fixtures/wiring"),
            ),
        )

    def test_missing_required_flag_exits_2(self) -> None:
        with (
            contextlib.redirect_stderr(io.StringIO()),
            self.assertRaises(SystemExit) as raised,
        ):
            check_fragments.parse_args(["verify", "--catalog", "a.yaml"])
        self.assertEqual(raised.exception.code, 2)


class PureCore(unittest.TestCase):
    def test_extract_planned_guard_rules_is_sorted(self) -> None:
        plan = {
            "stages": {
                "pre-tool": {
                    "tools": {
                        "command-guard": {
                            "rules": ["b.rule", "a.rule"],
                        }
                    }
                }
            }
        }
        self.assertEqual(
            check_fragments.extract_planned_guard_rules(plan),
            ("a.rule", "b.rule"),
        )

    def test_check_command_guard_doc_accepts_valid_document(self) -> None:
        doc = {
            "schema_version": "1.0",
            "parser": "shell_ast",
            "rules": [
                {
                    "rule_id": "shell-hygiene.guard.pkill-killall",
                    "action": "deny",
                    "mode": "error",
                    "match": {"commands": ["killall", "pkill"]},
                    "message": "Kill only confirmed literal PIDs.",
                }
            ],
        }
        self.assertEqual(
            check_fragments.check_command_guard_doc(
                doc, ("shell-hygiene.guard.pkill-killall",)
            ),
            (),
        )

    def test_check_command_guard_doc_rejects_regex_and_mismatch(self) -> None:
        doc = {
            "schema_version": "2.0",
            "parser": "regex",
            "rules": [
                {
                    "rule_id": "shell-hygiene.guard.pkill-killall",
                    "action": "bogus",
                    "match": {"pattern": "pkill"},
                    "message": "",
                }
            ],
        }
        errors = check_fragments.check_command_guard_doc(
            doc, ("shell-hygiene.guard.other",)
        )
        self.assertTrue(any("schema_version" in err for err in errors))
        self.assertTrue(any("parser" in err for err in errors))
        self.assertTrue(any("forbidden regex key" in err for err in errors))
        self.assertTrue(any("do not match planned rules" in err for err in errors))
        self.assertTrue(any("unsupported action" in err for err in errors))
        self.assertTrue(any("missing non-empty message" in err for err in errors))

    def test_check_shellcheck_outputs_validates_dialect_and_flags(self) -> None:
        ok = check_fragments.check_shellcheck_outputs(
            "enable=quote-safe-variables\nshell=bash\n",
            "--enable=quote-safe-variables\n--severity=warning\n--shell=bash\n",
        )
        bad = check_fragments.check_shellcheck_outputs("shell=sh\n", "--shell=sh\n")
        self.assertEqual(ok, ())
        self.assertTrue(len(bad) >= 2)

    def test_check_effective_enforcement_verifies_all_rules(self) -> None:
        doc = {
            "rule_summary": {
                "r.one": {"wiring_status": "verified"},
                "r.two": {"wiring_status": "missing"},
            }
        }
        self.assertEqual(
            check_fragments.check_effective_enforcement(doc, ("r.one",)), ()
        )
        errors = check_fragments.check_effective_enforcement(doc, ("r.one", "r.two"))
        self.assertEqual(len(errors), 1)
        self.assertIn("r.two", errors[0])

    def test_parse_and_check_wiring_audit(self) -> None:
        wired_json = json.dumps(
            {
                "all_verified": True,
                "observed_wiring": {
                    "claude-code": {"pre-tool": "verified"},
                    "antigravity-cli": {"pre-tool": "verified"},
                },
                "parse_errors": [],
            }
        )
        unwired_json = json.dumps(
            {
                "all_verified": False,
                "observed_wiring": {
                    "claude-code": {"pre-tool": "missing"},
                    "antigravity-cli": {"pre-tool": "missing"},
                },
                "parse_errors": [],
            }
        )
        harnesses = ("claude-code", "antigravity-cli")
        wired = check_fragments.parse_wiring_audit(0, wired_json, "")
        unwired = check_fragments.parse_wiring_audit(1, unwired_json, "")

        self.assertEqual(check_fragments.check_wired_audit(wired, harnesses), ())
        self.assertEqual(check_fragments.check_unwired_audit(unwired, harnesses), ())
        self.assertTrue(check_fragments.check_wired_audit(unwired, harnesses))
        self.assertTrue(check_fragments.check_unwired_audit(wired, harnesses))

    def test_parse_wiring_audit_handles_malformed_json(self) -> None:
        outcome = check_fragments.parse_wiring_audit(2, "{bad", "")
        self.assertIsNotNone(outcome.error)


if __name__ == "__main__":
    unittest.main()
