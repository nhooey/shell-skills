# Validate a norma v1.0 check-fragments catalog against its JSON Schema,
# resolve staged configs into a temporary workspace, verify zero drift with
# `norma check`, and confirm `norma audit-wiring` passes on a wired fixture
# and fails closed on an unwired workspace.
#
# Wrapped by `pkgs.writeShellApplication` in `dev/flake-module.nix` with
# `norma`, `check-jsonschema`, `coreutils`, and `jq` on PATH.

usage() {
  cat <<'EOF'
Usage: check-fragments verify --catalog FILE --schema FILE --policy FILE --harness-specs DIR --wiring-dir DIR

Validate a norma v1.0 check-fragments catalog, resolve staged configs into a
temporary workspace, verify zero drift with `norma check`, and audit wiring
with `norma audit-wiring` on wired and unwired workspaces.

Options:
  --catalog FILE        Path to check-fragments.yaml
  --schema FILE         Path to check-fragments.schema.json
  --policy FILE         Path to norma test policy YAML
  --harness-specs DIR   Path to agent-harness-specs registry
  --wiring-dir DIR      Directory of fixture harness/git/CI configs
  --help                Show this help message
EOF
}

if [ "$#" -eq 0 ]; then
  usage >&2
  exit 2
fi

case "$1" in
--help | -h)
  usage
  exit 0
  ;;
verify)
  shift
  ;;
*)
  printf 'check-fragments: unknown command: %s\n' "$1" >&2
  usage >&2
  exit 2
  ;;
esac

catalog=""
schema=""
policy=""
harness_specs=""
wiring_dir=""

while [ "$#" -gt 0 ]; do
  case "$1" in
  --catalog | --schema | --policy | --harness-specs | --wiring-dir)
    if [ "$#" -lt 2 ]; then
      printf 'check-fragments: missing argument for %s\n' "$1" >&2
      exit 2
    fi
    case "$1" in
    --catalog) catalog="$2" ;;
    --schema) schema="$2" ;;
    --policy) policy="$2" ;;
    --harness-specs) harness_specs="$2" ;;
    --wiring-dir) wiring_dir="$2" ;;
    esac
    shift 2
    ;;
  --help | -h)
    usage
    exit 0
    ;;
  *)
    printf 'check-fragments: unknown option: %s\n' "$1" >&2
    usage >&2
    exit 2
    ;;
  esac
done

for required in catalog schema policy harness_specs wiring_dir; do
  if [ -z "${!required}" ]; then
    printf 'check-fragments: missing required option --%s\n' "${required//_/-}" >&2
    usage >&2
    exit 2
  fi
done

check-jsonschema --schemafile "$schema" "$catalog"

tmp_dir="$(mktemp -d)"
cleanup() {
  rm --recursive --force -- "$tmp_dir"
}
trap cleanup EXIT

wired_dir="$tmp_dir/wired"
unwired_dir="$tmp_dir/unwired"
mkdir --parents "$wired_dir" "$unwired_dir"
cp --recursive --no-preserve=mode -- "$wiring_dir/." "$wired_dir/"

norma resolve \
  --repo "$wired_dir" \
  --policy "$policy" \
  --catalog "$catalog" \
  --harness-specs "$harness_specs" \
  --out .norma \
  --format json >/dev/null

norma check \
  --repo "$wired_dir" \
  --policy "$policy" \
  --catalog "$catalog" \
  --harness-specs "$harness_specs" \
  --dir .norma \
  --format json >/dev/null

for rel in \
  .norma/check-plan.json \
  .norma/effective-enforcement.json \
  .norma/stages/post-edit/.shellcheckrc \
  .norma/stages/post-edit/shellcheck.flags \
  .norma/stages/pre-tool/command-guard.yaml; do
  if [ ! -s "$wired_dir/$rel" ]; then
    printf 'check-fragments: missing or empty resolved artifact: %s\n' "$rel" >&2
    exit 1
  fi
done

wired_audit="$(norma audit-wiring \
  --repo "$wired_dir" \
  --policy "$policy" \
  --catalog "$catalog" \
  --harness-specs "$harness_specs" \
  --format json)"
if ! jq --exit-status '.all_verified == true and ((.parse_errors // []) | length == 0)' <<<"$wired_audit" >/dev/null; then
  printf 'check-fragments: wired audit-wiring failed verification:\n%s\n' "$wired_audit" >&2
  exit 1
fi

unwired_status=0
unwired_audit="$(norma audit-wiring \
  --repo "$unwired_dir" \
  --policy "$policy" \
  --catalog "$catalog" \
  --harness-specs "$harness_specs" \
  --format json)" || unwired_status=$?
if [ "$unwired_status" -ne 1 ]; then
  printf 'check-fragments: expected unwired audit-wiring to exit 1, got %d\n' "$unwired_status" >&2
  exit 1
fi
if ! jq --exit-status '.all_verified == false' <<<"$unwired_audit" >/dev/null; then
  printf 'check-fragments: expected unwired audit-wiring all_verified=false:\n%s\n' "$unwired_audit" >&2
  exit 1
fi

printf 'check-fragments: schema, resolve, check, and audit-wiring passed\n'
