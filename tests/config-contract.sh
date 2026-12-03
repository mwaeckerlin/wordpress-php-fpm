#!/usr/bin/env bash
# Config contract: the image ships no secret.
#
# The keys and salts sign the login cookies; a value baked into the image is
# the same in every installation, so whoever reads this repository can forge a
# login. wp-config.php generates random ones on the first start when the
# variables are unset, and the image must leave them unset. The database
# password has no default either: without WORDPRESS_DB_PASSWORD the connection
# fails at once instead of coming up on a publicly known password.
#
# The settings an operator may change are environment variables with defaults:
# tests/wp-config-probe.php loads the real wp-config.php of the image with the
# PHP CLI and prints what it defines, once with the defaults and once per value.
#
# The php-fpm pool keeps session upload progress and fatal error backtraces off
# and locked, as mwaeckerlin/php-fpm sets them.
#
# Usage: tests/config-contract.sh IMAGE

set -uo pipefail

IMAGE="${1:?usage: tests/config-contract.sh IMAGE}"
cd "$(dirname "$0")/.."

# the labels of every container this contract starts: the run of the machine queue and the checkout
OWNER="${E2E_OWNER:-$(printf '%s' "$(pwd -P)" | sha256sum | cut -c1-8)}"
LABELS=(--label "claude.machine-run=${PACTA_LOCK_HOLDER_MACHINE:-}" --label "wordpress-php-fpm.e2e-owner=${OWNER}")

PASS=0
FAIL=0
declare -a FAILED_NAMES

_pass() { PASS=$((PASS + 1)); echo "  PASS  $1"; }
_fail() { FAIL=$((FAIL + 1)); FAILED_NAMES+=("$1"); echo "  FAIL  $1: $2"; }

echo "==> Config contract: no secret in the image"

if ! docker image inspect "${IMAGE}" > /dev/null 2>&1; then
    _fail "${IMAGE}_image_exists" "image not built — run 'npm run build' first"
else
    ENVIRONMENT=$(docker image inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "${IMAGE}")
    for name in DB_PASSWORD AUTH_KEY SECURE_AUTH_KEY LOGGED_IN_KEY NONCE_KEY AUTH_SALT SECURE_AUTH_SALT LOGGED_IN_SALT NONCE_SALT; do
        if grep -q "^WORDPRESS_${name}=" <<< "${ENVIRONMENT}"; then
            _fail "no_default_${name,,}" "the image sets WORDPRESS_${name}"
        else
            _pass "no_default_${name,,}"
        fi
    done
fi

if [[ ! -f wp-config.php ]]; then
    _fail "wp_config_no_password_fallback" "wp-config.php does not exist in $(pwd), so nothing was read"
elif grep -q "getenv('WORDPRESS_DB_PASSWORD') ?:" wp-config.php; then
    _fail "wp_config_no_password_fallback" "wp-config.php falls back to a fixed database password"
else
    _pass "wp_config_no_password_fallback"
fi

echo "==> Config contract: settings from the environment"

_probe() {
    docker run -i --rm --pull=never "${LABELS[@]}" --entrypoint /usr/bin/php "$@" "${IMAGE}" < tests/wp-config-probe.php 2>&1
}

# _expect NAME "LINE..." [-e VAR=value ...]: every expected line appears in the probe output
_expect() {
    local name="$1" expected="$2" output line
    shift 2
    output=$(_probe "$@")
    while IFS= read -r line; do
        if ! grep -qxF "${line}" <<< "${output}"; then
            _fail "${name}" "expected '${line}', got: $(echo ${output})"
            return
        fi
    done <<< "${expected}"
    _pass "${name}"
}

