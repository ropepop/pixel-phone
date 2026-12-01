#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
WORKSPACE_ROOT="$(cd "${REPO_ROOT}/.." && pwd)"
TOOL_WRAPPER="${WORKSPACE_ROOT}/tools/pixel/redeploy.sh"
SOURCE_SCRIPT="${REPO_ROOT}/scripts/android/pixel_redeploy.sh"
RETENTION_HELPER="${WORKSPACE_ROOT}/tools/pixel/artifact_retention.sh"
CLEANUP_SCRIPT="${WORKSPACE_ROOT}/tools/pixel/cleanup_workspace.sh"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "${TMP_ROOT}"' EXIT

if [[ ! -f "${TOOL_WRAPPER}" ]]; then
  echo "FAIL: missing tools/pixel/redeploy.sh" >&2
  exit 1
fi

if [[ ! -f "${SOURCE_SCRIPT}" ]]; then
  echo "FAIL: missing orchestrator/scripts/android/pixel_redeploy.sh" >&2
  exit 1
fi

if ! rg -Fq '/orchestrator/scripts/android/pixel_redeploy.sh' "${TOOL_WRAPPER}"; then
  echo "FAIL: tools/pixel/redeploy.sh no longer delegates to pixel_redeploy.sh" >&2
  exit 1
fi

for required in '--scope' '--mode' '--profile' '--rootfs-tarball' '--skip-build' '--destructive-e2e'; do
  if ! rg -Fq -- "${required}" "${SOURCE_SCRIPT}"; then
    echo "FAIL: pixel_redeploy.sh missing ${required} flag" >&2
    exit 1
  fi
done

if ! rg -Fq 'time.monotonic_ns()' "${SOURCE_SCRIPT}"; then
  echo "FAIL: pixel_redeploy.sh no longer measures phases with a monotonic clock" >&2
  exit 1
fi

for logging_config_path in \
  'data/local/pixel-stack/conf/apps/ticket-screen.env' \
  'data/local/pixel-stack/conf/apps/operational-logging.env' \
  'data/local/pixel-stack/conf/apps/operational-logging-token'; do
  if ! rg -Fq "${logging_config_path}" "${SOURCE_SCRIPT}"; then
    echo "FAIL: deploy-config does not classify ${logging_config_path} as a Ticket restart input" >&2
    exit 1
  fi
done
if ! rg -Fq '(( seen_ticket == 1 )) && actions+=("restart_component ticket_screen")' "${SOURCE_SCRIPT}"; then
  echo "FAIL: central logging config changes no longer restart the Ticket/orchestrator process" >&2
  exit 1
fi

if ! rg -Fq 'package_runtime_bundle.sh' "${SOURCE_SCRIPT}"; then
  echo "FAIL: pixel_redeploy.sh no longer packages runtime bundles" >&2
  exit 1
fi

if ! rg -Fq -- '--platform-only' "${SOURCE_SCRIPT}"; then
  echo "FAIL: pixel_redeploy.sh missing platform-only runtime bundle packaging path" >&2
  exit 1
fi

if ! rg -Uq 'if \[\[ "\$\{PROFILE\}" == "full" \]\]; then\s+cmd\+=\(--full\)' "${SOURCE_SCRIPT}"; then
  echo "FAIL: full profile no longer requests strict runtime bundle packaging" >&2
  exit 1
fi

if ! rg -Fq -- '--package-only' "${SOURCE_SCRIPT}"; then
  echo "FAIL: pixel_redeploy.sh no longer reuses workload package-only entrypoints" >&2
  exit 1
fi

if ! rg -Fq -- '--validate-only' "${SOURCE_SCRIPT}"; then
  echo "FAIL: pixel_redeploy.sh no longer reuses workload validate-only entrypoints" >&2
  exit 1
fi

if ! rg -Fq 'output/pixel/redeploy/' "${SOURCE_SCRIPT}"; then
  echo "FAIL: pixel_redeploy.sh missing canonical report directory" >&2
  exit 1
fi

if ! rg -Fq 'summary.json' "${SOURCE_SCRIPT}"; then
  echo "FAIL: pixel_redeploy.sh missing machine-readable summary output" >&2
  exit 1
fi

if ! rg -Fq 'runtime_freshness_args' "${SOURCE_SCRIPT}"; then
  echo "FAIL: pixel_redeploy.sh missing dedicated runtime freshness argument builder" >&2
  exit 1
fi

if ! rg -Fq 'ticket_screen' "${SOURCE_SCRIPT}"; then
  echo "FAIL: pixel_redeploy.sh does not expose the ticket_screen scope" >&2
  exit 1
fi

if ! rg -Fq 'add_optional_arg cmd --component-release-dir "${DNS_RELEASE_DIR}"' "${SOURCE_SCRIPT}"; then
  echo "FAIL: pixel_redeploy.sh missing bootstrap-time dns release staging contract" >&2
  exit 1
fi

for required in 'rooted-freshness.pre.txt' 'rooted-freshness.post.txt' 'preflight' 'finalState' 'liveDnsRuntimeConverged' 'rootedFreshnessReport'; do
  if ! rg -Fq -- "${required}" "${SOURCE_SCRIPT}"; then
    echo "FAIL: pixel_redeploy.sh missing ${required} reporting contract" >&2
    exit 1
  fi
done

if ! rg -Fq 'validate_dns_contract' "${SOURCE_SCRIPT}"; then
  echo "FAIL: pixel_redeploy.sh missing DNS contract validation" >&2
  exit 1
fi

WORKSPACE_FIXTURE="${TMP_ROOT}/workspace"
ORCHESTRATOR_FIXTURE="${WORKSPACE_FIXTURE}/orchestrator"
STATE_DIR="${TMP_ROOT}/state"
BIN_DIR="${TMP_ROOT}/bin"
RELEASE_DIR="${WORKSPACE_FIXTURE}/workloads/train-bot/.artifacts/component-releases/train_bot-20260309T105826Z-332599446cd3"

mkdir -p \
  "${ORCHESTRATOR_FIXTURE}/scripts/android" \
  "${WORKSPACE_FIXTURE}/tools/pixel" \
  "${WORKSPACE_FIXTURE}/workloads/train-bot/scripts/pixel" \
  "${WORKSPACE_FIXTURE}/workloads/site-notifications/scripts/pixel" \
  "${WORKSPACE_FIXTURE}/output/pixel" \
  "${RELEASE_DIR}/artifacts" \
  "${BIN_DIR}" \
  "${STATE_DIR}"

mkdir -p "${ORCHESTRATOR_FIXTURE}/configs" "${TMP_ROOT}/tmp"
printf '{"modules":{},"ddns":{"enabled":false}}\n' > "${ORCHESTRATOR_FIXTURE}/configs/orchestrator-config-v1.production.json"
export TMPDIR="${TMP_ROOT}/tmp" PIXEL_TRANSPORT_CONTROL_DIR="${TMP_ROOT}/control" \
  PIXEL_SSH_KNOWN_HOSTS_FILE="${TMP_ROOT}/known/hosts" DEPLOY_TIMING_REPORTER="${TMP_ROOT}/no-reporter"

git -C "${WORKSPACE_FIXTURE}" init -q

cp "${SOURCE_SCRIPT}" "${ORCHESTRATOR_FIXTURE}/scripts/android/pixel_redeploy.sh"
chmod +x "${ORCHESTRATOR_FIXTURE}/scripts/android/pixel_redeploy.sh"
cp "${WORKSPACE_ROOT}/tools/pixel/transport.sh" "${WORKSPACE_FIXTURE}/tools/pixel/transport.sh"
cp "${RETENTION_HELPER}" "${WORKSPACE_FIXTURE}/tools/pixel/artifact_retention.sh"
cat > "${WORKSPACE_FIXTURE}/tools/pixel/cleanup_workspace.sh" <<'EOF_CLEANUP'
#!/usr/bin/env bash
printf 'cleanup\n' >> "${FAKE_STATE_DIR}/cleanup-effects.log"
EOF_CLEANUP
chmod +x "${WORKSPACE_FIXTURE}/tools/pixel/cleanup_workspace.sh"
cp "${TOOL_WRAPPER}" "${WORKSPACE_FIXTURE}/tools/pixel/redeploy.sh"

cat > "${ORCHESTRATOR_FIXTURE}/scripts/android/build_orchestrator_apk.sh" <<'EOF_BUILD'
#!/usr/bin/env bash
set -euo pipefail
mkdir -p "$(dirname "${FAKE_STATE_DIR}/apk-builds.log")"
printf 'build\n' >> "${FAKE_STATE_DIR}/apk-builds.log"
exit "${FAKE_BUILD_EXIT:-0}"
EOF_BUILD
chmod +x "${ORCHESTRATOR_FIXTURE}/scripts/android/build_orchestrator_apk.sh"

cat > "${ORCHESTRATOR_FIXTURE}/scripts/android/deploy_orchestrator_apk.sh" <<'EOF_DEPLOY'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >> "${FAKE_STATE_DIR}/${FAKE_LOG_PREFIX}-deploy-invocations.log"
printf '%s\n' "${PIXEL_RUN_ID}" >> "${FAKE_STATE_DIR}/${FAKE_LOG_PREFIX}-deploy-operation-ids.log"

action=""
component=""
while (( $# > 0 )); do
  case "$1" in
    --action)
      shift
      action="${1:-}"
      ;;
    --component)
      shift
      component="${1:-}"
      ;;
  esac
  shift || true
done

if [[ "${action}" == "redeploy_component" && "${component}" == "train_bot" ]]; then
  cat > "${FAKE_STATE_DIR}/remote-action-result.json" <<'EOF_JSON'
{"pixelRunId":"test-run-id","action":"redeploy_component","component":"train_bot","success":true,"message":"artifact success"}
EOF_JSON
fi

