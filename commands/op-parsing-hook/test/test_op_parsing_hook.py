"""Tests for op_parsing_hook.py and generate_grammar.py."""

from __future__ import annotations

import io
import json
import sys
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

HOOK_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(HOOK_DIR))

import generate_grammar  # noqa: E402
import op_parsing_hook  # noqa: E402

GRAMMAR = op_parsing_hook.load_grammar(HOOK_DIR / "op-grammar.json")


class GrammarParserTests(unittest.TestCase):
    SAMPLE_HELP = """\
Usage:  op [command] [flags]

Management Commands:
  document        Perform CRUD operations on Document items
  item            Perform CRUD operations on items

Commands:
  read            Read a secret reference
  signin          Sign in to a 1Password account

Global Flags:
      --account account    Select the account.
      --cache              Store and use cached information.
      --format string      Use this output format.
  -h, --help               Get help for op.
  -v, --version            version for op
"""

    def test_parses_subcommands_and_global_flags(self):
        parsed = generate_grammar.parse_help(self.SAMPLE_HELP)
        self.assertEqual(parsed["subcommands"], ("document", "item", "read", "signin"))
        self.assertEqual(
            parsed["global_flags"]["--account"], {"short": None, "takes_value": True}
        )
        self.assertEqual(
            parsed["global_flags"]["--cache"], {"short": None, "takes_value": False}
        )
        self.assertEqual(
            parsed["global_flags"]["--format"], {"short": None, "takes_value": True}
        )
        self.assertEqual(
            parsed["global_flags"]["--help"], {"short": "-h", "takes_value": False}
        )

    def test_bundled_grammar_contains_expected_commands_and_flags(self):
        self.assertTrue(GRAMMAR["global_flags"]["--account"]["takes_value"])
        self.assertTrue(GRAMMAR["global_flags"]["--format"]["takes_value"])
        self.assertFalse(GRAMMAR["global_flags"]["--cache"]["takes_value"])
        item_get_flags = GRAMMAR["commands"]["item"]["commands"]["get"]["flags"]
        self.assertIn("--reveal", item_get_flags)
        self.assertIn("--otp", item_get_flags)
        self.assertIn("get", GRAMMAR["commands"]["document"]["commands"])
        self.assertIn("--raw", GRAMMAR["commands"]["signin"]["flags"])


class OpParsingHookBlockedTests(unittest.TestCase):
    def assert_blocked(self, command: str, expected_rule: str) -> None:
        block = op_parsing_hook.check_command(
            command, GRAMMAR, op_parsing_hook.parse_shell_with_shfmt
        )
        self.assertIsNotNone(block, f"expected blocked ({expected_rule}): {command}")
        assert block is not None
        self.assertEqual(block.rule, expected_rule, f"command: {command}")

    # The 4 known gaps from CC Safety Net rulebook v2
    def test_blocks_gap_global_option_account_before_item(self):
        self.assert_blocked(
            "op --account my item get abc --format json", "op-item-format"
        )

    def test_blocks_gap_global_option_format_before_item(self):
        self.assert_blocked("op --format json item get abc", "op-item-format")

    def test_blocks_gap_uppercase_format_equals_json(self):
        self.assert_blocked("op item get abc --format=JSON", "op-item-format")

    def test_blocks_gap_op_format_env_prefix(self):
        self.assert_blocked("OP_FORMAT=json op item get abc", "op-item-format")

    # Additional env, quoting, pipe, subshell, and wrapper variations
    def test_blocks_env_and_export_op_format(self):
        self.assert_blocked("env OP_FORMAT=JSON op item get abc", "op-item-format")
        self.assert_blocked("export OP_FORMAT=json; op item get abc", "op-item-format")
        self.assert_blocked(
            "OP_FORMAT=json; export OP_FORMAT; op item get abc", "op-item-format"
        )
        self.assert_blocked('op item get abc --format="JSON"', "op-item-format")

    def test_blocks_every_rulebook_op_command(self):
        cases = [
            ("op read op://vault/item/field", "op-read"),
            ("op read --no-newline op://vault/item/field", "op-read"),
            ("op --account my read op://vault/item/field", "op-read"),
            ("/opt/homebrew/bin/op read op://vault/item/field", "op-read"),
            ("op item get abc --reveal --fields password", "op-item-reveal"),
            ("op item get abc --fields label=password --reveal", "op-item-reveal"),
            ("op --account my item get abc --reveal", "op-item-reveal"),
            ("op item get abc --otp", "op-item-reveal"),
            ("op item get abc --format json", "op-item-format"),
            ("op item get abc --format=json", "op-item-format"),
            ("op item get --format json abc", "op-item-format"),
            ("op item edit abc --format json", "op-item-format"),
            ("op item create --category Login --format json", "op-item-format"),
            ("op document get abc", "op-document-get"),
            ("op document get abc --out-file x.pdf", "op-document-get"),
            ("op run -- env", "op-run"),
            ("op run --no-masking -- env", "op-run"),
            ("op run -- sh -c 'echo $T | base64'", "op-run"),
            ("op inject -i t.tpl", "op-inject"),
            ("op inject -i t.tpl -o out.conf", "op-inject"),
            ("op signin --raw", "op-signin-raw"),
        ]
        for command, rule in cases:
            with self.subTest(command=command):
                self.assert_blocked(command, rule)

    def test_blocks_through_pipes_subshells_substitutions_and_wrappers(self):
        cases = [
            ("echo $(op read op://vault/item/field)", "op-read"),
            ("(op --account my item get abc --format json)", "op-item-format"),
            (
                "op item list --format json | op item get - --format json",
                "op-item-format",
            ),
            ("env FOO=1 op item get abc --format json", "op-item-format"),
            ("bash -c 'op item get abc --format json'", "op-item-format"),
            ("bash -c 'OP_FORMAT=json op item get abc'", "op-item-format"),
            (
                "nix develop --command op item get abc --format json",
                "op-item-format",
            ),
            ("nix develop -c op item get abc --format json", "op-item-format"),
            (
                "nix shell nixpkgs#_1password-cli --command op --account my item get abc --format=JSON",
                "op-item-format",
            ),
            ("nix develop --command op run -- env", "op-run"),
            (
                "nix run nixpkgs#_1password-cli -- read op://vault/item/field",
                "op-read",
            ),
            (
                "nix run nixpkgs#_1password-cli -- item get abc --reveal",
                "op-item-reveal",
            ),
            (
                "secretspec run -- op item get abc --format json",
                "op-item-format",
            ),
            (
                "secretspec run -- op read op://vault/item/field",
                "op-read",
            ),
        ]
        for command, rule in cases:
            with self.subTest(command=command):
                self.assert_blocked(command, rule)


