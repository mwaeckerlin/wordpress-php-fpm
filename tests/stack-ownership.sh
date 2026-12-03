#!/usr/bin/env bash
# Ownership contract of tests/stack.sh and tests/image-check.sh, with a fake `docker` first
# in PATH: the check builds under its lock only, a build that fails stops it before a
# contract runs, the image of the check is removed after it and a removal that fails turns
# a green check red, and the probes of the image contract show an absent interpreter only
# with status 127. The fake docker records its calls; nothing is built.
#
# Usage: tests/stack-ownership.sh

set -uo pipefail
# the probes of the image contract carry the label of the run of the machine queue, which the cases below read as empty
unset PACTA_LOCK_HOLDER_MACHINE
ROOT="$(dirname "$(dirname "$(realpath "$0")")")"
OWNER="$(printf '%s' "${ROOT}" | sha256sum | cut -c1-8)"
STACK=wordpress-php-fpm-image

PASS=0
FAIL=0
declare -a FAILED_NAMES

_pass() { PASS=$((PASS + 1)); echo "  PASS  $1"; }
_fail() { FAIL=$((FAIL + 1)); FAILED_NAMES+=("$1"); echo "  FAIL  $1: $2"; }

WORK=$(mktemp -d)
trap 'rm -rf "${WORK}"' EXIT
mkdir "${WORK}/bin"
cat > "${WORK}/bin/docker" << 'FAKE'
#!/usr/bin/env bash
echo "$* [project=${COMPOSE_PROJECT_NAME:-}]" >> "${FAKE_DOCKER_LOG}"
# compose refuses a file whose ${VAR:?message} variable is unset or empty
if [[ "$1" == compose ]]; then
    args=("$@")
    for ((i = 0; i < ${#args[@]}; i++)); do
        [[ "${args[i]}" == -f ]] || continue
        for var in $(grep -o -E '\$\{[A-Za-z_][A-Za-z0-9_]*:\?' "${args[i+1]}" 2> /dev/null | tr -d '${:?'); do
            if [[ -z "${!var:-}" ]]; then
                echo "required variable ${var} is missing a value" >&2
                exit 1
            fi
        done
    done
fi
if [[ "$1" == compose && " $* " == *" ${FAKE_COMPOSE:-none} "* ]]; then
    exit 1
fi
# a removal and a build that take their time, for the signals that arrive while they run
[[ "$1 $2" == "image rm" && -n "${FAKE_RM_SLEEP:-}" ]] && { sleep "${FAKE_RM_SLEEP}"; echo "removal finished" >> "${FAKE_DOCKER_LOG}"; }
if [[ "$1" == compose && " $* " == *" build "* && -n "${FAKE_BUILD_SLEEP:-}" ]]; then
    sleep "${FAKE_BUILD_SLEEP}"
fi
if [[ "$1 $2" == "image rm" && "${FAKE_RM:-ok}" == fail ]]; then
    exit 1
fi
case "$1" in
    run) [[ -n "${FAKE_RUN_STATUS:-}" ]] && exit "${FAKE_RUN_STATUS}" ;;
    image)
        if [[ "$2" == ls ]]; then
            case "${FAKE_IMAGE_LS:-present}" in
                fail) exit 1 ;;
                absent) ;;
                *) echo "0123456789ab" ;;
            esac
        fi ;;
esac
exit 0
FAKE
chmod +x "${WORK}/bin/docker"
export PATH="${WORK}/bin:${PATH}"
export FAKE_DOCKER_LOG="${WORK}/docker.log"
export E2E_LOCK_DIR="${WORK}/locks"

echo "==> Ownership contract: tests/stack.sh and tests/image-check.sh"

# the check defines the variables its compose file requires before the build, builds under the project of the checkout
for mode in image config; do
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(bash "${ROOT}/tests/image-check.sh" "${mode}" 2>&1)
    if [[ "${OUTPUT}" != *"required variable"* ]] && grep -q "^compose -f tests/docker-compose.yml build --quiet \[project=${STACK}-${OWNER}\]" "${FAKE_DOCKER_LOG}"; then
        _pass "image_check_${mode}_builds_under_the_project_of_the_checkout"
    else
        _fail "image_check_${mode}_builds_under_the_project_of_the_checkout" "${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
    fi