if [[ "${action}" == "redeploy_component" && "${component}" == "ticket_screen" &&
  "${FAKE_TICKET_REDEPLOY_STAYS_STALE:-0}" != "1" ]]; then
  printf 'fresh\n' > "${FAKE_STATE_DIR}/${FAKE_LOG_PREFIX}-ticket-freshness-state"
fi

printf 'Action result source: %s\n' "${FAKE_DEPLOY_RESULT_SOURCE:-artifact}"
EOF_DEPLOY
chmod +x "${ORCHESTRATOR_FIXTURE}/scripts/android/deploy_orchestrator_apk.sh"

cat > "${ORCHESTRATOR_FIXTURE}/scripts/android/runtime_asset_freshness.sh" <<'EOF_FRESHNESS'
#!/usr/bin/env bash
set -euo pipefail

scope=""
while (( $# > 0 )); do
  case "$1" in
    --scope)
      shift
      scope="${1:-}"
      ;;
  esac
  shift || true
done

printf '%s\n' "${scope}" >> "${FAKE_STATE_DIR}/${FAKE_LOG_PREFIX}-freshness-invocations.log"
if [[ "${scope}" != "ticket_screen" ]]; then
  printf 'FRESH scope=%s\n' "${scope}"
  exit 0
fi

state="${FAKE_TICKET_FRESHNESS_INITIAL:-fresh}"
state_file="${FAKE_STATE_DIR}/${FAKE_LOG_PREFIX}-ticket-freshness-state"
if [[ -f "${state_file}" ]]; then
  state="$(sed -n '1p' "${state_file}")"
fi
if [[ "${state}" == "stale" ]]; then
  printf 'MISMATCH ticket-root-keyboard\n'
  printf 'STALE scope=ticket_screen\n'
  exit 3
fi
printf 'FRESH scope=ticket_screen\n'
EOF_FRESHNESS
chmod +x "${ORCHESTRATOR_FIXTURE}/scripts/android/runtime_asset_freshness.sh"

cat > "${WORKSPACE_FIXTURE}/workloads/train-bot/scripts/pixel/redeploy_release.sh" <<EOF_TRAIN
#!/usr/bin/env bash
set -euo pipefail

mode=""
while (( \$# > 0 )); do
  case "\$1" in
    --package-only)
      mode="package"
      ;;
    --validate-only)
      mode="validate"
      ;;
  esac
  shift || true
done

case "\${mode}" in
  package)
    printf 'TRAIN_BOT_RELEASE_DIR=%s\n' "${RELEASE_DIR}"
    ;;
  validate)
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
EOF_TRAIN
chmod +x "${WORKSPACE_FIXTURE}/workloads/train-bot/scripts/pixel/redeploy_release.sh"

cat > "${WORKSPACE_FIXTURE}/workloads/site-notifications/scripts/pixel/redeploy_release.sh" <<'EOF_SITE'
#!/usr/bin/env bash
set -euo pipefail
exit 0
EOF_SITE
chmod +x "${WORKSPACE_FIXTURE}/workloads/site-notifications/scripts/pixel/redeploy_release.sh"

touch "${WORKSPACE_FIXTURE}/workloads/train-bot/scripts/pixel/release_check.sh"
touch "${WORKSPACE_FIXTURE}/workloads/site-notifications/scripts/pixel/release_check.sh"

cat > "${RELEASE_DIR}/release-manifest.json" <<'EOF_MANIFEST'
{"releaseId":"train_bot-20260309T105826Z-332599446cd3"}
EOF_MANIFEST
printf 'bundle' > "${RELEASE_DIR}/artifacts/train-bot-bundle.tar"

cat > "${BIN_DIR}/adb" <<'EOF_ADB'
#!/usr/bin/env bash
set -euo pipefail

state_dir="${FAKE_STATE_DIR:?}"
printf 'adb %s\n' "$*" >> "${state_dir}/transport-effects.log"

if [[ "${1:-}" == "-s" ]]; then
  shift 2
fi

cmd="${1:-}"
shift || true

case "${cmd}" in
  devices)
    printf 'List of devices attached\nfake-device\tdevice\n'
    ;;
  get-state)
    printf 'device\n'
    ;;
  pull)
    if [[ -n "${FAKE_REMOTE_TAR:-}" ]]; then
      cp "${FAKE_REMOTE_TAR}" "$2"
    fi
    ;;
  shell)
    shell_cmd="$*"
    if [[ "${shell_cmd}" == *"/orchestrator-action-results/"* ]]; then
      if [[ "${shell_cmd}" == *"test -f "* ]]; then
        [[ -f "${state_dir}/remote-action-result.json" ]]
      elif [[ "${shell_cmd}" == *"cat "* || "${shell_cmd}" == *'"cat"'* ]]; then
        cat "${state_dir}/remote-action-result.json"
      fi
    elif [[ "${shell_cmd}" == *"readlink /data/local/pixel-stack/apps/train-bot/current"* ]]; then
        printf '/data/local/pixel-stack/apps/train-bot/releases/train_bot-20260309T105826Z-332599446cd3\n'
    fi
    ;;
  *)
    ;;
esac
EOF_ADB
chmod +x "${BIN_DIR}/adb"

# A retired packager, publisher or workload must never be called by the phone
# entrypoint, even when every old prerequisite is present.
for retired_script in \
  orchestrator/scripts/android/package_runtime_bundle.sh \
  orchestrator/scripts/android/package_component_release.sh \
  orchestrator/scripts/android/package_dns_component_release.sh \
  workloads/train-bot/scripts/pixel/redeploy_release.sh \
  workloads/train-bot/scripts/pixel/release_check.sh \
  workloads/satiksme-bot/scripts/pixel/redeploy_release.sh \
  workloads/satiksme-bot/scripts/pixel/prepare_native_release.sh \
  workloads/satiksme-bot/scripts/pixel/release_check.sh \
  workloads/satiksme-bot/scripts/pixel/validate_prod_readiness.sh \
  workloads/satiksme-bot/scripts/pixel/publish_spacetime_schema.sh \
  workloads/site-notifications/scripts/pixel/redeploy_release.sh \
  workloads/site-notifications/scripts/pixel/release_check.sh \
  workloads/subscription-bot/scripts/pixel/redeploy_release.sh \
  workloads/subscription-bot/scripts/pixel/release_check.sh; do
  mkdir -p "$(dirname "${WORKSPACE_FIXTURE}/${retired_script}")"
  cat > "${WORKSPACE_FIXTURE}/${retired_script}" <<'EOF_RETIRED'
#!/usr/bin/env bash
printf '%s %s\n' "$0" "$*" >> "${FAKE_STATE_DIR}/retired-effects.log"
exit 73
EOF_RETIRED
  chmod +x "${WORKSPACE_FIXTURE}/${retired_script}"
done
for transport in ssh scp tailscale; do
  cat > "${BIN_DIR}/${transport}" <<'EOF_TRANSPORT'
#!/usr/bin/env bash
printf '%s %s\n' "$0" "$*" >> "${FAKE_STATE_DIR}/transport-effects.log"
exit 72
EOF_TRANSPORT
  chmod +x "${BIN_DIR}/${transport}"
done

# The wrapper uses a deployment-effect witness above. Direct admission runs the
# actual sibling script and stops at the owned build witness for admitted input.
DIRECT_DEPLOY="${ORCHESTRATOR_FIXTURE}/scripts/android/deploy_orchestrator_actual.sh"
cp "${REPO_ROOT}/scripts/android/deploy_orchestrator_apk.sh" "${DIRECT_DEPLOY}"
chmod +x "${DIRECT_DEPLOY}"

run_wrapper() {
  local log_prefix="$1"
  shift
  PATH="${BIN_DIR}:${PATH}" \
  FAKE_STATE_DIR="${STATE_DIR}" \
  FAKE_LOG_PREFIX="${log_prefix}" \
  FAKE_TICKET_FRESHNESS_INITIAL=stale \
  PIXEL_RUN_ID="test-run-id" \
  "${WORKSPACE_FIXTURE}/tools/pixel/redeploy.sh" \
  --device fake-device \
  --mode auto \
  "$@"
}

run_ticket_wrapper() {
  local log_prefix="$1"
  local scope="$2"
  shift 2
  PATH="${BIN_DIR}:${PATH}" \
  FAKE_STATE_DIR="${STATE_DIR}" \
  FAKE_LOG_PREFIX="${log_prefix}" \
  PIXEL_RUN_ID="test-run-id" \
  "${ORCHESTRATOR_FIXTURE}/scripts/android/pixel_redeploy.sh" \
  --device fake-device \
  --scope "${scope}" \
  --mode auto \
  "$@"
}

read_lines_into_array() {
  local path="$1"
  local target_name="$2"
  local line=""
  eval "${target_name}=()"
  while IFS= read -r line; do
    eval "${target_name}+=(\"\${line}\")"
  done < "${path}"
}

auto_log="${TMP_ROOT}/auto.log"
if ! run_wrapper auto >"${auto_log}" 2>&1; then
  echo "FAIL: pixel_redeploy.sh should succeed in the auto build/install fixture" >&2
  cat "${auto_log}" >&2
  exit 1
fi

read_lines_into_array "${STATE_DIR}/auto-deploy-invocations.log" auto_invocations
if [[ "${#auto_invocations[@]}" -lt 2 ]]; then
  echo "FAIL: expected multiple orchestrator deploy invocations in auto mode" >&2
  cat "${auto_log}" >&2
  exit 1
fi

if [[ "$(sort -u "${STATE_DIR}/auto-deploy-operation-ids.log" | wc -l | tr -d ' ')" != "${#auto_invocations[@]}" ]] ||
  ! grep -Eq '^test-run-id-[0-9]+-' "${STATE_DIR}/auto-deploy-operation-ids.log"; then
  echo "FAIL: nested deploy invocations must have unique operation ids derived from the wrapper run" >&2
  cat "${STATE_DIR}/auto-deploy-operation-ids.log" >&2
  exit 1
fi