class OpParsingHookAllowedTests(unittest.TestCase):
    def assert_allowed(self, command: str) -> None:
        block = op_parsing_hook.check_command(
            command, GRAMMAR, op_parsing_hook.parse_shell_with_shfmt
        )
        self.assertIsNone(block, f"expected allowed, got {block}: {command}")

    def test_allows_non_secret_op_calls_and_other_commands(self):
        cases = [
            "op item list",
            "op item list --format json",
            "op item list --vault Private --format=json",
            "OP_FORMAT=json op item list",
            "op item get abc --fields username",
            'op item get abc --fields "public key"',
            "op whoami",
            "op document list",
            "op vault list --format json",
            "op signin",
            "op --version",
            "op read --help",
            'echo "op read op://vault/item/field"',
            'git commit -m "block op item get --format json"',
            'secretspec get --reason "deploy" GITHUB_TOKEN',
            'secretspec run --reason "deploy" -- git push --tags',
            "nix run nixpkgs#hello",
            "nix develop --command bats tests",
        ]
        for command in cases:
            with self.subTest(command=command):
                self.assert_allowed(command)


class PreToolUseProtocolTests(unittest.TestCase):
    def test_denies_bash_tool_via_stdin_json(self):
        payload = json.dumps(
            {
                "hook_event_name": "PreToolUse",
                "tool_name": "Bash",
                "tool_input": {"command": "OP_FORMAT=json op item get abc"},
            }
        )
        out = io.StringIO()
        with mock.patch("sys.stdin", io.StringIO(payload)), redirect_stdout(out):
            code = op_parsing_hook.main([])
        self.assertEqual(code, 0)
        response = json.loads(out.getvalue())
        self.assertEqual(response["hookSpecificOutput"]["permissionDecision"], "deny")
        self.assertIn(
            "op-item-format",
            response["hookSpecificOutput"]["permissionDecisionReason"],
        )

    def test_allows_non_bash_tool(self):
        payload = json.dumps(
            {
                "hook_event_name": "PreToolUse",
                "tool_name": "Read",
                "tool_input": {"file_path": "/tmp/foo"},
            }
        )
        out = io.StringIO()
        with mock.patch("sys.stdin", io.StringIO(payload)), redirect_stdout(out):
            code = op_parsing_hook.main([])
        self.assertEqual(code, 0)
        self.assertEqual(out.getvalue(), "")


if __name__ == "__main__":
    unittest.main()