done

# a build that fails stops the check before a contract runs, and the image is still removed
: > "${FAKE_DOCKER_LOG}"
OUTPUT=$(FAKE_COMPOSE=build bash "${ROOT}/tests/image-check.sh" image 2>&1)
STATUS=$?
if [[ ${STATUS} -ne 0 ]] && ! grep -q "^run " "${FAKE_DOCKER_LOG}" && grep -q "^image rm " "${FAKE_DOCKER_LOG}"; then
    _pass "failed_build_stops_the_check_before_a_contract_runs"
else
    _fail "failed_build_stops_the_check_before_a_contract_runs" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
fi

# a removal of the image that fails turns a green check red
OUTPUT=$(FAKE_RM=fail bash "${ROOT}/tests/image-check.sh" image 2>&1)
STATUS=$?
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"could not be removed"* ]]; then _pass "failed_image_removal_turns_the_check_red"; else _fail "failed_image_removal_turns_the_check_red" "exit ${STATUS}: ${OUTPUT: -300}"; fi

# the lock of the stack is held: the check touches nothing
mkdir -p "${E2E_LOCK_DIR}"
exec 8> "${E2E_LOCK_DIR}/e2e-${STACK}.lock"
flock -n 8
: > "${FAKE_DOCKER_LOG}"
OUTPUT=$(bash "${ROOT}/tests/image-check.sh" image 2>&1)
STATUS=$?
if [[ ${STATUS} -ne 0 ]] && [[ ! -s "${FAKE_DOCKER_LOG}" ]] && [[ "${OUTPUT}" == *"another command of the stack ${STACK}"* ]]; then
    _pass "check_builds_nothing_while_the_lock_is_held"
else
    _fail "check_builds_nothing_while_the_lock_is_held" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
fi
exec 8>&-

# the images of this checkout are found by reference first; an absent one is left alone,
# a listing or a removal that fails fails, and nothing is pruned
_image_rm() {
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(FAKE_IMAGE_LS="$1" FAKE_RM="$2" bash -c 'source "$1/tests/stack.sh"; stack_image_rm img:1' _ "${ROOT}" 2>&1)
    STATUS=$?
}
_image_rm present ok
if [[ ${STATUS} -eq 0 ]] && grep -q "^image ls --quiet --filter reference=img:1" "${FAKE_DOCKER_LOG}" && grep -q "^image rm img:1" "${FAKE_DOCKER_LOG}" && ! grep -q "prune" "${FAKE_DOCKER_LOG}"; then _pass "image_is_listed_by_reference_then_removed"; else _fail "image_is_listed_by_reference_then_removed" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"; fi
_image_rm absent ok
if [[ ${STATUS} -eq 0 ]] && ! grep -q "^image rm" "${FAKE_DOCKER_LOG}"; then _pass "absent_image_is_not_removed"; else _fail "absent_image_is_not_removed" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"; fi
_image_rm fail ok
if [[ ${STATUS} -ne 0 ]] && ! grep -q "^image rm" "${FAKE_DOCKER_LOG}"; then _pass "failed_image_listing_fails_and_removes_nothing"; else _fail "failed_image_listing_fails_and_removes_nothing" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"; fi
_image_rm present fail
if [[ ${STATUS} -ne 0 ]]; then _pass "failed_image_removal_fails"; else _fail "failed_image_removal_fails" "exit ${STATUS}: ${OUTPUT}"; fi