if [[ "${auto_invocations[0]}" != *"--skip-build"* || "${auto_invocations[0]}" != *"--install-apk"* ]]; then
  echo "FAIL: first deploy invocation should install the freshly built APK without rebuilding it" >&2
  printf '%s\n' "${auto_invocations[@]}" >&2
  exit 1
fi

if [[ "${auto_invocations[1]}" != *"--skip-build"* ]]; then
  echo "FAIL: subsequent deploy invocation should reuse the freshly installed APK" >&2
  printf '%s\n' "${auto_invocations[@]}" >&2
  exit 1
fi

if [[ "$(grep -c '^build$' "${STATE_DIR}/apk-builds.log")" != "1" ]]; then
  echo "FAIL: auto mode should build the orchestrator APK exactly once" >&2
  cat "${STATE_DIR}/apk-builds.log" >&2
  exit 1
fi

rm -f "${STATE_DIR}/remote-action-result.json"

skip_log="${TMP_ROOT}/skip.log"
if ! run_wrapper skip --skip-build >"${skip_log}" 2>&1; then
  echo "FAIL: pixel_redeploy.sh should succeed in skip-build mode" >&2
  cat "${skip_log}" >&2
  exit 1
fi

read_lines_into_array "${STATE_DIR}/skip-deploy-invocations.log" skip_invocations
if [[ "${#skip_invocations[@]}" -lt 2 ]]; then
  echo "FAIL: expected multiple orchestrator deploy invocations in skip-build mode" >&2
  cat "${skip_log}" >&2
  exit 1
fi

for invocation in "${skip_invocations[@]}"; do
  if [[ "${invocation}" != *"--skip-build"* ]]; then
    echo "FAIL: skip-build mode should preserve --skip-build on every deploy invocation" >&2
    printf '%s\n' "${skip_invocations[@]}" >&2
    exit 1
  fi
done

mkdir -p "${ORCHESTRATOR_FIXTURE}/android-orchestrator/app/build/outputs/apk/debug"
touch "${ORCHESTRATOR_FIXTURE}/android-orchestrator/app/build/outputs/apk/debug/app-debug.apk"
rm -f "${STATE_DIR}/apk-builds.log" "${STATE_DIR}/remote-action-result.json"

fast_log="${TMP_ROOT}/fast.log"
if ! run_wrapper fast --profile fast >"${fast_log}" 2>&1; then
  echo "FAIL: pixel_redeploy.sh should succeed with a current APK in fast profile" >&2
  cat "${fast_log}" >&2
  exit 1
fi

if [[ -e "${STATE_DIR}/apk-builds.log" ]]; then
  echo "FAIL: fast profile should reuse a current APK instead of rebuilding it" >&2
  cat "${STATE_DIR}/apk-builds.log" >&2
  exit 1
fi

read_lines_into_array "${STATE_DIR}/fast-deploy-invocations.log" fast_invocations
if [[ "${#fast_invocations[@]}" -lt 2 ]]; then
  echo "FAIL: expected fast profile deploy invocations" >&2
  cat "${fast_log}" >&2
  exit 1
fi

for invocation in "${fast_invocations[@]}"; do
  if [[ "${invocation}" != *"--profile fast"* || "${invocation}" != *"--skip-build"* || "${invocation}" == *"--install-apk"* ]]; then
    echo "FAIL: fast profile should forward its profile and reuse the installed APK" >&2
    printf '%s\n' "${fast_invocations[@]}" >&2
    exit 1
  fi
done

rm -f "${STATE_DIR}/ticket-stale-deploy-invocations.log" \
  "${STATE_DIR}/ticket-stale-freshness-invocations.log" \
  "${STATE_DIR}/ticket-stale-ticket-freshness-state"
ticket_stale_log="${TMP_ROOT}/ticket-stale.log"
if ! FAKE_TICKET_FRESHNESS_INITIAL=stale \
  run_ticket_wrapper ticket-stale orchestrator >"${ticket_stale_log}" 2>&1; then
  echo "FAIL: orchestrator scope should synchronize stale Ticket runtime assets" >&2
  cat "${ticket_stale_log}" >&2
  exit 1
fi
read_lines_into_array "${STATE_DIR}/ticket-stale-deploy-invocations.log" ticket_stale_invocations
if [[ "${#ticket_stale_invocations[@]}" != "2" ]]; then
  echo "FAIL: stale Ticket runtime assets should cause one targeted redeploy and one health check" >&2
  printf '%s\n' "${ticket_stale_invocations[@]}" >&2
  exit 1
fi
if [[ "${ticket_stale_invocations[0]}" != *"--install-apk"* ||
  "${ticket_stale_invocations[0]}" != *"--action redeploy_component --component ticket_screen"* ||
  "${ticket_stale_invocations[0]}" == *"--component-release-dir"* ]]; then
  echo "FAIL: stale Ticket repair must install the APK and run a release-free ticket_screen redeploy" >&2
  printf '%s\n' "${ticket_stale_invocations[@]}" >&2
  exit 1
fi
if [[ "${ticket_stale_invocations[1]}" != *"--action health"* ]]; then
  echo "FAIL: Ticket runtime repair should be followed by the orchestrator health check" >&2
  printf '%s\n' "${ticket_stale_invocations[@]}" >&2
  exit 1
fi
if [[ "$(wc -l < "${STATE_DIR}/ticket-stale-freshness-invocations.log" | tr -d ' ')" != "2" ]]; then
  echo "FAIL: stale Ticket repair should run one pre-check and one successful post-check" >&2
  cat "${STATE_DIR}/ticket-stale-freshness-invocations.log" >&2
  exit 1
fi
python3 - "${WORKSPACE_FIXTURE}/output/pixel/redeploy/test-run-id/summary.json" <<'PY_TICKET_SUMMARY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    payload = json.load(handle)
assert payload["preflight"]["ticketRuntimeFreshness"] == "stale", payload
assert payload["finalState"]["ticketRuntimeFreshness"] == "fresh", payload
assert payload["validations"]["ticket_runtime_assets"] == "synced", payload
assert "redeploy_component_ticket_screen" in payload["actionsExecuted"], payload
PY_TICKET_SUMMARY

rm -f "${STATE_DIR}/ticket-fresh-deploy-invocations.log" \
  "${STATE_DIR}/ticket-fresh-freshness-invocations.log" \
  "${STATE_DIR}/ticket-fresh-ticket-freshness-state"
ticket_fresh_log="${TMP_ROOT}/ticket-fresh.log"
if ! FAKE_TICKET_FRESHNESS_INITIAL=fresh \
  run_ticket_wrapper ticket-fresh orchestrator >"${ticket_fresh_log}" 2>&1; then
  echo "FAIL: orchestrator scope should accept already-fresh Ticket runtime assets" >&2
  cat "${ticket_fresh_log}" >&2
  exit 1
fi
if rg -q -- '--component ticket_screen' "${STATE_DIR}/ticket-fresh-deploy-invocations.log"; then
  echo "FAIL: fresh Ticket runtime assets should not trigger an unnecessary Ticket redeploy" >&2
  cat "${STATE_DIR}/ticket-fresh-deploy-invocations.log" >&2
  exit 1
fi

rm -f "${STATE_DIR}/ticket-explicit-deploy-invocations.log" \
  "${STATE_DIR}/ticket-explicit-freshness-invocations.log" \
  "${STATE_DIR}/ticket-explicit-ticket-freshness-state"
ticket_explicit_log="${TMP_ROOT}/ticket-explicit.log"
if ! FAKE_TICKET_FRESHNESS_INITIAL=fresh \
  run_ticket_wrapper ticket-explicit ticket_screen >"${ticket_explicit_log}" 2>&1; then
  echo "FAIL: explicit ticket_screen scope should redeploy and validate" >&2
  cat "${ticket_explicit_log}" >&2
  exit 1
fi
if ! rg -q -- '--action redeploy_component --component ticket_screen' "${STATE_DIR}/ticket-explicit-deploy-invocations.log"; then
  echo "FAIL: explicit ticket_screen scope did not run the targeted redeploy" >&2
  cat "${STATE_DIR}/ticket-explicit-deploy-invocations.log" >&2
  exit 1
fi
read_lines_into_array "${STATE_DIR}/ticket-explicit-deploy-invocations.log" ticket_explicit_invocations
if [[ "${#ticket_explicit_invocations[@]}" != "1" ]]; then
  echo "FAIL: a mutating ticket_screen wrapper run should trust its embedded targeted readiness proof" >&2
  printf '%s\n' "${ticket_explicit_invocations[@]}" >&2
  exit 1
fi
if ! jq -e '.validations.ticket_screen_health == "embedded"' \
  "${WORKSPACE_FIXTURE}/output/pixel/redeploy/test-run-id/summary.json" >/dev/null 2>&1; then
  echo "FAIL: ticket_screen wrapper summary should record its embedded targeted health proof" >&2
  cat "${WORKSPACE_FIXTURE}/output/pixel/redeploy/test-run-id/summary.json" >&2
  exit 1
fi

rm -f "${STATE_DIR}/ticket-log-fallback-deploy-invocations.log" \
  "${STATE_DIR}/ticket-log-fallback-freshness-invocations.log" \
  "${STATE_DIR}/ticket-log-fallback-ticket-freshness-state"
ticket_log_fallback_log="${TMP_ROOT}/ticket-log-fallback.log"
if ! FAKE_DEPLOY_RESULT_SOURCE=log \
  FAKE_TICKET_FRESHNESS_INITIAL=fresh \
  run_ticket_wrapper ticket-log-fallback ticket_screen >"${ticket_log_fallback_log}" 2>&1; then
  echo "FAIL: ticket_screen log fallback should receive targeted health confirmation" >&2
  cat "${ticket_log_fallback_log}" >&2
  exit 1