if docker image inspect "${IMAGE}" > /dev/null 2>&1; then
    _expect debug_default $'WP_DEBUG=false\nWP_DEBUG_LOG=false'
    _expect debug_false $'WP_DEBUG=false\nWP_DEBUG_LOG=false' -e WORDPRESS_DEBUG=false
    _expect debug_0 $'WP_DEBUG=false\nWP_DEBUG_LOG=false' -e WORDPRESS_DEBUG=0
    _expect debug_off $'WP_DEBUG=false\nWP_DEBUG_LOG=false' -e WORDPRESS_DEBUG=off
    _expect debug_no $'WP_DEBUG=false\nWP_DEBUG_LOG=false' -e WORDPRESS_DEBUG=no
    _expect debug_true $'WP_DEBUG=true\nWP_DEBUG_LOG=false' -e WORDPRESS_DEBUG=true
    _expect debug_on $'WP_DEBUG=true\nWP_DEBUG_LOG=false' -e WORDPRESS_DEBUG=on
    _expect debug_yes $'WP_DEBUG=true\nWP_DEBUG_LOG=false' -e WORDPRESS_DEBUG=yes
    _expect debug_1 $'WP_DEBUG=true\nWP_DEBUG_LOG=false' -e WORDPRESS_DEBUG=1
    _expect debug_display $'WP_DEBUG=true\nWP_DEBUG_LOG=false' -e WORDPRESS_DEBUG=display
    _expect debug_log $'WP_DEBUG=true\nWP_DEBUG_LOG=true' -e WORDPRESS_DEBUG=log
    _expect debug_all $'WP_DEBUG=true\nWP_DEBUG_LOG=true' -e WORDPRESS_DEBUG=all
    _expect debug_log_path $'WP_DEBUG=true\nWP_DEBUG_LOG=\'/app/wp-content/logs/debug.log\'' -e WORDPRESS_DEBUG_LOG=/app/wp-content/logs/debug.log
    _expect debug_unknown_value_logged $'WP_DEBUG=false\nWORDPRESS_DEBUG=verbose is neither true nor false, using false' -e WORDPRESS_DEBUG=verbose

    _expect disallow_file_mods_default 'DISALLOW_FILE_MODS=false'
    _expect disallow_file_mods_true 'DISALLOW_FILE_MODS=true' -e WORDPRESS_DISALLOW_FILE_MODS=true
    _expect disallow_file_mods_invalid_keeps_default $'DISALLOW_FILE_MODS=false\nWORDPRESS_DISALLOW_FILE_MODS=sometimes is neither true nor false, using false' -e WORDPRESS_DISALLOW_FILE_MODS=sometimes

    _expect memory_limit_default 'WP_MEMORY_LIMIT=undefined'
    _expect memory_limit_set "WP_MEMORY_LIMIT='256M'" -e WORDPRESS_MEMORY_LIMIT=256M
    _expect memory_limit_invalid_ignored $'WP_MEMORY_LIMIT=undefined\nWORDPRESS_MEMORY_LIMIT=lots is no size such as 256M, WordPress keeps its own limit' -e WORDPRESS_MEMORY_LIMIT=lots

    _expect nginx_host_default $'rest_url=https://blog.example.org/wp-json/\nself_call=http://wordpress-nginx:8080/wp-cron.php' -e WORDPRESS_HOME=https://blog.example.org
    _expect nginx_host_set $'rest_url=https://blog.example.org/wp-json/\nself_call=http://web:8081/wp-cron.php' -e WORDPRESS_HOME=https://blog.example.org -e NGINX_HOST=web:8081

    # OpenID Connect: a secret file that exists in every container is /etc/hostname
    OIDC_BASE=(-e WORDPRESS_OIDC_CLIENT_ID=wordpress -e WORDPRESS_OIDC_CLIENT_SECRET_FILE=/etc/hostname)
    OIDC_REQUIRED=(-e WORDPRESS_OIDC_LOGIN_URL=https://idp.example.org/authorize -e WORDPRESS_OIDC_TOKEN_URL=https://idp.example.org/token)
    OIDC_ENDPOINTS=("${OIDC_REQUIRED[@]}" -e WORDPRESS_OIDC_JWKS_URL=https://idp.example.org/jwks)
    OIDC_OFF=$'OIDC_CLIENT_ID=undefined\nOIDC_CLIENT_SECRET=undefined\nOIDC_LOADER=none'

    _expect oidc_off_default "${OIDC_OFF}"
    _expect oidc_explicit_endpoints_with_defaults $'OIDC_CLIENT_ID=\'wordpress\'\nOIDC_CLIENT_SCOPE=\'openid email profile\'\nOIDC_LOGIN_TYPE=\'button\'\nOIDC_ENDPOINT_LOGIN_URL=\'https://idp.example.org/authorize\'\nOIDC_ENDPOINT_TOKEN_URL=\'https://idp.example.org/token\'\nOIDC_ENDPOINT_USERINFO_URL=\'https://idp.example.org/userinfo\'\nOIDC_ENDPOINT_LOGOUT_URL=\'https://idp.example.org/end-session\'\nOIDC_ENDPOINT_JWKS_URL=\'https://idp.example.org/jwks\'\nOIDC_CREATE_IF_DOES_NOT_EXIST=true\nOIDC_LINK_EXISTING_USERS=false\nOIDC_ENABLE_PKCE=true\nOIDC_ALLOW_INTERNAL_IDP=false\nOIDC_ISSUER=undefined\nOIDC_CLIENT_SECRET=the content of the file\nOIDC_LOADER=registered' \
        "${OIDC_BASE[@]}" "${OIDC_ENDPOINTS[@]}" -e WORDPRESS_OIDC_USERINFO_URL=https://idp.example.org/userinfo -e WORDPRESS_OIDC_LOGOUT_URL=https://idp.example.org/end-session
    _expect oidc_settings_set $'OIDC_CLIENT_SCOPE=\'openid groups\'\nOIDC_LOGIN_TYPE=\'auto\'\nOIDC_CREATE_IF_DOES_NOT_EXIST=false\nOIDC_LINK_EXISTING_USERS=true\nOIDC_ENABLE_PKCE=false\nOIDC_ALLOW_INTERNAL_IDP=true\nOIDC_LOADER=registered' \
        "${OIDC_BASE[@]}" "${OIDC_ENDPOINTS[@]}" -e "WORDPRESS_OIDC_SCOPE=openid groups" -e WORDPRESS_OIDC_LOGIN_TYPE=auto -e WORDPRESS_OIDC_CREATE_USER=false -e WORDPRESS_OIDC_LINK_BY_EMAIL=true -e WORDPRESS_OIDC_PKCE=false -e WORDPRESS_OIDC_ALLOW_INTERNAL_IDP=true
    _expect oidc_issuer_as_configured_without_discovery $'OIDC_ISSUER=\'http://127.0.0.1:9/\'\nOIDC_LOADER=registered' \
        "${OIDC_BASE[@]}" "${OIDC_ENDPOINTS[@]}" -e WORDPRESS_OIDC_ISSUER=http://127.0.0.1:9/
    _expect oidc_uppercase_scheme_accepted $'OIDC_ENDPOINT_LOGIN_URL=\'HTTPS://idp.example.org/authorize\'\nOIDC_LOADER=registered' \
        "${OIDC_BASE[@]}" -e WORDPRESS_OIDC_LOGIN_URL=HTTPS://idp.example.org/authorize -e WORDPRESS_OIDC_TOKEN_URL=https://idp.example.org/token -e WORDPRESS_OIDC_JWKS_URL=https://idp.example.org/jwks
    _expect oidc_login_type_invalid_keeps_button $'OIDC_LOGIN_TYPE=\'button\'\nWORDPRESS_OIDC_LOGIN_TYPE=sometimes is neither button nor auto, using button' \
        "${OIDC_BASE[@]}" "${OIDC_ENDPOINTS[@]}" -e WORDPRESS_OIDC_LOGIN_TYPE=sometimes
    _expect oidc_client_id_without_secret_stays_off $'WORDPRESS_OIDC_CLIENT_SECRET_FILE is not set or names no readable file with a secret, OpenID Connect stays off\nOIDC_CLIENT_ID=undefined\nOIDC_LOADER=none' \
        -e WORDPRESS_OIDC_CLIENT_ID=wordpress "${OIDC_ENDPOINTS[@]}"
    _expect oidc_secret_file_unreadable_stays_off $'WORDPRESS_OIDC_CLIENT_SECRET_FILE is not set or names no readable file with a secret, OpenID Connect stays off\nOIDC_LOADER=none' \
        -e WORDPRESS_OIDC_CLIENT_ID=wordpress -e WORDPRESS_OIDC_CLIENT_SECRET_FILE=/run/secrets/missing "${OIDC_ENDPOINTS[@]}"
    _expect oidc_without_endpoints_stays_off $'WORDPRESS_OIDC_LOGIN_URL is not set and WORDPRESS_OIDC_ISSUER gives no discovery document with it, OpenID Connect stays off\nOIDC_CLIENT_ID=undefined\nOIDC_LOADER=none' \
        "${OIDC_BASE[@]}"
    _expect oidc_endpoint_no_http_address_stays_off $'WORDPRESS_OIDC_LOGIN_URL=javascript:alert(1) is no http or https address, OpenID Connect stays off\nOIDC_CLIENT_ID=undefined\nOIDC_LOADER=none' \
        "${OIDC_BASE[@]}" -e WORDPRESS_OIDC_LOGIN_URL=javascript:alert\(1\) -e WORDPRESS_OIDC_TOKEN_URL=https://idp.example.org/token
    _expect oidc_scope_without_openid_stays_off $'WORDPRESS_OIDC_SCOPE=email profile is no list of scopes separated by spaces with openid in it, OpenID Connect stays off\nOIDC_CLIENT_ID=undefined\nOIDC_LOADER=none' \
        "${OIDC_BASE[@]}" "${OIDC_ENDPOINTS[@]}" -e "WORDPRESS_OIDC_SCOPE=email profile"
    _expect oidc_issuer_no_http_address_stays_off $'WORDPRESS_OIDC_ISSUER=idp.example.org is no http or https address, OpenID Connect stays off\nOIDC_CLIENT_ID=undefined\nOIDC_LOADER=none' \
        "${OIDC_BASE[@]}" -e WORDPRESS_OIDC_ISSUER=idp.example.org
    _expect oidc_issuer_unreachable_stays_off $'WORDPRESS_OIDC_ISSUER: http://127.0.0.1:9/.well-known/openid-configuration did not answer with a discovery document within 5 seconds\nOIDC_CLIENT_ID=undefined\nOIDC_LOADER=none' \
        "${OIDC_BASE[@]}" -e WORDPRESS_OIDC_ISSUER=http://127.0.0.1:9/

    _expect oidc_jwks_missing_stays_off $'WORDPRESS_OIDC_JWKS_URL is not set and WORDPRESS_OIDC_ISSUER gives no discovery document with it, OpenID Connect stays off\nOIDC_CLIENT_ID=undefined\nOIDC_LOADER=none' \
        "${OIDC_BASE[@]}" "${OIDC_REQUIRED[@]}"
    _expect oidc_discovery_ttl_invalid_keeps_default $'WORDPRESS_OIDC_DISCOVERY_TTL=soon is no positive number of seconds, using 3600' \
        "${OIDC_BASE[@]}" -e WORDPRESS_OIDC_ISSUER=https://127.0.0.1:9/ -e WORDPRESS_OIDC_DISCOVERY_TTL=soon
    _expect oidc_discovery_timeout_in_log $'WORDPRESS_OIDC_ISSUER: https://127.0.0.1:9/.well-known/openid-configuration did not answer with a discovery document within 2 seconds' \
        "${OIDC_BASE[@]}" -e WORDPRESS_OIDC_ISSUER=https://127.0.0.1:9/ -e WORDPRESS_OIDC_DISCOVERY_TIMEOUT=2
    _expect oidc_http_issuer_warned $'WORDPRESS_OIDC_ISSUER=http://127.0.0.1:9/ is an http address: the client secret and the tokens travel unencrypted' \
        "${OIDC_BASE[@]}" -e WORDPRESS_OIDC_ISSUER=http://127.0.0.1:9/
    _expect oidc_other_copy_none $'OIDC_OTHER_COPY=none' "${OIDC_BASE[@]}" "${OIDC_ENDPOINTS[@]}"
    _expect oidc_other_copy_active $'OIDC_OTHER_COPY=active' "${OIDC_BASE[@]}" "${OIDC_ENDPOINTS[@]}" -e PROBE_ACTIVE_PLUGINS=akismet/akismet.php,daggerhart-openid-connect-generic/openid-connect-generic.php
    _expect oidc_secret_masked_in_every_form $'MASK_FORMS=3\nMASK_LEFT=nothing\nMASK_MASKED=3'
    _expect oidc_host_header_gets_the_port_of_the_token_request $'HOST_token=idp:9000\nHOST_refresh=idp:9000\nHOST_userinfo=idp\nHOST_no_port=idp\nHOST_other_host=other'

    # a request that does not need the endpoints never asks the issuer
    OUTPUT=$(_probe "${OIDC_BASE[@]}" -e WORDPRESS_OIDC_ISSUER=https://127.0.0.1:9/ -e PROBE_SCRIPT=/index.php)
    if grep -q 'did not answer with a discovery document' <<< "${OUTPUT}"; then
        _fail "oidc_discovery_only_on_login_request" "a request for /index.php asked the issuer"
    else
        _pass "oidc_discovery_only_on_login_request"
    fi

    # an issuer that accepts and never answers holds up the first request only
    HANG=$(docker run -i --rm --pull=never "${LABELS[@]}" --entrypoint /usr/bin/php "${IMAGE}" < tests/wp-config-hang-probe.php 2>&1)
    if grep -qx 'FIRST_REQUEST_HOLDS_LOCK=yes' <<< "${HANG}" && grep -qx 'SECOND_REQUEST_WAITED=no' <<< "${HANG}" \
        && grep -qx 'FIRST_REQUEST_STILL_HOLDS_LOCK=yes' <<< "${HANG}" && grep -qx 'OIDC_CLIENT_ID=undefined' <<< "${HANG}"; then
        _pass "oidc_second_request_does_not_wait_for_a_silent_issuer"
    else
        _fail "oidc_second_request_does_not_wait_for_a_silent_issuer" "$(echo ${HANG})"
    fi

    PLUGIN=$(docker run --rm --pull=never "${LABELS[@]}" --entrypoint /usr/bin/php "${IMAGE}" -r 'echo is_file("/app/daggerhart-openid-connect-generic/openid-connect-generic.php") ? "present" : "missing";' 2>&1)
    if [[ "${PLUGIN}" == "present" ]]; then
        _pass "oidc_plugin_in_image"
    else
        _fail "oidc_plugin_in_image" "OpenID Connect Generic Client is ${PLUGIN} in /app"
    fi

    # php-fpm -i reports the values the FastCGI SAPI uses; the CLI forces its own time limits
    _limits() {
        docker run --rm --pull=never "${LABELS[@]}" "$@" "${IMAGE}" -i 2>&1 \
            | sed -n -E 's/^(memory_limit|upload_max_filesize|post_max_size|max_file_uploads|max_execution_time|max_input_time) => ([^ ]+) => .*/\1=\2/p'
    }
    EXPECTED=$'max_execution_time=30\nmax_file_uploads=1000\nmax_input_time=60\nmemory_limit=512M\npost_max_size=100G\nupload_max_filesize=10G'
    DEFAULTS=$(_limits)
    if [[ "${DEFAULTS}" == "${EXPECTED}" ]]; then
        _pass "php_limits_inherited_default"
    else
        _fail "php_limits_inherited_default" "$(echo ${DEFAULTS})"
    fi
    EXPECTED=$'max_execution_time=11\nmax_file_uploads=7\nmax_input_time=12\nmemory_limit=256M\npost_max_size=3G\nupload_max_filesize=2G'
    SET=$(_limits -e MEMORY_LIMIT=256M -e UPLOAD_MAX_FILESIZE=2G -e POST_MAX_SIZE=3G \
        -e MAX_FILE_UPLOADS=7 -e MAX_EXECUTION_TIME=11 -e MAX_INPUT_TIME=12)
    if [[ "${SET}" == "${EXPECTED}" ]]; then
        _pass "php_limits_inherited_from_environment"
    else
        _fail "php_limits_inherited_from_environment" "$(echo ${SET})"
    fi
    # grep reads the whole output: grep -q stops at the first match, php-fpm then dies on SIGPIPE and pipefail fails the check
    SET_CONFIG=$(docker run --rm --pull=never "${LABELS[@]}" -e MAX_CHILDREN=9 "${IMAGE}" -tt 2>&1)
    if grep -q 'pm.max_children = 9$' <<<"${SET_CONFIG}"; then
        _pass "max_children_inherited_from_environment"
    else
        _fail "max_children_inherited_from_environment" "MAX_CHILDREN=9 does not reach pm.max_children"
    fi

    # CVE-2026-109618 and CVE-2026-109619, inherited from mwaeckerlin/php-fpm
    INFO=$(docker run --rm --pull=never "${LABELS[@]}" "${IMAGE}" -i 2>&1)
    if grep -Eiq 'session\.upload_progress\.enabled( => |</td><td class="v">)(Off|0)' <<< "${INFO}"; then
        _pass "session_upload_progress_off"
    else
        _fail "session_upload_progress_off" "$(grep -i 'session.upload_progress.enabled' <<< "${INFO}" || echo 'setting not reported')"
    fi
    CONFIG=$(docker run --rm --pull=never "${LABELS[@]}" "${IMAGE}" -tt 2>&1)
    if grep -Eq 'session\.upload_progress\.enabled\] = (off|no|0)' <<< "${CONFIG}"; then
        _pass "session_upload_progress_locked"
    else
        _fail "session_upload_progress_locked" "the pool does not lock session.upload_progress.enabled off"
    fi
    if grep -Eq 'fatal_error_backtraces\] = (off|no|0)' <<< "${CONFIG}"; then
        _pass "fatal_error_backtraces_locked"
    else
        _fail "fatal_error_backtraces_locked" "the pool does not lock fatal_error_backtraces off"
    fi
fi

echo ""
echo "==> Config contract results: ${PASS} passed, ${FAIL} failed"
if [[ ${FAIL} -gt 0 ]]; then
    echo "==> Failed contracts: ${FAILED_NAMES[*]}"
    exit 1
fi