# the final cleanup of a runner keeps the status of the work and turns a green run red when it fails
_finish() {
    OUTPUT=$(FAKE_RM="$2" bash -c 'source "$1/tests/stack.sh"; stack_use "$2"; cleanup() { stack_image_rm img:1; }; STACK_CLEANUP=cleanup; trap stack_finish EXIT; exit "$3"' _ "${ROOT}" "${STACK}" "$1" 2>&1)
    STATUS=$?
}
_finish 0 ok
if [[ ${STATUS} -eq 0 ]]; then _pass "green_run_stays_green_after_a_clean_cleanup"; else _fail "green_run_stays_green_after_a_clean_cleanup" "exit ${STATUS}: ${OUTPUT}"; fi
_finish 0 fail
if [[ ${STATUS} -ne 0 ]]; then _pass "green_run_turns_red_when_the_cleanup_fails"; else _fail "green_run_turns_red_when_the_cleanup_fails" "exit ${STATUS}: ${OUTPUT}"; fi
_finish 3 fail
if [[ ${STATUS} -eq 3 ]]; then _pass "red_run_keeps_its_status_when_the_cleanup_fails"; else _fail "red_run_keeps_its_status_when_the_cleanup_fails" "exit ${STATUS}: ${OUTPUT}"; fi
# negative in a copy: a failed final cleanup that no longer turns a green run red is detected
mkdir -p "${WORK}/lenient/tests"
LENIENT=$(<"${ROOT}/tests/stack.sh")
RED='[[ ${status} -eq 0 ]] && status=1'
LENIENT="${LENIENT/"${RED}"/":"}"
if [[ "${LENIENT}" != *"${RED}"* ]]; then
    printf '%s\n' "${LENIENT}" > "${WORK}/lenient/tests/stack.sh"
    OUTPUT=$(FAKE_RM=fail bash -c 'source "$1/tests/stack.sh"; stack_use "$2"; cleanup() { stack_image_rm img:1; }; STACK_CLEANUP=cleanup; trap stack_finish EXIT; exit 0' _ "${WORK}/lenient" "${STACK}" 2>&1)
    STATUS=$?
    if [[ ${STATUS} -eq 0 ]]; then _pass "mutant_that_keeps_a_green_run_green_after_a_failed_cleanup_is_detected"; else _fail "mutant_that_keeps_a_green_run_green_after_a_failed_cleanup_is_detected" "exit ${STATUS}: ${OUTPUT}"; fi
else
    _fail "mutant_of_the_final_cleanup_was_built" "the line of stack_finish has another form"
fi

# the probe of an interpreter shows its absence only with status 127, and every probe carries both labels
_contract() {
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(bash "${ROOT}/tests/$1" "${@:2}" 2>&1)
    STATUS=$?
}
for pair in "127:pass" "126:fail" "125:fail" "0:fail"; do
    status="${pair%%:*}"
    FAKE_RUN_STATUS="${status}" _contract image-contract.sh img:1
    if [[ "${pair##*:}" == pass ]]; then
        if [[ "${OUTPUT}" == *"PASS  img:1_no_sh"* && "${OUTPUT}" == *"PASS  img:1_no_perl"* ]]; then _pass "probe_status_${status}_shows_absence"; else _fail "probe_status_${status}_shows_absence" "${OUTPUT: -300}"; fi
    elif [[ "${status}" == 0 ]]; then
        if [[ "${OUTPUT}" == *"FAIL  img:1_no_sh: /bin/sh exists — image is not headless"* ]]; then _pass "probe_status_0_fails_as_not_headless"; else _fail "probe_status_0_fails_as_not_headless" "${OUTPUT: -300}"; fi
    else
        if [[ "${OUTPUT}" == *"FAIL  img:1_no_sh: docker run of /bin/sh ended with status ${status}"* && "${OUTPUT}" == *"FAIL  img:1_no_perl: docker run of /usr/bin/perl ended with status ${status}"* ]]; then _pass "probe_status_${status}_fails_naming_the_status"; else _fail "probe_status_${status}_fails_naming_the_status" "${OUTPUT: -300}"; fi
    fi