fi
read_lines_into_array "${STATE_DIR}/ticket-log-fallback-deploy-invocations.log" ticket_log_fallback_invocations
if [[ "${#ticket_log_fallback_invocations[@]}" != "2" ]] ||
  [[ "${ticket_log_fallback_invocations[1]}" != *"--action health_component --component ticket_screen"* ]]; then
  echo "FAIL: a log-backed Ticket result must be followed by targeted health" >&2
  printf '%s\n' "${ticket_log_fallback_invocations[@]}" >&2
  exit 1
fi
if printf '%s\n' "${ticket_log_fallback_invocations[@]}" | rg -q -- '(^| )--action health($| )'; then
  echo "FAIL: Ticket log fallback used broad stack health" >&2
  printf '%s\n' "${ticket_log_fallback_invocations[@]}" >&2
  exit 1
fi
if ! jq -e '.validations.ticket_screen_health == "pass"' \
  "${WORKSPACE_FIXTURE}/output/pixel/redeploy/test-run-id/summary.json" >/dev/null 2>&1; then
  echo "FAIL: targeted Ticket fallback health was not recorded as passing" >&2
  cat "${WORKSPACE_FIXTURE}/output/pixel/redeploy/test-run-id/summary.json" >&2
  exit 1
fi

rm -f "${STATE_DIR}/ticket-validate-deploy-invocations.log" \
  "${STATE_DIR}/ticket-validate-freshness-invocations.log" \
  "${STATE_DIR}/ticket-validate-ticket-freshness-state"
ticket_validate_log="${TMP_ROOT}/ticket-validate.log"
if ! PATH="${BIN_DIR}:${PATH}" \
  FAKE_STATE_DIR="${STATE_DIR}" \
  FAKE_LOG_PREFIX="ticket-validate" \
  FAKE_TICKET_FRESHNESS_INITIAL=fresh \
  PIXEL_RUN_ID="ticket-validate-run" \
  "${ORCHESTRATOR_FIXTURE}/scripts/android/pixel_redeploy.sh" \
  --device fake-device \
  --scope ticket_screen \
  --mode validate-only >"${ticket_validate_log}" 2>&1; then
  echo "FAIL: ticket_screen validate-only should run targeted health" >&2
  cat "${ticket_validate_log}" >&2
  exit 1
fi
if ! grep -Fq -- '--action health_component --component ticket_screen' \
  "${STATE_DIR}/ticket-validate-deploy-invocations.log"; then
  echo "FAIL: ticket_screen validate-only did not use component-scoped health" >&2
  cat "${STATE_DIR}/ticket-validate-deploy-invocations.log" >&2
  exit 1
fi
if rg -q -- '(^| )--action health($| )' "${STATE_DIR}/ticket-validate-deploy-invocations.log"; then
  echo "FAIL: ticket_screen validate-only used broad stack health" >&2
  cat "${STATE_DIR}/ticket-validate-deploy-invocations.log" >&2
  exit 1
fi

rm -f "${STATE_DIR}/ticket-stuck-deploy-invocations.log" \
  "${STATE_DIR}/ticket-stuck-freshness-invocations.log" \
  "${STATE_DIR}/ticket-stuck-ticket-freshness-state"
ticket_stuck_log="${TMP_ROOT}/ticket-stuck.log"
if FAKE_TICKET_FRESHNESS_INITIAL=stale FAKE_TICKET_REDEPLOY_STAYS_STALE=1 \
  run_ticket_wrapper ticket-stuck orchestrator >"${ticket_stuck_log}" 2>&1; then
  echo "FAIL: orchestrator scope must fail when Ticket runtime assets stay stale" >&2
  cat "${ticket_stuck_log}" >&2
  exit 1
fi
if ! rg -q 'did not converge after redeploy' "${ticket_stuck_log}"; then
  echo "FAIL: stale-after-redeploy failure did not identify Ticket runtime convergence" >&2
  cat "${ticket_stuck_log}" >&2
  exit 1
fi

echo "PASS: pixel redeploy wrapper installs a fresh APK once and fast profile reuses a current APK"

PHONE_SCOPE_CASES=0
expect_phone_denied() {
  local label="$1"
  shift
  local owned="${TMP_ROOT}/deny-${label}"
  local rc=0
  mkdir -p "${owned}/state" "${owned}/tmp"
  env PATH="${BIN_DIR}:${PATH}" FAKE_STATE_DIR="${owned}/state" \
    FAKE_LOG_PREFIX="${label}" PIXEL_TRANSPORT=adb PIXEL_RUN_ID="deny-${label}" \
    TMPDIR="${owned}/tmp" PIXEL_TRANSPORT_CONTROL_DIR="${owned}/control" \
    PIXEL_SSH_KNOWN_HOSTS_FILE="${owned}/known/hosts" \
    "$@" >"${owned}/command.log" 2>&1 || rc=$?
  if [[ "${rc}" != 2 ]] || ! grep -Eq 'retired|Invalid phone' "${owned}/command.log"; then
    echo "FAIL: ${label} must refuse retired phone input with exit 2" >&2
    cat "${owned}/command.log" >&2
    exit 1
  fi
  # transport.sh has always prepared local SSH directories while being sourced.
  # Admission must prevent every consequential effect, including the reporter,
  # workspace cleanup, APK build, packager/publisher and transport witnesses.
  if [[ -n "$(find "${owned}/state" -type f -print -quit)" ]] ||
    [[ -e "${WORKSPACE_FIXTURE}/output/pixel/redeploy/deny-${label}" ]]; then
    echo "FAIL: ${label} reached an effect before phone-scope refusal" >&2
    find "${owned}/state" -type f -print >&2
    exit 1
  fi
  PHONE_SCOPE_CASES=$((PHONE_SCOPE_CASES + 1))
}

for retired in dns ddns remote train_bot satiksme_bot site_notifier subscription_bot; do
  expect_phone_denied "scope-${retired}" "${WORKSPACE_FIXTURE}/tools/pixel/redeploy.sh" --scope "${retired}"
  for action in redeploy_component start_component stop_component restart_component health_component; do
    expect_phone_denied "${action}-${retired}" "${DIRECT_DEPLOY}" --action "${action}" --component "${retired}"
  done
done
for variable in TRAIN_BOT_ENV_FILE SATIKSME_BOT_ENV_FILE SITE_NOTIFIER_ENV_FILE SUBSCRIPTION_BOT_ENV_FILE \
  DDNS_TOKEN_FILE ADMIN_PASSWORD_FILE ACME_TOKEN_FILE IPINFO_LITE_TOKEN_FILE PIXEL_RUNTIME_ROOTFS_TARBALL \
  PIXEL_RUNTIME_TRAIN_BOT_BUNDLE PIXEL_RUNTIME_SATIKSME_BOT_BUNDLE PIXEL_RUNTIME_SITE_NOTIFIER_BUNDLE PIXEL_RUNTIME_SUBSCRIPTION_BOT_BUNDLE; do
  expect_phone_denied "wrapper-${variable}" env "${variable}=${TMP_ROOT}/retired-input" "${WORKSPACE_FIXTURE}/tools/pixel/redeploy.sh"
  expect_phone_denied "direct-${variable}" env "${variable}=${TMP_ROOT}/retired-input" "${DIRECT_DEPLOY}"
done
for flag in ddns-token-file admin-password-file ipinfo-lite-token-file acme-token-file train-bot-env-file satiksme-bot-env-file site-notifier-env-file subscription-bot-env-file; do
  expect_phone_denied "flag-${flag}" "${DIRECT_DEPLOY}" "--${flag}" "${TMP_ROOT}/retired-input"
done
expect_phone_denied rootfs-flag "${WORKSPACE_FIXTURE}/tools/pixel/redeploy.sh" --rootfs-tarball "${TMP_ROOT}/rootfs.tar"
expect_phone_denied destructive "${WORKSPACE_FIXTURE}/tools/pixel/redeploy.sh" --destructive-e2e
expect_phone_denied ddns-action "${DIRECT_DEPLOY}" --action sync_ddns
expect_phone_denied bootstrap-staged-untrusted "${DIRECT_DEPLOY}" --action bootstrap

for module in dns ddns remote train_bot satiksme_bot site_notifier subscription_bot; do
  config="${TMP_ROOT}/config-${module}.json"
  printf '{"modules":{"%s":{"enabled":true}},"ddns":{"enabled":false}}\n' "${module}" > "${config}"
  expect_phone_denied "wrapper-config-${module}" env "ORCHESTRATOR_CONFIG_FILE=${config}" "${WORKSPACE_FIXTURE}/tools/pixel/redeploy.sh"
  expect_phone_denied "direct-config-${module}" "${DIRECT_DEPLOY}" --config-file "${config}"
done
printf '{"modules":{},"ddns":{"enabled":true}}\n' > "${TMP_ROOT}/config-ddns-active.json"
expect_phone_denied wrapper-config-ddns-active env "ORCHESTRATOR_CONFIG_FILE=${TMP_ROOT}/config-ddns-active.json" "${WORKSPACE_FIXTURE}/tools/pixel/redeploy.sh"
expect_phone_denied direct-config-ddns-active "${DIRECT_DEPLOY}" --config-file "${TMP_ROOT}/config-ddns-active.json"
printf 'malformed private value\n' > "${TMP_ROOT}/config-invalid.json"
expect_phone_denied wrapper-invalid-config env "ORCHESTRATOR_CONFIG_FILE=${TMP_ROOT}/config-invalid.json" "${WORKSPACE_FIXTURE}/tools/pixel/redeploy.sh"
if grep -q 'malformed private value' "${TMP_ROOT}/deny-wrapper-invalid-config/command.log"; then
  echo "FAIL: invalid config refusal leaked its contents" >&2
  exit 1
fi
# Use the existing legacy template itself, without exposing its contents.
expect_phone_denied wrapper-legacy-template env "ORCHESTRATOR_CONFIG_FILE=${REPO_ROOT}/templates/orchestrator/orchestrator-config-v1.jolkins-production.json" "${WORKSPACE_FIXTURE}/tools/pixel/redeploy.sh"
expect_phone_denied direct-legacy-template "${DIRECT_DEPLOY}" --config-file "${REPO_ROOT}/templates/orchestrator/orchestrator-config-v1.jolkins-production.json"

