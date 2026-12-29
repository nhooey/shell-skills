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
                "--fixtures",
                "tests/fixtures/command-guard-fixtures.json",
            ]
        )
        self.assertEqual(
            (args.command, args.catalog, args.harness_specs),
            (
                "verify",
                Path("linters/shell-hygiene/check-fragments.yaml"),
                Path("specs"),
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

    def test_check_shellcheck_outputs_validates_dialect_and_flags(self) -> None:
        ok = check_fragments.check_shellcheck_outputs(
            "enable=quote-safe-variables\nshell=bash\n",
            "--enable=quote-safe-variables\n--severity=warning\n--shell=bash\n",
        )
        bad = check_fragments.check_shellcheck_outputs("shell=sh\n", "--shell=sh\n")
        self.assertEqual(ok, ())
        self.assertTrue(len(bad) >= 2)

    def test_partition_and_combine_allowed_script(self) -> None:
        fixtures = (
            check_fragments.Fixture("pkill node", "blocked", "r.pkill"),
            check_fragments.Fixture("kill 123", "allowed", None),
            check_fragments.Fixture("brew list", "allowed", None),
        )
        blocked, allowed, unknown = check_fragments.partition_fixtures(fixtures)
        self.assertEqual(len(blocked), 1)
        self.assertEqual(len(allowed), 2)
        self.assertEqual(unknown, ())
        self.assertEqual(
            check_fragments.combine_allowed_script(allowed),
            "kill 123\nbrew list",
        )

    def test_parse_stage_outcome_reads_findings(self) -> None:
        stdout = json.dumps(
            {
                "status": "fail",
                "findings": [{"rule_id": "shell-hygiene.guard.pkill-killall"}],
            }
        )
        outcome = check_fragments.parse_stage_outcome(1, stdout, "")
        self.assertEqual(
            outcome,
            check_fragments.StageOutcome(
                exit_code=1,
                status="fail",
                rule_ids=("shell-hygiene.guard.pkill-killall",),
            ),
        )

    def test_parse_stage_outcome_handles_malformed_json(self) -> None:
        outcome = check_fragments.parse_stage_outcome(2, "{not-json", "")
        self.assertIsNotNone(outcome.error)

    def test_uncovered_rules_reports_missing_blocked_fixture(self) -> None:
        fixtures = (
            check_fragments.Fixture("pkill node", "blocked", "r.pkill"),
            check_fragments.Fixture("kill 1", "allowed", None),
        )
        self.assertEqual(
            check_fragments.uncovered_rules(("r.pkill", "r.rsync"), fixtures),
            ("r.rsync",),
        )

    def test_judge_fixture_blocked_and_allowed(self) -> None:
        blocked = check_fragments.Fixture("pkill node", "blocked", "r.pkill")
        allowed = check_fragments.Fixture("kill 1", "allowed", None)
        fail_match = check_fragments.StageOutcome(1, "fail", ("r.pkill",))
        fail_other = check_fragments.StageOutcome(1, "fail", ("r.other",))
        passed = check_fragments.StageOutcome(0, "pass", ())

        self.assertIsNone(check_fragments.judge_fixture(blocked, fail_match))
        self.assertIsNotNone(check_fragments.judge_fixture(blocked, passed))
        self.assertIsNotNone(check_fragments.judge_fixture(blocked, fail_other))
        self.assertIsNone(check_fragments.judge_fixture(allowed, passed))
        self.assertIsNotNone(check_fragments.judge_fixture(allowed, fail_match))

    def test_collect_failures_combines_coverage_blocked_and_allowed(self) -> None:
        fixtures = (
            check_fragments.Fixture("pkill node", "blocked", "r.pkill"),
            check_fragments.Fixture("kill 1", "allowed", None),
        )
        failures = check_fragments.collect_failures(
            ("r.pkill", "r.rsync"),
            fixtures,
            (check_fragments.StageOutcome(0, "pass", ()),),
            check_fragments.StageOutcome(1, "fail", ("r.pkill",)),
        )
        self.assertEqual(len(failures), 3)
        self.assertIn("rule r.rsync has no blocked fixture", failures[0])
        self.assertIn("expected blocked by r.pkill", failures[1])
        self.assertIn(
            "allowed fixtures batch triggered unexpected findings", failures[2]
        )


if __name__ == "__main__":
    unittest.main()
