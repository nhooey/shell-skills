"""Validate norma v1.0 check-fragments catalogs, emitted configs, and wiring.

Commands:

  check-fragments verify --catalog FILE --schema FILE --policy FILE
                         --harness-specs DIR --wiring-dir DIR
      Validate FILE against norma's Draft 2020-12 check-fragments JSON Schema,
      resolve the catalog through `norma resolve` into a temporary workspace
      seeded with DIR, verify zero drift with `norma check`, validate the
      emitted `.norma/stages/pre-tool/command-guard.yaml` and ShellCheck
      artifacts, and confirm `norma audit-wiring` recognizes standalone
      `external_enforcers` (`bin/command-guard`) when wired and fails closed
      when unwired.

Exit status: 0 when all checks pass, 1 when any check fails, 2 on bad usage.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from typing import Any

FORBIDDEN_REGEX_KEYS = frozenset(
    ("regex", "regexp", "pattern", "regex_pattern", "match_regex")
)
VALID_GUARD_ACTIONS = frozenset(("deny", "warn", "allow"))


@dataclass(frozen=True, slots=True)
class CliArgs:
    command: str
    catalog: Path
    schema: Path
    policy: Path
    harness_specs: Path
    wiring_dir: Path


@dataclass(frozen=True, slots=True)
class WiringAuditOutcome:
    exit_code: int
    all_verified: bool
    observed_wiring: dict[str, dict[str, str]]
    parse_errors: tuple[str, ...]
    error: str | None = None


# Pure core


def parse_args(argv: tuple[str, ...] | list[str]) -> CliArgs:
    parser = argparse.ArgumentParser(
        prog="check-fragments",
        description="Validate norma v1.0 check-fragments catalogs, emitted configs, and wiring.",
        epilog=(
            "Example: check-fragments verify "
            "--catalog linters/shell-hygiene/check-fragments.yaml "
            "--schema check-fragments.schema.json "
            "--policy tests/fixtures/norma-policy.yaml "
            "--harness-specs ./agent-harness-specs "
            "--wiring-dir tests/fixtures/wiring"
        ),
    )
    commands = parser.add_subparsers(dest="command", metavar="COMMAND", required=True)
    verify = commands.add_parser(
        "verify",
        help="validate schema, resolve staged configs, and audit external-enforcer wiring",
        description=(
            "Validate a check-fragments catalog against norma's Draft 2020-12 "
            "JSON Schema, run `norma resolve` and `norma check`, validate the "
            "emitted command-guard.yaml and shellcheck artifacts, and verify "
            "`norma audit-wiring` external_enforcers detection."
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
        "--wiring-dir",
        required=True,
        type=Path,
        help="directory of fixture harness/git/CI configs for norma audit-wiring",
    )
    ns = parser.parse_args(argv)
    return CliArgs(
        command=ns.command,
        catalog=ns.catalog,
        schema=ns.schema,
        policy=ns.policy,
        harness_specs=ns.harness_specs,
        wiring_dir=ns.wiring_dir,
    )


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


def find_forbidden_regex_keys(node: Any, path: tuple[str, ...] = ()) -> tuple[str, ...]:
    """Return paths of any forbidden regex-matching keys nested inside a YAML map."""
    if isinstance(node, dict):
        own = tuple(
            ".".join(path + (str(k),))
            for k in node
            if str(k).lower() in FORBIDDEN_REGEX_KEYS
        )
        nested = tuple(
            hit
            for k, v in node.items()
            for hit in find_forbidden_regex_keys(v, path + (str(k),))
        )
        return own + nested
    if isinstance(node, list):
        return tuple(
            hit
            for idx, item in enumerate(node)
            for hit in find_forbidden_regex_keys(item, path + (str(idx),))
        )
    return ()


def check_command_guard_doc(
    doc: dict[str, Any],
    planned_rules: tuple[str, ...],
) -> tuple[str, ...]:
    """Validate emitted command-guard.yaml structure and parity with check-plan."""
    header_errors = (
        (
            f"command-guard.yaml schema_version must be '1.0', got {doc.get('schema_version')!r}",
        )
        if doc.get("schema_version") != "1.0"
        else ()
    ) + (
        (f"command-guard.yaml parser must be 'shell_ast', got {doc.get('parser')!r}",)
        if doc.get("parser") != "shell_ast"
        else ()
    )
    regex_errors = tuple(
        f"command-guard.yaml contains forbidden regex key at {hit}"
        for hit in find_forbidden_regex_keys(doc)
    )
    raw_rules = doc.get("rules")
    if not isinstance(raw_rules, list) or not raw_rules:
        return (
            header_errors
            + regex_errors
            + ("command-guard.yaml must declare a non-empty rules list",)
        )

    emitted_ids = tuple(
        sorted(
            str(rule.get("rule_id", "")) for rule in raw_rules if isinstance(rule, dict)
        )
    )
    parity_errors = (
        (
            f"command-guard.yaml rule_ids {emitted_ids} do not match planned rules {planned_rules}",
        )
        if emitted_ids != planned_rules
        else ()
    )
    rule_errors = tuple(
        err
        for idx, rule in enumerate(raw_rules)
        for err in _validate_guard_rule(idx, rule)
    )
    return header_errors + regex_errors + parity_errors + rule_errors


def _validate_guard_rule(idx: int, rule: Any) -> tuple[str, ...]:
    if not isinstance(rule, dict):
        return (f"command-guard.yaml rules[{idx}] must be a map",)
    rule_id = str(rule.get("rule_id", f"rules[{idx}]"))
    match_spec = rule.get("match")
    commands = match_spec.get("commands") if isinstance(match_spec, dict) else None
    deny_patterns = rule.get("deny_patterns")
    has_matcher = (isinstance(commands, list) and bool(commands)) or (
        isinstance(deny_patterns, list) and bool(deny_patterns)
    )
    return (
        (
            (f"{rule_id}: unsupported action {rule.get('action')!r}",)
            if rule.get("action") not in VALID_GUARD_ACTIONS
            else ()
        )
        + (
            (f"{rule_id}: match must declare non-empty commands or deny_patterns",)
            if not has_matcher
            else ()
        )
        + (
            (f"{rule_id}: missing non-empty message",)
            if not isinstance(rule.get("message"), str) or not rule["message"].strip()
            else ()
        )
    )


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


def check_effective_enforcement(
    doc: dict[str, Any],
    planned_rules: tuple[str, ...],
) -> tuple[str, ...]:
    """Verify effective-enforcement.json marks every planned command-guard rule verified."""
    summary = doc.get("rule_summary")
    if not isinstance(summary, dict):
        return ("effective-enforcement.json missing rule_summary map",)
    return tuple(
        f"effective-enforcement.json rule {rule_id}: expected wiring_status='verified', "
        f"got {summary.get(rule_id, {}).get('wiring_status')!r}"
        for rule_id in planned_rules
        if summary.get(rule_id, {}).get("wiring_status") != "verified"
    )


def parse_wiring_audit(exit_code: int, stdout: str, stderr: str) -> WiringAuditOutcome:
    """Parse `norma audit-wiring --format json` output into an immutable outcome."""
    trimmed = stdout.strip()
    if not trimmed:
        return WiringAuditOutcome(
            exit_code=exit_code,
            all_verified=False,
            observed_wiring={},
            parse_errors=(),
            error=stderr.strip() or "empty stdout from norma audit-wiring",
        )
    try:
        payload = json.loads(trimmed)
    except json.JSONDecodeError as exc:
        return WiringAuditOutcome(
            exit_code=exit_code,
            all_verified=False,
            observed_wiring={},
            parse_errors=(),
            error=f"invalid JSON from norma audit-wiring: {exc}",
        )
    raw_wiring = payload.get("observed_wiring")
    observed = (
        {
            str(target): {str(stage): str(status) for stage, status in stages.items()}
            for target, stages in raw_wiring.items()
            if isinstance(stages, dict)
        }
        if isinstance(raw_wiring, dict)
        else {}
    )
    parse_errors = tuple(str(err) for err in payload.get("parse_errors", ()))
    return WiringAuditOutcome(
        exit_code=exit_code,
        all_verified=bool(payload.get("all_verified")),
        observed_wiring=observed,
        parse_errors=parse_errors,
    )


def check_wired_audit(
    outcome: WiringAuditOutcome,
    expected_harnesses: tuple[str, ...],
) -> tuple[str, ...]:
    """Verify wired fixture audit marks all targets verified with zero parse errors."""
    if outcome.error is not None:
        return (f"wired audit-wiring error: {outcome.error}",)
    base_errors = (
        (
            f"wired audit-wiring expected exit_code=0 and all_verified=true, "
            f"got exit={outcome.exit_code} all_verified={outcome.all_verified}",
        )
        if outcome.exit_code != 0 or not outcome.all_verified
        else ()
    ) + (
        (f"wired audit-wiring reported parse_errors: {outcome.parse_errors}",)
        if outcome.parse_errors
        else ()
    )
    harness_errors = tuple(
        f"wired audit-wiring expected {harness}/pre-tool='verified', "
        f"got {outcome.observed_wiring.get(harness, {}).get('pre-tool')!r}"
        for harness in expected_harnesses
        if outcome.observed_wiring.get(harness, {}).get("pre-tool") != "verified"
    )
    return base_errors + harness_errors


def check_unwired_audit(
    outcome: WiringAuditOutcome,
    expected_harnesses: tuple[str, ...],
) -> tuple[str, ...]:
    """Verify unwired repo fails closed with missing pre-tool status."""
    if outcome.error is not None:
        return (f"unwired audit-wiring error: {outcome.error}",)
    base_errors = (
        (
            f"unwired audit-wiring must fail closed (exit=1, all_verified=false), "
            f"got exit={outcome.exit_code} all_verified={outcome.all_verified}",
        )
        if outcome.exit_code != 1 or outcome.all_verified
        else ()
    )
    harness_errors = tuple(
        f"unwired audit-wiring expected {harness}/pre-tool='missing', "
        f"got {outcome.observed_wiring.get(harness, {}).get('pre-tool')!r}"
        for harness in expected_harnesses
        if outcome.observed_wiring.get(harness, {}).get("pre-tool") != "missing"
    )
    return base_errors + harness_errors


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


def load_yaml_via_yq(path: Path) -> tuple[dict[str, Any] | None, str | None]:
    res = subprocess.run(
        ["yq", "-o=json", ".", str(path)],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        return (
            None,
            f"yq failed to parse {path.name}: {(res.stderr or res.stdout).strip()}",
        )
    try:
        parsed = json.loads(res.stdout)
    except json.JSONDecodeError as exc:
        return (None, f"invalid JSON from yq for {path.name}: {exc}")
    if not isinstance(parsed, dict):
        return (None, f"{path.name} root must be a YAML map")
    return (parsed, None)


def run_wiring_audit(
    repo_dir: Path,
    policy: Path,
    catalog: Path,
    harness_specs: Path,
) -> WiringAuditOutcome:
    res = subprocess.run(
        [
            "norma",
            "audit-wiring",
            "--repo",
            str(repo_dir),
            "--policy",
            str(policy),
            "--catalog",
            str(catalog),
            "--harness-specs",
            str(harness_specs),
            "--format",
            "json",
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    return parse_wiring_audit(res.returncode, res.stdout, res.stderr)


def copy_writable_tree(src: Path, dst: Path) -> None:
    """Copy fixture files from a possibly read-only Nix store tree into writable dst."""
    for entry in src.rglob("*"):
        rel = entry.relative_to(src)
        target = dst / rel
        if entry.is_dir():
            target.mkdir(parents=True, exist_ok=True)
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(entry, target)


def verify_catalog(args: CliArgs) -> tuple[str, ...]:
    schema_error = run_schema_check(args.schema, args.catalog)
    if schema_error is not None:
        return (schema_error,)

    policy_doc, policy_error = load_yaml_via_yq(args.policy)
    if policy_error is not None or policy_doc is None:
        return (policy_error or "failed to parse policy",)
    expected_harnesses = tuple(
        str(h) for h in policy_doc.get("targets", {}).get("harnesses", ())
    )

    with (
        tempfile.TemporaryDirectory() as wired_tmp,
        tempfile.TemporaryDirectory() as unwired_tmp,
    ):
        wired_dir = Path(wired_tmp)
        unwired_dir = Path(unwired_tmp)
        copy_writable_tree(args.wiring_dir, wired_dir)

        resolve_error = run_norma_command(
            (
                "norma",
                "resolve",
                "--repo",
                str(wired_dir),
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
                str(wired_dir),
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

        plan_path = wired_dir / ".norma/check-plan.json"
        enforcement_path = wired_dir / ".norma/effective-enforcement.json"
        shellcheck_rc = wired_dir / ".norma/stages/post-edit/.shellcheckrc"
        shellcheck_flags = wired_dir / ".norma/stages/post-edit/shellcheck.flags"
        guard_cfg = wired_dir / ".norma/stages/pre-tool/command-guard.yaml"
        missing = tuple(
            f"missing resolved artifact: {path.relative_to(wired_dir)}"
            for path in (
                plan_path,
                enforcement_path,
                shellcheck_rc,
                shellcheck_flags,
                guard_cfg,
            )
            if not path.is_file()
        )
        if missing:
            return missing

        check_plan = json.loads(plan_path.read_text(encoding="utf-8"))
        planned_rules = extract_planned_guard_rules(check_plan)
        guard_doc, guard_parse_error = load_yaml_via_yq(guard_cfg)
        guard_errors = (
            (guard_parse_error,)
            if guard_parse_error is not None or guard_doc is None
            else check_command_guard_doc(guard_doc, planned_rules)
        )
        shellcheck_errors = check_shellcheck_outputs(
            shellcheck_rc.read_text(encoding="utf-8"),
            shellcheck_flags.read_text(encoding="utf-8"),
        )
        enforcement_doc = json.loads(enforcement_path.read_text(encoding="utf-8"))
        enforcement_errors = check_effective_enforcement(enforcement_doc, planned_rules)
        wired_audit = run_wiring_audit(
            wired_dir, args.policy, args.catalog, args.harness_specs
        )
        unwired_audit = run_wiring_audit(
            unwired_dir, args.policy, args.catalog, args.harness_specs
        )
        return (
            guard_errors
            + shellcheck_errors
            + enforcement_errors
            + check_wired_audit(wired_audit, expected_harnesses)
            + check_unwired_audit(unwired_audit, expected_harnesses)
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
    print(
        "check-fragments: schema, resolve, check, command-guard.yaml, and audit-wiring passed"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
