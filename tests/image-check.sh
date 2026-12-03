#!/usr/bin/env bash
# Runs the contracts against the image that this run builds for this checkout, under a
# tag of its own, so another checkout that builds the product tag in between cannot
# change what is checked. The lock of the stack is held from the build to the removal
# of the tag.
#
# Usage: tests/image-check.sh image|config

set -uo pipefail
cd "$(dirname "$0")/.."

case "${1:-}" in
    image) ;;
    config) ;;
    *) echo "usage: tests/image-check.sh image|config" >&2; exit 2 ;;
esac

source tests/stack.sh
stack_use wordpress-php-fpm-image
export E2E_IMAGE="wordpress-php-fpm-test:${E2E_OWNER}"
COMPOSE=(docker compose -f tests/docker-compose.yml)

# the private tag goes away on every way out of this script, a signal included; the status
# of the failure or of the signal stays, a removal that fails turns a green run red, and a
# second INT or TERM must not end the cleanup that holds the lock
finish() {
    local status=$?
    trap '' INT TERM
    trap - EXIT
    if ! stack_image_rm "${E2E_IMAGE}"; then
        echo "the image of this check could not be removed" >&2
        [[ ${status} -eq 0 ]] && status=1
    fi
    exit "${status}"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

STATUS=0
"${COMPOSE[@]}" build --quiet || STATUS=1
if [[ ${STATUS} -eq 0 ]]; then
    if [[ "$1" == image ]]; then
        bash tests/image-contract.sh "${E2E_IMAGE}"
        STATUS=$?
    else
        bash tests/config-contract.sh "${E2E_IMAGE}"
        STATUS=$?
    fi
fi
exit "${STATUS}"