done
_contract image-contract.sh img:1
if grep -q "^run --rm --pull=never --label claude.machine-run= --label wordpress-php-fpm.e2e-owner=${OWNER} --entrypoint /bin/sh img:1" "${FAKE_DOCKER_LOG}"; then _pass "image_contract_labels_every_probe"; else _fail "image_contract_labels_every_probe" "$(head -c 600 "${FAKE_DOCKER_LOG}")"; fi

# the helpers of this checkout run unprivileged, and the compose file names no product tag
OUTPUT=$(bash "${ROOT}/tests/unprivileged-contract.sh" 2>&1)
STATUS=$?
if [[ ${STATUS} -eq 0 ]]; then _pass "the_helpers_of_the_checkout_run_unprivileged"; else _fail "the_helpers_of_the_checkout_run_unprivileged" "exit ${STATUS}: ${OUTPUT: -400}"; fi
if grep -q -E 'image: mwaeckerlin/wordpress-php-fpm' "${ROOT}/tests/docker-compose.yml"; then _fail "compose_names_no_product_tag" "tests/docker-compose.yml names the product tag"; else _pass "compose_names_no_product_tag"; fi

# the check of unprivileged helpers, on fixtures of its own
_fixture() {
    rm -rf "${WORK}/fx" && mkdir -p "${WORK}/fx/$1"
    printf '%b' "$2" > "${WORK}/fx/$1/$3"
}
_unprivileged() {
    OUTPUT=$(bash "${ROOT}/tests/unprivileged-contract.sh" "${WORK}/fx" 2>&1)
    STATUS=$?
}
_fixture a 'FROM python:3.12-slim\nRUN true\n' Dockerfile
_unprivileged
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"FAIL  dockerfile_a_Dockerfile_ends_with_a_non_root_user"* ]]; then _pass "dockerfile_without_user_fails"; else _fail "dockerfile_without_user_fails" "exit ${STATUS}: ${OUTPUT}"; fi
_fixture a 'FROM python:3.12-slim\nUSER root\n' Dockerfile
_unprivileged
if [[ ${STATUS} -ne 0 ]]; then _pass "dockerfile_with_root_user_fails"; else _fail "dockerfile_with_root_user_fails" "exit ${STATUS}: ${OUTPUT}"; fi
_fixture a 'FROM python:3.12-slim\nUSER app:app\n' Dockerfile
_unprivileged
if [[ ${STATUS} -eq 0 ]]; then _pass "dockerfile_with_non_root_user_passes"; else _fail "dockerfile_with_non_root_user_passes" "exit ${STATUS}: ${OUTPUT}"; fi
_fixture a 'FROM python:3.12-slim\nUSER app\nUSER root\n' Dockerfile
_unprivileged
if [[ ${STATUS} -ne 0 ]]; then _pass "dockerfile_with_a_later_root_user_fails"; else _fail "dockerfile_with_a_later_root_user_fails" "exit ${STATUS}: ${OUTPUT}"; fi
_fixture a 'services:\n  helper:\n    image: alpine\n' docker-compose.yml
_unprivileged
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"FAIL  compose_a_docker-compose.yml_helper_sets_user"* ]]; then _pass "compose_foreign_image_without_user_fails"; else _fail "compose_foreign_image_without_user_fails" "exit ${STATUS}: ${OUTPUT}"; fi
_fixture a 'services:\n  helper:\n    image: alpine\n    user: "10001:10001"\n' docker-compose.yml
_unprivileged
if [[ ${STATUS} -eq 0 ]]; then _pass "compose_foreign_image_with_user_passes"; else _fail "compose_foreign_image_with_user_passes" "exit ${STATUS}: ${OUTPUT}"; fi
_fixture a 'services:\n  helper:\n    image: alpine\n    user: "0:0"\n' docker-compose.yml
_unprivileged
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"FAIL  compose_a_docker-compose.yml_helper_sets_user"* ]]; then _pass "foreign_image_with_user_0_0_fails"; else _fail "foreign_image_with_user_0_0_fails" "exit ${STATUS}: ${OUTPUT}"; fi
# a directory that does not exist and an empty directory prove nothing, so both fail
OUTPUT=$(bash "${ROOT}/tests/unprivileged-contract.sh" "${WORK}/no-such-directory" 2>&1)
STATUS=$?
if [[ ${STATUS} -eq 2 ]]; then _pass "missing_directory_ends_the_contract_with_status_2"; else _fail "missing_directory_ends_the_contract_with_status_2" "exit ${STATUS}: ${OUTPUT}"; fi
rm -rf "${WORK}/fx" && mkdir -p "${WORK}/fx"
_unprivileged
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"FAIL  directory_holds_a_dockerfile_or_a_compose_file"* ]]; then _pass "empty_directory_fails"; else _fail "empty_directory_fails" "exit ${STATUS}: ${OUTPUT}"; fi
_fixture a 'FROM python:3.12-slim\nUSER app\n' Dockerfile
chmod 000 "${WORK}/fx/a/Dockerfile"
_unprivileged
chmod 644 "${WORK}/fx/a/Dockerfile"
if [[ "$(id -u)" == 0 ]]; then
    _pass "unreadable_file_fails_skipped_as_root"