mkdir -p "${TMP_ROOT}/mirror/data/local/pixel-stack/conf"
cp "${TMP_ROOT}/config-train_bot.json" "${TMP_ROOT}/mirror/data/local/pixel-stack/conf/orchestrator-config-v1.json"
for action in mirror-push deploy-config; do
  expect_phone_denied "${action}-retired-config" env "PIXEL_HOST_MIRROR_ROOT=${TMP_ROOT}/mirror" "${WORKSPACE_FIXTURE}/tools/pixel/redeploy.sh" "${action}"
done

# Genuine packager output uses the same artifact records consumed by the
# runtime installer. Package only owned synthetic bytes; no native build runs.
mkdir -p "${TMP_ROOT}/dropbear"
printf '#!/bin/sh\nexit 0\n' > "${TMP_ROOT}/dropbear/dropbearmulti"
chmod +x "${TMP_ROOT}/dropbear/dropbearmulti"
printf 'owned synthetic access artifact\n' > "${TMP_ROOT}/tailscale-bundle.tar"
bash "${REPO_ROOT}/scripts/android/package_runtime_bundle.sh" --platform-only \
  --dropbear-artifact-dir "${TMP_ROOT}/dropbear" --tailscale-bundle "${TMP_ROOT}/tailscale-bundle.tar" \
  --manifest-version scope-fixture --out-dir "${TMP_ROOT}/access-runtime" >"${TMP_ROOT}/runtime-package.log" 2>&1
for component in ssh vpn dns train_bot satiksme_bot site_notifier subscription_bot; do
  bash "${REPO_ROOT}/scripts/android/package_component_release.sh" --component "${component}" \
    --artifact "${TMP_ROOT}/tailscale-bundle.tar" --release-id scope-fixture \
    --out-dir "${TMP_ROOT}/release-${component}" >"${TMP_ROOT}/package-${component}.log" 2>&1
done

expect_direct_admitted() {
  local label="$1"
  shift
  local owned="${TMP_ROOT}/admit-${label}"
  local rc=0
  mkdir -p "${owned}/state" "${owned}/tmp"
  env PATH="${BIN_DIR}:${PATH}" FAKE_STATE_DIR="${owned}/state" FAKE_LOG_PREFIX="${label}" \
    FAKE_BUILD_EXIT=74 PIXEL_TRANSPORT=adb PIXEL_RUN_ID="admit-${label}" TMPDIR="${owned}/tmp" \
    PIXEL_TRANSPORT_CONTROL_DIR="${owned}/control" PIXEL_SSH_KNOWN_HOSTS_FILE="${owned}/known/hosts" \
    "${DIRECT_DEPLOY}" --profile standard "$@" >"${owned}/command.log" 2>&1 || rc=$?
  if [[ "${rc}" != 74 ]] || [[ "$(cat "${owned}/state/apk-builds.log" 2>/dev/null)" != build ]] ||
    grep -Eq ' install |am start' "${owned}/state/transport-effects.log" 2>/dev/null; then
    echo "FAIL: ${label} did not admit current phone input to the owned build boundary without installing it" >&2
    cat "${owned}/command.log" >&2
    exit 1
  fi
  PHONE_SCOPE_CASES=$((PHONE_SCOPE_CASES + 1))
}
expect_direct_admitted runtime-access --runtime-bundle-dir "${TMP_ROOT}/access-runtime"
for component in ssh vpn; do
  expect_direct_admitted "release-${component}" --action redeploy_component --component "${component}" --component-release-dir "${TMP_ROOT}/release-${component}"
done
expect_direct_admitted ticket --action redeploy_component --component ticket_screen
expect_direct_admitted ticket-enable --action redeploy_component --component ticket_screen --enable-ticket-service
expect_direct_admitted config-current --action health --config-file "${ORCHESTRATOR_FIXTURE}/configs/orchestrator-config-v1.production.json"
for component in dns train_bot satiksme_bot site_notifier subscription_bot; do
  expect_phone_denied "release-${component}" "${DIRECT_DEPLOY}" --component-release-dir "${TMP_ROOT}/release-${component}"
done
expect_phone_denied release-owner-mismatch "${DIRECT_DEPLOY}" --action redeploy_component --component ssh --component-release-dir "${TMP_ROOT}/release-vpn"
for artifact in adguardhome-rootfs dns-runtime-assets train-bot-bundle satiksme-bot-bundle site-notifier-bundle subscription-bot-bundle; do
  bundle="${TMP_ROOT}/runtime-${artifact}"
  release="${TMP_ROOT}/relabeled-${artifact}"
  mkdir -p "${bundle}" "${release}"
  python3 - "${TMP_ROOT}/access-runtime/runtime-manifest.json" "${bundle}/runtime-manifest.json" \
    "${TMP_ROOT}/release-ssh/release-manifest.json" "${release}/release-manifest.json" "${artifact}" <<'PY_RETIRED_MANIFEST'
import json, sys
for source, destination in ((sys.argv[1], sys.argv[2]), (sys.argv[3], sys.argv[4])):
    with open(source, encoding="utf-8") as handle:
        manifest = json.load(handle)
    manifest["artifacts"][0]["id"] = sys.argv[5]
    with open(destination, "w", encoding="utf-8") as handle:
        json.dump(manifest, handle)
PY_RETIRED_MANIFEST
  expect_phone_denied "runtime-${artifact}" "${DIRECT_DEPLOY}" --runtime-bundle-dir "${bundle}"
  expect_phone_denied "relabeled-${artifact}" "${DIRECT_DEPLOY}" --action redeploy_component --component ssh --component-release-dir "${release}"
done

for scope in full platform; do
  for profile in standard fast full; do
    label="alias-${scope}-${profile}"
    if ! run_wrapper "${label}" --scope "${scope}" --profile "${profile}" >"${TMP_ROOT}/${label}.log" 2>&1; then
      echo "FAIL: ${scope}/${profile} must complete current Ticket/orchestrator deployment" >&2
      cat "${TMP_ROOT}/${label}.log" >&2
      exit 1
    fi
    python3 - "${WORKSPACE_FIXTURE}/output/pixel/redeploy/test-run-id/summary.json" <<'PY_CURRENT_SCOPE'
import json, sys
with open(sys.argv[1], encoding="utf-8") as source:
    result = json.load(source)
assert result["scope"] == "orchestrator", result
assert result["status"] == "success", result
assert result["finalState"]["ticketRuntimeFreshness"] == "fresh", result
assert all("train_bot" not in action and "satiksme_bot" not in action and "site_notifier" not in action and "subscription_bot" not in action and "dns" not in action for action in result["actionsExecuted"]), result
PY_CURRENT_SCOPE
    PHONE_SCOPE_CASES=$((PHONE_SCOPE_CASES + 1))
  done
done
if [[ -e "${STATE_DIR}/retired-effects.log" ]]; then
  echo "FAIL: a current/default phone deployment invoked retired packaging, publication or workload effects" >&2
  cat "${STATE_DIR}/retired-effects.log" >&2
  exit 1
fi

# Mirror diff/transport are existing external owners. Supply their ordinary
# archive and changed-path receipts; the actual entrypoint owns admission and
# choosing which components to restart.
cat > "${WORKSPACE_FIXTURE}/tools/pixel/host_mirror.py" <<'PY_MIRROR_WITNESS'
import os, pathlib, sys
root = pathlib.Path(os.environ["FAKE_STATE_DIR"])
with (root / "mirror-effects.log").open("a") as output:
    output.write(sys.argv[1] + "\n")
if sys.argv[1] == "push":
    destination = sys.argv[sys.argv.index("--changed-paths-file") + 1]
    pathlib.Path(destination).write_text(os.environ["FAKE_CHANGED_PATHS"])
PY_MIRROR_WITNESS
mkdir -p "${TMP_ROOT}/remote/data/local/pixel-stack/conf"
cp "${ORCHESTRATOR_FIXTURE}/configs/orchestrator-config-v1.production.json" "${TMP_ROOT}/remote/data/local/pixel-stack/conf/orchestrator-config-v1.json"
tar -cf "${TMP_ROOT}/remote.tar" -C "${TMP_ROOT}/remote" data
cp "${ORCHESTRATOR_FIXTURE}/configs/orchestrator-config-v1.production.json" "${TMP_ROOT}/mirror/data/local/pixel-stack/conf/orchestrator-config-v1.json"
changed_paths=$'data/local/pixel-stack/conf/apps/ticket-screen.env\ndata/local/pixel-stack/conf/ssh/authorized_keys\ndata/local/pixel-stack/conf/vpn/tailscale-authkey\ndata/local/pixel-stack/conf/apps/train-bot.env\ndata/local/pixel-stack/conf/ddns/cloudflare-token\n'
for action in mirror-pull mirror-audit mirror-push deploy-config; do
  label="mirror-${action}"
  env PATH="${BIN_DIR}:${PATH}" FAKE_STATE_DIR="${STATE_DIR}" FAKE_LOG_PREFIX="${label}" \
    FAKE_REMOTE_TAR="${TMP_ROOT}/remote.tar" FAKE_CHANGED_PATHS="${changed_paths}" \
    PIXEL_TRANSPORT=adb PIXEL_RUN_ID="${label}" PIXEL_HOST_MIRROR_ROOT="${TMP_ROOT}/mirror" \
    "${WORKSPACE_FIXTURE}/tools/pixel/redeploy.sh" "${action}" --device fake-device >"${TMP_ROOT}/${label}.log" 2>&1
  if [[ "${action}" == deploy-config ]]; then
    python3 - "${STATE_DIR}/${label}-deploy-invocations.log" <<'PY_MIRROR_ACTIONS'
