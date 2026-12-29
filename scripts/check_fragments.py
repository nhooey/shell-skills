"""Validate norma v1.0 check-fragments catalogs and command-guard fixtures.

Commands:

  check-fragments verify --catalog FILE --schema FILE --policy FILE
                         --harness-specs DIR --fixtures FILE
      Validate FILE against norma's Draft 2020-12 check-fragments JSON Schema,
      resolve the catalog through `norma resolve` into a temporary workspace,
      verify zero drift with `norma check`, check the emitted staged configs,
      and evaluate every command-guard fixture through `norma run --stage pre-tool`.

Every `command-guard` rule in the resolved stage must have at least one
`blocked` fixture naming its `rule_id`, and every `allowed` fixture must pass
with zero findings.

Exit status: 0 when all checks pass, 1 when any check fails, 2 on bad usage.
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
import json
from pathlib import Path
import subprocess
import sys
import tempfile
from typing import Any


@dataclass(frozen=True, slots=True)
class CliArgs:
    command: str
    catalog: Path
    schema: Path
    policy: Path
    harness_specs: Path
    fixtures: Path


@dataclass(frozen=True, slots=True)
class Fixture:
    command: str
    expect: str
    rule_id: str | None


@dataclass(frozen=True, slots=True)
class StageOutcome:
    exit_code: int
    status: str
    rule_ids: tuple[str, ...]
    error: str | None = None


# Pure core


def parse_args(argv: tuple[str, ...] | list[str]) -> CliArgs:
    parser = argparse.ArgumentParser(
        prog="check-fragments",
        description="Validate norma v1.0 check-fragments catalogs and command-guard fixtures.",
        epilog=(
            "Example: check-fragments verify "
            "--catalog linters/shell-hygiene/check-fragments.yaml "
            "--schema check-fragments.schema.json "
            "--policy tests/fixtures/norma-policy.yaml "
            "--harness-specs ./agent-harness-specs "
            "--fixtures tests/fixtures/command-guard-fixtures.json"
        ),
    )
    commands = parser.add_subparsers(dest="command", metavar="COMMAND", required=True)
    verify = commands.add_parser(
        "verify",
        help="validate schema, resolve staged configs, and run command-guard fixtures",
        description=(
            "Validate a check-fragments catalog against norma's Draft 2020-12 "
            "JSON Schema, run `norma resolve` and `norma check`, verify emitted "
            "configs, and test command-guard fixtures via `norma run --stage pre-tool`."
        ),
    )
    verify.add_argument(
        "--catalog", required=True, type=Path, help="path to check-fragments.yaml"
    )
    verify.add_argument(
        "--schema",
        required=True,
        type=Path,
        help="path to check-fragments.schema.json",
    )
    verify.add_argument(
        "--policy", required=True, type=Path, help="path to norma.yaml test policy"
    )
    verify.add_argument(
        "--harness-specs",
        required=True,
        type=Path,
        help="path to agent-harness-specs registry",
    )
    verify.add_argument(
        "--fixtures",
        required=True,
        type=Path,
        help="path to command-guard fixtures JSON",
    )
    ns = parser.parse_args(argv)
    return CliArgs(
        command=ns.command,
        catalog=ns.catalog,
        schema=ns.schema,
        policy=ns.policy,
        harness_specs=ns.harness_specs,
        fixtures=ns.fixtures,
    )


def parse_fixtures(raw: dict[str, Any]) -> tuple[Fixture, ...]:
    """Decode immutable Fixture records from a parsed fixtures document."""
    return tuple(
        Fixture(
            command=item["command"],
            expect=item["expect"],
            rule_id=item.get("rule_id"),
        )
        for item in raw.get("fixtures", ())
    )


def partition_fixtures(
    fixtures: tuple[Fixture, ...],
) -> tuple[tuple[Fixture, ...], tuple[Fixture, ...], tuple[Fixture, ...]]:
    """Split fixtures into (blocked, allowed, unknown) immutable tuples."""
    blocked = tuple(f for f in fixtures if f.expect == "blocked")
    allowed = tuple(f for f in fixtures if f.expect == "allowed")
    unknown = tuple(f for f in fixtures if f.expect not in ("blocked", "allowed"))
    return (blocked, allowed, unknown)


def combine_allowed_script(allowed: tuple[Fixture, ...]) -> str:
    """Combine allowed fixture commands into one multi-statement shell script."""
    return "\n".join(fixture.command for fixture in allowed)


def extract_planned_guard_rules(check_plan: dict[str, Any]) -> tuple[str, ...]:
    """Return sorted command-guard rule_ids planned for the pre-tool stage."""
    rules = (
        check_plan.get("stages", {})
        .get("pre-tool", {})
        .get("tools", {})
        .get("command-guard", {})
        .get("rules", ())
    )
    return tuple(sorted(str(rule) for rule in rules))


def check_shellcheck_outputs(shellcheckrc: str, flags: str) -> tuple[str, ...]:
    """Verify emitted shellcheck config and flags include expected dialect and options."""
    required_rc = ("shell=bash", "enable=")
    required_flags = ("--shell=bash", "--severity=warning", "--enable=")
    rc_errors = tuple(
        f"missing `{needle}` in emitted .shellcheckrc"
        for needle in required_rc
        if needle not in shellcheckrc
    )
    flag_errors = tuple(
        f"missing `{needle}` in emitted shellcheck.flags"
        for needle in required_flags
        if needle not in flags
    )
    return rc_errors + flag_errors


def parse_stage_outcome(exit_code: int, stdout: str, stderr: str) -> StageOutcome:
    """Parse `norma run --format json` output into an immutable StageOutcome."""
    trimmed = stdout.strip()
    if not trimmed:
        return StageOutcome(
            exit_code=exit_code,
            status="error",
            rule_ids=(),
            error=stderr.strip() or "empty stdout from norma run",
        )
    try:
        payload = json.loads(trimmed)
    except json.JSONDecodeError as exc:
        return StageOutcome(
            exit_code=exit_code,
            status="error",
            rule_ids=(),
            error=f"invalid JSON from norma run: {exc}",
        )
    findings = payload.get("findings", ())
    rule_ids = tuple(str(finding.get("rule_id", "")) for finding in findings)
    return StageOutcome(
        exit_code=exit_code,
        status=str(payload.get("status", "unknown")),
        rule_ids=rule_ids,
    )


def uncovered_rules(
    planned_rules: tuple[str, ...],
    fixtures: tuple[Fixture, ...],
) -> tuple[str, ...]:
    """Return command-guard rule_ids with no `blocked` fixture."""
    covered = frozenset(
        fixture.rule_id
        for fixture in fixtures
        if fixture.expect == "blocked" and fixture.rule_id
    )
    return tuple(rule for rule in planned_rules if rule not in covered)


def judge_fixture(fixture: Fixture, outcome: StageOutcome) -> str | None:
    """Return a failure diagnostic for one fixture, or None when it passes."""
    if outcome.error is not None:
        return f"[{fixture.command}] runner error: {outcome.error}"
    match fixture.expect:
        case "blocked":
            if outcome.exit_code == 0 or outcome.status != "fail":
                return (
                    f"[{fixture.command}] expected blocked by {fixture.rule_id}, "
                    f"got status={outcome.status} exit={outcome.exit_code}"
                )
            if fixture.rule_id not in outcome.rule_ids:
                return (
                    f"[{fixture.command}] expected rule_id {fixture.rule_id}, "
                    f"got {outcome.rule_ids}"
                )
            return None
        case "allowed":
            if outcome.exit_code != 0 or outcome.status != "pass" or outcome.rule_ids:
                return (
                    f"[{fixture.command}] expected allowed, got "
                    f"status={outcome.status} exit={outcome.exit_code} rules={outcome.rule_ids}"
                )
            return None
        case _:
            return f"[{fixture.command}] unknown expect: {fixture.expect}"


def judge_allowed_batch(
    allowed: tuple[Fixture, ...],
    outcome: StageOutcome | None,
) -> tuple[str, ...]:
    """Judge the combined allowed-commands batch outcome."""
    if not allowed:
        return ()
    if outcome is None:
        return ("allowed fixtures batch was not executed",)
    if outcome.error is not None:
        return (f"allowed batch runner error: {outcome.error}",)
    if outcome.exit_code != 0 or outcome.status != "pass" or outcome.rule_ids:
        return (
            f"allowed fixtures batch triggered unexpected findings: "
            f"status={outcome.status} exit={outcome.exit_code} rules={outcome.rule_ids}",
        )
    return ()


def collect_failures(
    planned_rules: tuple[str, ...],
    fixtures: tuple[Fixture, ...],
    blocked_outcomes: tuple[StageOutcome, ...],
    allowed_outcome: StageOutcome | None,
) -> tuple[str, ...]:
    """Collect rule-coverage, blocked-fixture, and allowed-batch diagnostics."""
    blocked, allowed, unknown = partition_fixtures(fixtures)
    coverage_errors = tuple(
        f"rule {rule_id} has no blocked fixture"
        for rule_id in uncovered_rules(planned_rules, fixtures)
    )
    empty_error = ("no command-guard fixtures configured",) if not fixtures else ()
    unknown_errors = tuple(
        f"[{fixture.command}] unknown expect: {fixture.expect}" for fixture in unknown
    )
    blocked_errors = tuple(
        message
        for fixture, outcome in zip(blocked, blocked_outcomes, strict=True)
        if (message := judge_fixture(fixture, outcome)) is not None
    )
    allowed_errors = judge_allowed_batch(allowed, allowed_outcome)
    return (
        coverage_errors + empty_error + unknown_errors + blocked_errors + allowed_errors
    )


# Thin shell


def run_schema_check(schema: Path, catalog: Path) -> str | None:
    res = subprocess.run(
        ["check-jsonschema", "--schemafile", str(schema), str(catalog)],
        capture_output=True,
        text=True,
        check=False,
    )
    return (
        None
        if res.returncode == 0
        else f"schema validation failed: {(res.stderr or res.stdout).strip()}"
    )


def run_norma_command(argv: tuple[str, ...], label: str) -> str | None:
    res = subprocess.run(argv, capture_output=True, text=True, check=False)
    return (
        None
        if res.returncode == 0
        else f"{label} failed: {(res.stderr or res.stdout).strip()}"
    )


def run_command_fixture(repo_dir: Path, command: str) -> StageOutcome:
    res = subprocess.run(
        [
            "norma",
            "run",
            "--stage",
            "pre-tool",
            "--repo",
            str(repo_dir),
            "--dir",
            ".norma",
            "--command",
            command,
            "--format",
            "json",
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    return parse_stage_outcome(res.returncode, res.stdout, res.stderr)


def verify_catalog(args: CliArgs) -> tuple[str, ...]:
    schema_error = run_schema_check(args.schema, args.catalog)
    if schema_error is not None:
        return (schema_error,)

    fixtures = parse_fixtures(json.loads(args.fixtures.read_text(encoding="utf-8")))
    blocked, allowed, _ = partition_fixtures(fixtures)
    with tempfile.TemporaryDirectory() as tmpdir:
        repo_dir = Path(tmpdir)
        resolve_error = run_norma_command(
            (
                "norma",
                "resolve",
                "--repo",
                str(repo_dir),
                "--policy",
                str(args.policy),
                "--catalog",
                str(args.catalog),
                "--harness-specs",
                str(args.harness_specs),
                "--out",
                ".norma",
                "--format",
                "json",
            ),
            "norma resolve",
        )
        if resolve_error is not None:
            return (resolve_error,)

        drift_error = run_norma_command(
            (
                "norma",
                "check",
                "--repo",
                str(repo_dir),
                "--policy",
                str(args.policy),
                "--catalog",
                str(args.catalog),
                "--harness-specs",
                str(args.harness_specs),
                "--dir",
                ".norma",
                "--format",
                "json",
            ),
            "norma check",
        )
        if drift_error is not None:
            return (drift_error,)

        plan_path = repo_dir / ".norma/check-plan.json"
        shellcheck_rc = repo_dir / ".norma/stages/post-edit/.shellcheckrc"
        shellcheck_flags = repo_dir / ".norma/stages/post-edit/shellcheck.flags"
        guard_cfg = repo_dir / ".norma/stages/pre-tool/command-guard.yaml"
        missing = tuple(
            f"missing resolved artifact: {path.relative_to(repo_dir)}"
            for path in (plan_path, shellcheck_rc, shellcheck_flags, guard_cfg)
            if not path.is_file()
        )
        if missing:
            return missing

        shellcheck_errors = check_shellcheck_outputs(
            shellcheck_rc.read_text(encoding="utf-8"),
            shellcheck_flags.read_text(encoding="utf-8"),
        )
        check_plan = json.loads(plan_path.read_text(encoding="utf-8"))
        planned_rules = extract_planned_guard_rules(check_plan)

        with ThreadPoolExecutor(max_workers=8) as pool:
            allowed_future = (
                pool.submit(
                    run_command_fixture, repo_dir, combine_allowed_script(allowed)
                )
                if allowed
                else None
            )
            blocked_futures = tuple(
                pool.submit(run_command_fixture, repo_dir, fixture.command)
                for fixture in blocked
            )
            blocked_outcomes = tuple(future.result() for future in blocked_futures)
            allowed_outcome = (
                allowed_future.result() if allowed_future is not None else None
            )

        return shellcheck_errors + collect_failures(
            planned_rules, fixtures, blocked_outcomes, allowed_outcome
        )


def main(argv: list[str] | None = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)
    failures = verify_catalog(args)
    if failures:
        for message in failures:
            print(f"FAIL: {message}", file=sys.stderr)
        print(
            f"check-fragments: {len(failures)} failure(s) for {args.catalog}",
            file=sys.stderr,
        )
        return 1
    fixture_count = len(
        parse_fixtures(json.loads(args.fixtures.read_text(encoding="utf-8")))
    )
    print(
        f"check-fragments: schema, resolve, check, and {fixture_count} fixtures passed"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