elif [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"FAIL  dockerfile_a_Dockerfile_is_read"* ]]; then
    _pass "unreadable_file_fails"
else
    _fail "unreadable_file_fails" "exit ${STATUS}: ${OUTPUT}"
fi

# a signal while the build runs ends the check with 143 and leaves no image; a copy without the exit trap leaves it
: > "${FAKE_DOCKER_LOG}"
env FAKE_BUILD_SLEEP=5 timeout --preserve-status --signal=TERM 2 bash "${ROOT}/tests/image-check.sh" image > "${WORK}/interrupted.out" 2>&1
STATUS=$?
if [[ ${STATUS} -eq 143 ]] && grep -q "^image rm " "${FAKE_DOCKER_LOG}"; then _pass "signal_during_the_build_removes_the_image_and_keeps_143"; else _fail "signal_during_the_build_removes_the_image_and_keeps_143" "exit ${STATUS}: $(cat "${FAKE_DOCKER_LOG}")"; fi
mkdir -p "${WORK}/leakywrapper/tests"
cp "${ROOT}/tests/stack.sh" "${WORK}/leakywrapper/tests/stack.sh"
cp "${ROOT}/tests/docker-compose.yml" "${WORK}/leakywrapper/tests/docker-compose.yml"
LEAKY=$(<"${ROOT}/tests/image-check.sh")
TRAP='trap finish EXIT'
NOTRAP='trap : EXIT'
LEAKY="${LEAKY/"${TRAP}"/"${NOTRAP}"}"
if [[ "${LEAKY}" == *"${NOTRAP}"* ]]; then
    printf '%s\n' "${LEAKY}" > "${WORK}/leakywrapper/tests/image-check.sh"
    : > "${FAKE_DOCKER_LOG}"
    env FAKE_BUILD_SLEEP=5 timeout --preserve-status --signal=TERM 2 bash "${WORK}/leakywrapper/tests/image-check.sh" image > "${WORK}/leaky.out" 2>&1
    if ! grep -q "^image rm " "${FAKE_DOCKER_LOG}"; then _pass "mutant_wrapper_without_the_exit_trap_leaves_the_image_behind"; else _fail "mutant_wrapper_without_the_exit_trap_leaves_the_image_behind" "$(cat "${FAKE_DOCKER_LOG}")"; fi
else
    _fail "mutant_of_the_wrapper_trap_was_built" "the trap of tests/image-check.sh has another form"
fi