import pathlib, shlex, sys
calls = [shlex.split(line) for line in pathlib.Path(sys.argv[1]).read_text().splitlines()]
assert len(calls) == 3, calls
assert [call[call.index("--action") + 1] for call in calls] == ["restart_component"] * 3, calls
assert [call[call.index("--component") + 1] for call in calls] == ["ticket_screen", "ssh", "vpn"], calls
PY_MIRROR_ACTIONS
  elif [[ -e "${STATE_DIR}/${label}-deploy-invocations.log" ]]; then
    echo "FAIL: ${action} unexpectedly restarted a phone component" >&2
    exit 1
  fi
  PHONE_SCOPE_CASES=$((PHONE_SCOPE_CASES + 1))
done
echo "PASS: ${PHONE_SCOPE_CASES} actual phone entrypoint admission cases; default/full/platform complete only Ticket/orchestrator"

# Exercise the actual root-shell dispatch assembly in an ordinary owned shell.
# The frozen caller demonstrates the old extra effect; the current caller must
# deliver the entire hostile-looking run ID as one literal Android argument.
git -C "${WORKSPACE_ROOT}" show 2e7e783:orchestrator/scripts/android/deploy_orchestrator_apk.sh > "${TMP_ROOT}/dispatch-former.sh"
python3 - "${TMP_ROOT}/dispatch-former.sh" "${REPO_ROOT}/scripts/android/deploy_orchestrator_apk.sh" "${TMP_ROOT}" <<'PY_DISPATCH'
import pathlib, sys
for label, source in (("former", sys.argv[1]), ("current", sys.argv[2])):
    lines = pathlib.Path(source).read_text().splitlines(keepends=True)
    start = lines.index("dispatch_orchestrator_action() {\n")
    end = next(i for i in range(start + 1, len(lines)) if lines[i] == "}\n")
    pathlib.Path(sys.argv[3], f"dispatch-{label}-function.sh").write_text("".join(lines[start:end+1]))
PY_DISPATCH
cat > "${BIN_DIR}/am" <<'EOF_AM'
#!/usr/bin/env bash
python3 - "${FAKE_AM_ARGS}" "$@" <<'PY_AM'
import json, sys
with open(sys.argv[1], "w", encoding="utf-8") as output:
    json.dump(sys.argv[2:], output)
PY_AM
printf 'Starting service: owned witness\n'
EOF_AM
chmod +x "${BIN_DIR}/am"
for label in former current; do
  owned="${TMP_ROOT}/dispatch-${label}"
  mkdir -p "${owned}"
  id="scope; printf owned > '${owned}/extra-effect'; # quote' dollar\$(printf ignored)"
  env PATH="${BIN_DIR}:${PATH}" FAKE_AM_ARGS="${owned}/argv.json" \
    PIXEL_RUN_ID="${id}" PIXEL_TRANSPORT_CONTROL_DIR="${owned}/control" \
    PIXEL_SSH_KNOWN_HOSTS_FILE="${owned}/known/hosts" TMPDIR="${owned}" \
    bash -c '
set -euo pipefail
source "$1"
source "$2"
pixel_transport_root_shell() { /bin/sh -c "$1"; }
fast_ticket_redeploy_enabled() { return 1; }
ACTION=health COMPONENT= ENABLE_TICKET_SERVICE=0 DRY_RUN=0
SUPERVISOR=lv.jolkins.pixelorchestrator/.app.SupervisorService
dispatch_orchestrator_action
' -- "${WORKSPACE_ROOT}/tools/pixel/transport.sh" "${TMP_ROOT}/dispatch-${label}-function.sh" >"${owned}/command.log" 2>&1
  if [[ "${label}" == former ]]; then
    [[ "$(cat "${owned}/extra-effect")" == owned ]] || { echo "FAIL: frozen run-ID dispatch did not reproduce the extra owned effect" >&2; exit 1; }
  else
    [[ ! -e "${owned}/extra-effect" ]] || { echo "FAIL: current run-ID dispatch still executed an extra command" >&2; exit 1; }
    python3 - "${owned}/argv.json" "${id}" <<'PY_LITERAL_ID'
import json, sys
with open(sys.argv[1], encoding="utf-8") as source:
    args = json.load(source)
index = args.index("pixel_run_id")
assert args[index + 1] == sys.argv[2], args
assert index + 2 == len(args), args
PY_LITERAL_ID
  fi
done
echo "PASS: frozen run-ID extra effect reproduced; current Android dispatch preserves the literal argument"

# DNS is retired on the target Pixel. The remaining fixture below documents the
# legacy DNS redeploy path but is intentionally not executed by the active suite.
echo "PASS: retired DNS redeploy fixture skipped"
exit 0

DNS_WORKSPACE_FIXTURE="${TMP_ROOT}/dns-workspace"
DNS_ORCHESTRATOR_FIXTURE="${DNS_WORKSPACE_FIXTURE}/orchestrator"
DNS_STATE_DIR="${TMP_ROOT}/dns-state"
DNS_BIN_DIR="${TMP_ROOT}/dns-bin"
DNS_REMOTE_ROOT="${DNS_STATE_DIR}/remote"
DNS_ROOTFS_TARBALL="${DNS_STATE_DIR}/adguardhome-rootfs-arm64.tar"
DNS_RUNTIME_BUNDLE_DIR="${DNS_WORKSPACE_FIXTURE}/.artifacts/runtime-local/pixel-redeploy-dns-test"
DNS_RELEASE_DIR="${DNS_ORCHESTRATOR_FIXTURE}/.artifacts/component-releases/dns-dns-test"
DNS_EXPECTED_START="${DNS_ORCHESTRATOR_FIXTURE}/android-orchestrator/app/src/main/assets/runtime/templates/rooted/adguardhome-start"

mkdir -p \
  "${DNS_ORCHESTRATOR_FIXTURE}/scripts/android" \
  "${DNS_ORCHESTRATOR_FIXTURE}/android-orchestrator/app/src/main/assets/runtime/templates/rooted" \
  "${DNS_ORCHESTRATOR_FIXTURE}/configs" \
  "${DNS_WORKSPACE_FIXTURE}/tools/pixel" \
  "${DNS_BIN_DIR}" \
  "${DNS_REMOTE_ROOT}/data/local/pixel-stack/conf/runtime/components/dns" \
  "${DNS_REMOTE_ROOT}/data/local/pixel-stack/conf/runtime" \
  "${DNS_REMOTE_ROOT}/data/local/pixel-stack/conf"

git -C "${DNS_WORKSPACE_FIXTURE}" init -q

cp "${SOURCE_SCRIPT}" "${DNS_ORCHESTRATOR_FIXTURE}/scripts/android/pixel_redeploy.sh"
chmod +x "${DNS_ORCHESTRATOR_FIXTURE}/scripts/android/pixel_redeploy.sh"
cp "${REPO_ROOT}/android-orchestrator/app/src/main/assets/runtime/templates/rooted/adguardhome-start" "${DNS_EXPECTED_START}"
cp "${RETENTION_HELPER}" "${DNS_WORKSPACE_FIXTURE}/tools/pixel/artifact_retention.sh"
cp "${CLEANUP_SCRIPT}" "${DNS_WORKSPACE_FIXTURE}/tools/pixel/cleanup_workspace.sh"

cat > "${DNS_WORKSPACE_FIXTURE}/tools/pixel/transport.sh" <<'EOF_DNS_TRANSPORT'
#!/usr/bin/env bash
set -euo pipefail

FAKE_REMOTE_ROOT="${FAKE_REMOTE_ROOT:?}"
FAKE_EXPECTED_ADGUARDHOME_START="${FAKE_EXPECTED_ADGUARDHOME_START:?}"
ADB_BIN="${ADB_BIN:-adb}"
PIXEL_TRANSPORT_PARSE_CONSUMED=0

pixel_transport_parse_arg() {
  case "${1:-}" in
    --transport)
      PIXEL_TRANSPORT="adb"
      PIXEL_TRANSPORT_PARSE_CONSUMED=2
      return 0
      ;;
    --device)
      ADB_SERIAL="${2:-}"
      PIXEL_TRANSPORT_PARSE_CONSUMED=2
      return 0
      ;;
    *)
      PIXEL_TRANSPORT_PARSE_CONSUMED=0
      return 1
      ;;
  esac
}

pixel_transport_require_device() {
  return 0
}

pixel_transport_selected() {
  printf 'adb\n'
}

pixel_transport_append_cli_args() {
  local ref_name="$1"
  eval "${ref_name}+=(\"--transport\" \"adb\" \"--device\" \"fake-device\")"
}

pixel_transport_adb_compat() {
  local cmd="${1:-}"
  shift || true
  case "${cmd}" in
    get-state)
      printf 'device\n'
      return 0
      ;;
    shell)
      local shell_cmd="$*"
      if [[ "${shell_cmd}" == *"--remote-healthcheck-debug"* ]]; then
        local debug_output="${FAKE_REMOTE_HEALTHCHECK_DEBUG_OUTPUT:-}"
        if [[ -n "${FAKE_REMOTE_HEALTHCHECK_DEBUG_FAIL_COUNT:-}" ]]; then
          local count_file="${FAKE_STATE_DIR}/dns-remote-healthcheck-debug-count"
          local count=0
          if [[ -f "${count_file}" ]]; then
            count="$(cat "${count_file}")"
          fi
          count=$((count + 1))
          printf '%s' "${count}" > "${count_file}"
          if (( count <= FAKE_REMOTE_HEALTHCHECK_DEBUG_FAIL_COUNT )); then
            debug_output="${FAKE_REMOTE_HEALTHCHECK_DEBUG_FAIL_OUTPUT:-${debug_output}}"
          fi
        fi
        if [[ -n "${debug_output}" ]]; then
          printf '%b' "${debug_output}"
          [[ "${debug_output}" == *$'\n' ]] || printf '\n'
        fi
        return "${FAKE_REMOTE_HEALTHCHECK_DEBUG_RC:-0}"
      fi
      if [[ "${shell_cmd}" == *"ss -ltn"* && "${shell_cmd}" == *"--remote-healthcheck"* ]]; then
        return "${FAKE_REMOTE_HEALTHCHECK_RC:-0}"
      fi
      return 0
      ;;
    *)
      return 0
      ;;
  esac
}