# a second TERM while the removal runs does not end the check: the removal is finished and the lock stays held until
# then; a copy that resets INT and TERM before the cleanup is ended by the second signal
: > "${FAKE_DOCKER_LOG}"
env FAKE_BUILD_SLEEP=2 FAKE_RM_SLEEP=4 timeout --preserve-status --signal=TERM 3 timeout --foreground --preserve-status --signal=TERM 1 bash "${ROOT}/tests/image-check.sh" image > "${WORK}/twice.out" 2>&1 &
OUTER=$!
for _ in $(seq 1 100); do grep -q "^image rm " "${FAKE_DOCKER_LOG}" && break; sleep 0.1; done
sleep 1.5
if flock -n "${E2E_LOCK_DIR}/e2e-${STACK}.lock" true; then DURING=free; else DURING=held; fi
wait "${OUTER}"
STATUS=$?
echo "wrapper ended" >> "${FAKE_DOCKER_LOG}"
if flock -n "${E2E_LOCK_DIR}/e2e-${STACK}.lock" true; then AFTER=free; else AFTER=held; fi
FIN_LINE=$(grep -n "^removal finished" "${FAKE_DOCKER_LOG}" | head -n 1 | cut -d: -f1)
END_LINE=$(grep -n "^wrapper ended" "${FAKE_DOCKER_LOG}" | head -n 1 | cut -d: -f1)
if [[ "${DURING}" == held && "${AFTER}" == free && ${STATUS} -eq 143 && -n "${FIN_LINE}" && -n "${END_LINE}" && ${FIN_LINE} -lt ${END_LINE} ]]; then _pass "second_term_during_the_removal_does_not_end_the_check_and_the_lock_stays_held"; else _fail "second_term_during_the_removal_does_not_end_the_check_and_the_lock_stays_held" "during ${DURING}, after ${AFTER}, exit ${STATUS}: $(cat "${FAKE_DOCKER_LOG}")"; fi
mkdir -p "${WORK}/twicewrapper/tests"
cp "${ROOT}/tests/stack.sh" "${WORK}/twicewrapper/tests/stack.sh"
cp "${ROOT}/tests/docker-compose.yml" "${WORK}/twicewrapper/tests/docker-compose.yml"
OLDTRAP="trap '' INT TERM"
NEWTRAP="trap - INT TERM"
TWICE=$(<"${ROOT}/tests/image-check.sh")
TWICE="${TWICE/"${OLDTRAP}"/"${NEWTRAP}"}"
if [[ "${TWICE}" == *"${NEWTRAP}"* && "${TWICE}" != *"${OLDTRAP}"* ]]; then
    printf '%s\n' "${TWICE}" > "${WORK}/twicewrapper/tests/image-check.sh"
    : > "${FAKE_DOCKER_LOG}"
    env FAKE_BUILD_SLEEP=2 FAKE_RM_SLEEP=4 timeout --preserve-status --signal=TERM 3 timeout --foreground --preserve-status --signal=TERM 1 bash "${WORK}/twicewrapper/tests/image-check.sh" image > "${WORK}/twice-mutant.out" 2>&1
    echo "wrapper ended" >> "${FAKE_DOCKER_LOG}"
    # the orphaned removal ends later; the check itself must have ended before it
    sleep 3.5
    FIN_LINE=$(grep -n "^removal finished" "${FAKE_DOCKER_LOG}" | head -n 1 | cut -d: -f1)
    END_LINE=$(grep -n "^wrapper ended" "${FAKE_DOCKER_LOG}" | head -n 1 | cut -d: -f1)
    if [[ -n "${END_LINE}" && ( -z "${FIN_LINE}" || ${END_LINE} -lt ${FIN_LINE} ) ]]; then _pass "mutant_that_resets_int_and_term_before_the_cleanup_is_ended_by_the_second_signal"; else _fail "mutant_that_resets_int_and_term_before_the_cleanup_is_ended_by_the_second_signal" "$(cat "${FAKE_DOCKER_LOG}")"; fi
else
    _fail "mutant_of_the_signal_reset_was_built" "the reset of tests/image-check.sh has another form"
fi

echo ""
echo "==> Ownership contract results: ${PASS} passed, ${FAIL} failed"
if [[ ${FAIL} -gt 0 ]]; then
    echo "==> Failed contracts: ${FAILED_NAMES[*]}"
    exit 1
fi