pixel_transport_remote_file_exists() {
  local remote_path="$1"
  [[ -f "${FAKE_REMOTE_ROOT}${remote_path}" ]]
}

pixel_transport_remote_sha256_file() {
  local remote_path="$1"
  if [[ "${remote_path}" == "/data/local/pixel-stack/chroots/adguardhome/usr/local/bin/adguardhome-start" ]]; then
    sha256sum "${FAKE_EXPECTED_ADGUARDHOME_START}" | awk '{print $1}'
    return 0
  fi
  if [[ -f "${FAKE_REMOTE_ROOT}${remote_path}" ]]; then
    sha256sum "${FAKE_REMOTE_ROOT}${remote_path}" | awk '{print $1}'
  else
    printf 'MISSING\n'
  fi
}

pixel_transport_remote_cat() {
  local remote_path="$1"
  cat "${FAKE_REMOTE_ROOT}${remote_path}"
}

pixel_transport_pull() {
  local remote_path="$1"
  local local_path="$2"
  cp "${FAKE_REMOTE_ROOT}${remote_path}" "${local_path}"
}
EOF_DNS_TRANSPORT
chmod +x "${DNS_WORKSPACE_FIXTURE}/tools/pixel/transport.sh"

cat > "${DNS_ORCHESTRATOR_FIXTURE}/scripts/android/build_orchestrator_apk.sh" <<'EOF_DNS_BUILD'
#!/usr/bin/env bash
set -euo pipefail
exit 0
EOF_DNS_BUILD
chmod +x "${DNS_ORCHESTRATOR_FIXTURE}/scripts/android/build_orchestrator_apk.sh"

cat > "${DNS_ORCHESTRATOR_FIXTURE}/scripts/android/package_runtime_bundle.sh" <<'EOF_DNS_RUNTIME'
#!/usr/bin/env bash
set -euo pipefail

out_dir=""
while (( $# > 0 )); do
  case "$1" in
    --out-dir)
      shift
      out_dir="${1:-}"
      ;;
  esac
  shift || true
done

mkdir -p "${out_dir}"
cat > "${out_dir}/runtime-manifest.json" <<'EOF_JSON'
{
  "artifacts": [
    {"id": "dropbear-bundle", "sha256": "dropbear-match"},
    {"id": "tailscale-bundle", "sha256": "tailscale-match"},
    {"id": "adguardhome-rootfs", "sha256": "rootfs-match"},
    {"id": "dns-runtime-assets", "sha256": "dns-assets-match"}
  ]
}
EOF_JSON
EOF_DNS_RUNTIME
chmod +x "${DNS_ORCHESTRATOR_FIXTURE}/scripts/android/package_runtime_bundle.sh"

cat > "${DNS_ORCHESTRATOR_FIXTURE}/scripts/android/package_dns_component_release.sh" <<'EOF_DNS_RELEASE'
#!/usr/bin/env bash
set -euo pipefail

out_dir=""
while (( $# > 0 )); do
  case "$1" in
    --out-dir)
      shift
      out_dir="${1:-}"
      ;;
  esac
  shift || true
done

mkdir -p "${out_dir}"
cat > "${out_dir}/release-manifest.json" <<'EOF_JSON'
{
  "artifacts": [
    {"id": "adguardhome-rootfs", "sha256": "rootfs-match"},
    {"id": "dns-runtime-assets", "sha256": "dns-assets-match"}
  ]
}
EOF_JSON
EOF_DNS_RELEASE
chmod +x "${DNS_ORCHESTRATOR_FIXTURE}/scripts/android/package_dns_component_release.sh"

cat > "${DNS_ORCHESTRATOR_FIXTURE}/scripts/android/runtime_asset_freshness.sh" <<'EOF_DNS_FRESH'
#!/usr/bin/env bash
set -euo pipefail
printf 'FRESH scope=rooted checked=16 transport=adb\n'
exit 0
EOF_DNS_FRESH
chmod +x "${DNS_ORCHESTRATOR_FIXTURE}/scripts/android/runtime_asset_freshness.sh"

cat > "${DNS_ORCHESTRATOR_FIXTURE}/scripts/android/deploy_orchestrator_apk.sh" <<'EOF_DNS_DEPLOY'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >> "${FAKE_STATE_DIR}/dns-deploy-invocations.log"

action=""
component=""
while (( $# > 0 )); do
  case "$1" in
    --action)
      shift
      action="${1:-}"
      ;;
    --component)
      shift
      component="${1:-}"
      ;;
  esac
  shift || true
done

printf 'Action result source: artifact\n'

if [[ "${action}" == "health" ]]; then
  exit 1
fi

if [[ "${action}" == "health_component" && "${component}" == "dns" ]]; then
  exit 0
fi

if [[ "${action}" == "health_component" && "${component}" == "remote" ]]; then
  if [[ "${FAKE_REMOTE_HEALTH_FAIL_ONCE:-0}" == "1" ]]; then
    remote_health_count_file="${FAKE_STATE_DIR}/dns-remote-health-count"
    remote_health_count=0
    if [[ -f "${remote_health_count_file}" ]]; then
      remote_health_count="$(cat "${remote_health_count_file}")"
    fi
    remote_health_count=$((remote_health_count + 1))
    printf '%s\n' "${remote_health_count}" > "${remote_health_count_file}"
    if (( remote_health_count == 1 )); then
      exit 1
    fi
  fi
  exit 0
fi

if [[ "${action}" == "restart_component" && "${component}" == "remote" ]]; then
  printf 'Action restart_component reported SUCCESS\n'
  exit 0
fi

exit 0
EOF_DNS_DEPLOY
chmod +x "${DNS_ORCHESTRATOR_FIXTURE}/scripts/android/deploy_orchestrator_apk.sh"

cat > "${DNS_ORCHESTRATOR_FIXTURE}/configs/orchestrator-config-v1.production.json" <<'EOF_DNS_CONFIG'
{
  "remote": {
    "hostname": "service.example.invalid",
    "dohPathToken": "tok"
  }
}
EOF_DNS_CONFIG

cp "${DNS_ORCHESTRATOR_FIXTURE}/configs/orchestrator-config-v1.production.json" "${DNS_REMOTE_ROOT}/data/local/pixel-stack/conf/orchestrator-config-v1.json"

cat > "${DNS_REMOTE_ROOT}/data/local/pixel-stack/conf/runtime/runtime-manifest.json" <<'EOF_DNS_REMOTE_RUNTIME'
{
  "artifacts": [
    {"id": "dropbear-bundle", "sha256": "dropbear-match"},
    {"id": "tailscale-bundle", "sha256": "tailscale-match"},
    {"id": "adguardhome-rootfs", "sha256": "rootfs-match"},
    {"id": "dns-runtime-assets", "sha256": "dns-assets-match"}
  ]
}
EOF_DNS_REMOTE_RUNTIME

cat > "${DNS_REMOTE_ROOT}/data/local/pixel-stack/conf/runtime/components/dns/release-manifest.json" <<'EOF_DNS_REMOTE_RELEASE'
{
  "artifacts": [
    {"id": "adguardhome-rootfs", "sha256": "rootfs-match"},
    {"id": "dns-runtime-assets", "sha256": "dns-assets-match"}
  ]
}
EOF_DNS_REMOTE_RELEASE

printf 'rootfs' > "${DNS_ROOTFS_TARBALL}"

cat > "${DNS_BIN_DIR}/curl" <<'EOF_DNS_CURL'
#!/usr/bin/env bash
set -euo pipefail

mode="${FAKE_CURL_MODE:-dns-ok}"
url="${*: -1}"
case "${mode}" in
  all-000)
    printf '000'
    ;;
  dns-ok)
    case "${url}" in
      *"/admin/"*)
        printf '401'
        ;;
      *"/tok/dns-query"*)
        printf '400'
        ;;
      *"/dns-query"*)
        printf '404'
        ;;
      *)
        printf '200'
        ;;
    esac
    ;;
  *)
    echo "unsupported FAKE_CURL_MODE=${mode}" >&2
    exit 1
    ;;
esac
EOF_DNS_CURL
chmod +x "${DNS_BIN_DIR}/curl"

dns_log="${TMP_ROOT}/dns-validate.log"
if ! PATH="${DNS_BIN_DIR}:${PATH}" \
  FAKE_STATE_DIR="${DNS_STATE_DIR}" \
  FAKE_REMOTE_ROOT="${DNS_REMOTE_ROOT}" \
  FAKE_EXPECTED_ADGUARDHOME_START="${DNS_EXPECTED_START}" \
  PIXEL_RUN_ID="dns-test-run" \
  "${DNS_ORCHESTRATOR_FIXTURE}/scripts/android/pixel_redeploy.sh" \
  --device fake-device \
  --scope dns \
  --mode validate-only \
  --rootfs-tarball "${DNS_ROOTFS_TARBALL}" >"${dns_log}" 2>&1; then
  echo "FAIL: dns validate-only scope should succeed when DNS health is good even if global health is bad" >&2
  cat "${dns_log}" >&2
  exit 1
fi

DNS_REPORT_DIR="${DNS_WORKSPACE_FIXTURE}/output/pixel/redeploy/dns-test-run"
if [[ ! -f "${DNS_REPORT_DIR}/summary.json" ]]; then
  echo "FAIL: dns validate-only fixture should emit a summary.json report" >&2
  cat "${dns_log}" >&2
  exit 1
fi

if ! jq -e '.status == "success"' "${DNS_REPORT_DIR}/summary.json" >/dev/null 2>&1; then
  echo "FAIL: dns validate-only summary should report success" >&2
  cat "${DNS_REPORT_DIR}/summary.json" >&2
  exit 1
fi

if ! jq -e '.validations.dns_health == "pass"' "${DNS_REPORT_DIR}/summary.json" >/dev/null 2>&1; then
  echo "FAIL: dns validate-only summary should record dns_health=pass" >&2
  cat "${DNS_REPORT_DIR}/summary.json" >&2
  exit 1
fi

if ! jq -e '.validations.dns_contract == "pass"' "${DNS_REPORT_DIR}/summary.json" >/dev/null 2>&1; then
  echo "FAIL: dns validate-only summary should record dns_contract=pass" >&2
  cat "${DNS_REPORT_DIR}/summary.json" >&2
  exit 1
fi

for jq_assert in \
  '.runtimeBundleDir == null' \
  '.decisions.dnsReleaseNeeded == false' \
  '.decisions.rootedStale == false' \
  '.decisions.repairAction == "none"' \
  '.finalState.rootedFreshness == "fresh"' \
  '.finalState.liveDnsRuntimeConverged == true'
do
  if ! jq -e "${jq_assert}" "${DNS_REPORT_DIR}/summary.json" >/dev/null 2>&1; then
    echo "FAIL: dns validate-only summary missing expected success state (${jq_assert})" >&2
    cat "${DNS_REPORT_DIR}/summary.json" >&2
    exit 1
  fi
done

if ! jq -e '.actionsExecuted == ["package_dns_release"]' "${DNS_REPORT_DIR}/summary.json" >/dev/null 2>&1; then
  echo "FAIL: dns validate-only clean state should only package the dns release surface" >&2
  cat "${DNS_REPORT_DIR}/summary.json" >&2
  exit 1
fi

if ! grep -Fq -- '--action health_component --component dns' "${DNS_STATE_DIR}/dns-deploy-invocations.log"; then
  echo "FAIL: dns validate-only fixture should call component-scoped dns health" >&2
  cat "${DNS_STATE_DIR}/dns-deploy-invocations.log" >&2
  exit 1
fi

if rg -q -- '(^| )--action health($| )' "${DNS_STATE_DIR}/dns-deploy-invocations.log"; then
  echo "FAIL: dns validate-only fixture should not call the broad orchestrator health action" >&2
  cat "${DNS_STATE_DIR}/dns-deploy-invocations.log" >&2
  exit 1
fi

echo "PASS: dns validate-only scope succeeds on DNS-owned health even when global health is unrelatedly bad"

dns_fallback_log="${TMP_ROOT}/dns-fallback-validate.log"
if ! PATH="${DNS_BIN_DIR}:${PATH}" \
  FAKE_STATE_DIR="${DNS_STATE_DIR}" \
  FAKE_REMOTE_ROOT="${DNS_REMOTE_ROOT}" \
  FAKE_EXPECTED_ADGUARDHOME_START="${DNS_EXPECTED_START}" \
  FAKE_CURL_MODE="all-000" \
  FAKE_REMOTE_HEALTHCHECK_DEBUG_OUTPUT=$'remote_admin_code=302\ndoh_bare_code=404\ndoh_tokenized_code=400\nremote_healthcheck=ok\n' \
  PIXEL_RUN_ID="dns-fallback-run" \
  "${DNS_ORCHESTRATOR_FIXTURE}/scripts/android/pixel_redeploy.sh" \
  --device fake-device \
  --scope dns \
  --mode validate-only \
  --rootfs-tarball "${DNS_ROOTFS_TARBALL}" >"${dns_fallback_log}" 2>&1; then
  echo "FAIL: dns validate-only should fall back to device-local contract checks when caller-side public probes are unavailable" >&2
  cat "${dns_fallback_log}" >&2
  exit 1
fi

DNS_FALLBACK_REPORT_DIR="${DNS_WORKSPACE_FIXTURE}/output/pixel/redeploy/dns-fallback-run"
if ! jq -e '.status == "success" and .validations.dns_contract == "pass"' "${DNS_FALLBACK_REPORT_DIR}/summary.json" >/dev/null 2>&1; then
  echo "FAIL: dns fallback validate-only summary should record a successful dns_contract validation" >&2
  cat "${DNS_FALLBACK_REPORT_DIR}/summary.json" >&2
  exit 1
fi

for required_line in \
  'probe_mode=local_fallback' \
  'admin=302' \
  'bare=404' \
  'tokenized=400' \
  'public_admin=000' \
  'public_bare=000' \
  'public_tokenized=000' \
  'local_overall=ok'
do
  if ! grep -Fq "${required_line}" "${DNS_FALLBACK_REPORT_DIR}/dns-contract.txt"; then
    echo "FAIL: dns fallback contract report missing ${required_line}" >&2
    cat "${DNS_FALLBACK_REPORT_DIR}/dns-contract.txt" >&2
    exit 1
  fi
done

echo "PASS: dns validate-only falls back to device-local contract checks when public probes are unavailable"

rm -f "${DNS_STATE_DIR}/dns-remote-healthcheck-debug-count"
dns_retry_log="${TMP_ROOT}/dns-fallback-retry.log"
if ! PATH="${DNS_BIN_DIR}:${PATH}" \
  FAKE_STATE_DIR="${DNS_STATE_DIR}" \
  FAKE_REMOTE_ROOT="${DNS_REMOTE_ROOT}" \
  FAKE_EXPECTED_ADGUARDHOME_START="${DNS_EXPECTED_START}" \
  FAKE_CURL_MODE="all-000" \
  FAKE_REMOTE_HEALTHCHECK_DEBUG_FAIL_COUNT="2" \
  FAKE_REMOTE_HEALTHCHECK_DEBUG_FAIL_OUTPUT=$'remote_admin_code=000\ndoh_bare_code=000\ndoh_tokenized_code=000\nremote_healthcheck=fail\n' \
  FAKE_REMOTE_HEALTHCHECK_DEBUG_OUTPUT=$'remote_admin_code=302\ndoh_bare_code=404\ndoh_tokenized_code=400\nremote_healthcheck=ok\n' \
  DNS_CONTRACT_LOCAL_MAX_ATTEMPTS="3" \
  DNS_CONTRACT_LOCAL_RETRY_SLEEP_SECONDS="0" \
  PIXEL_RUN_ID="dns-fallback-retry-run" \
  "${DNS_ORCHESTRATOR_FIXTURE}/scripts/android/pixel_redeploy.sh" \
  --device fake-device \
  --scope dns \
  --mode validate-only \
  --rootfs-tarball "${DNS_ROOTFS_TARBALL}" >"${dns_retry_log}" 2>&1; then
  echo "FAIL: dns validate-only should retry device-local contract checks through transient frontend outages" >&2
  cat "${dns_retry_log}" >&2
  exit 1
fi

DNS_FALLBACK_RETRY_REPORT_DIR="${DNS_WORKSPACE_FIXTURE}/output/pixel/redeploy/dns-fallback-retry-run"
if ! jq -e '.status == "success" and .validations.dns_contract == "pass"' "${DNS_FALLBACK_RETRY_REPORT_DIR}/summary.json" >/dev/null 2>&1; then
  echo "FAIL: dns retry validate-only summary should record a successful dns_contract validation after transient local failures" >&2
  cat "${DNS_FALLBACK_RETRY_REPORT_DIR}/summary.json" >&2
  exit 1
fi

if [[ "$(cat "${DNS_STATE_DIR}/dns-remote-healthcheck-debug-count")" != "3" ]]; then
  echo "FAIL: dns retry validate-only should probe until the transient local failure clears" >&2
  cat "${dns_retry_log}" >&2
  exit 1
fi

echo "PASS: dns validate-only retries transient device-local contract failures before giving up"

rm -f "${DNS_STATE_DIR}/dns-deploy-invocations.log" "${DNS_STATE_DIR}/dns-remote-health-count"
dns_remote_recovery_log="${TMP_ROOT}/dns-remote-recovery.log"
if ! PATH="${DNS_BIN_DIR}:${PATH}" \
  FAKE_STATE_DIR="${DNS_STATE_DIR}" \
  FAKE_REMOTE_ROOT="${DNS_REMOTE_ROOT}" \
  FAKE_EXPECTED_ADGUARDHOME_START="${DNS_EXPECTED_START}" \
  FAKE_CURL_MODE="dns-ok" \
  FAKE_REMOTE_HEALTH_FAIL_ONCE="1" \
  PIXEL_RUN_ID="dns-remote-recovery-run" \
  "${DNS_ORCHESTRATOR_FIXTURE}/scripts/android/pixel_redeploy.sh" \
  --device fake-device \
  --scope dns \
  --mode auto \
  --rootfs-tarball "${DNS_ROOTFS_TARBALL}" \
  --skip-build >"${dns_remote_recovery_log}" 2>&1; then
  echo "FAIL: dns auto redeploy should recover the remote frontend when the first remote health check fails" >&2
  cat "${dns_remote_recovery_log}" >&2
  exit 1
fi

DNS_REMOTE_RECOVERY_REPORT_DIR="${DNS_WORKSPACE_FIXTURE}/output/pixel/redeploy/dns-remote-recovery-run"
if ! jq -e '.status == "success" and .decisions.remoteRecoveryTriggered == true and .validations.remote_health == "fail" and .validations.remote_health_after_recovery == "pass"' "${DNS_REMOTE_RECOVERY_REPORT_DIR}/summary.json" >/dev/null 2>&1; then
  echo "FAIL: dns auto redeploy summary should record one remote recovery cycle" >&2
  cat "${DNS_REMOTE_RECOVERY_REPORT_DIR}/summary.json" >&2
  exit 1
fi

if ! grep -Fq -- '--action restart_component --component remote' "${DNS_STATE_DIR}/dns-deploy-invocations.log"; then
  echo "FAIL: dns auto redeploy should restart the remote component after a failed remote health probe" >&2
  cat "${DNS_STATE_DIR}/dns-deploy-invocations.log" >&2
  exit 1
fi

echo "PASS: dns auto redeploy retries the remote frontend when DNS-owned changes leave it unhealthy"
