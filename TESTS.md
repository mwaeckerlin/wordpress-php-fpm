# Tests

Register of all tests, grouped by kind and sorted by the [FEATURES.md](FEATURES.md) number each test covers. `npm test` runs everything; the guard `tests/docs-contract.sh` fails when a feature has no test entry here or when any test carries a skip marker.

The settings tests run the real `wp-config.php` of the built image with the PHP CLI of the image: `tests/wp-config-probe.php` replaces only `wp-settings.php`, the start of WordPress itself, and prints the constants and the results of the URL filters.

## Image contract

- **F1** `tests/config-contract.sh` › no_default_db_password, no_default_auth_key and the seven other keys and salts — the image sets none of these variables.
- **F1** `tests/config-contract.sh` › wp_config_no_password_fallback — `wp-config.php` has no fixed database password.
- **F2** `tests/image-contract.sh` › no sh, no bash, no busybox, no perl — the shipped image is headless.
- **F3** `tests/config-contract.sh` › debug_default, debug_false, debug_0, debug_off, debug_no — debug is off without a value and with every value that means off.
- **F3** `tests/config-contract.sh` › debug_true, debug_on, debug_yes, debug_1, debug_display — debug on, no WordPress log file.
- **F3** `tests/config-contract.sh` › debug_log, debug_all — debug on with the WordPress log file.
- **F3** `tests/config-contract.sh` › debug_log_path — a log file path switches debug on and becomes the log destination.
- **F3** `tests/config-contract.sh` › debug_unknown_value_logged — an unknown value leaves debug off and is named in the log.
- **F4** `tests/config-contract.sh` › nginx_host_default — with the default internal host, the REST URL carries the home URL and WP-Cron goes to `wordpress-nginx:8080`.
- **F4** `tests/config-contract.sh` › nginx_host_set — with `NGINX_HOST=web:8081`, the REST URL still carries the home URL and WP-Cron goes to `web:8081`.
- **F5** `tests/config-contract.sh` › disallow_file_mods_default, disallow_file_mods_true — allowed by default, forbidden with `true`.
- **F5** `tests/config-contract.sh` › disallow_file_mods_invalid_keeps_default — an invalid value keeps the default and is named in the log.
- **F6** `tests/config-contract.sh` › memory_limit_default, memory_limit_set — undefined by default, `256M` when set.
- **F6** `tests/config-contract.sh` › memory_limit_invalid_ignored — a value that is no size stays undefined and is named in the log.
- **F7** `tests/config-contract.sh` › php_limits_inherited_default, php_limits_inherited_from_environment, max_children_inherited_from_environment — `php-fpm -i` and `php-fpm -tt` of this image report the defaults of the base image and the values passed with `-e`.
- **F8** `tests/config-contract.sh` › session_upload_progress_off, session_upload_progress_locked, fatal_error_backtraces_locked — `php-fpm -i` reports `session.upload_progress.enabled` Off, and `php-fpm -tt` shows the pool locking it and `fatal_error_backtraces` off.
- **F10** `tests/config-contract.sh` › oidc_off_default — without `WORDPRESS_OIDC_CLIENT_ID` no `OIDC_*` constant is defined and no plugin loader is registered.
- **F10** `tests/config-contract.sh` › oidc_explicit_endpoints_with_defaults — with a client id, a secret file and the five endpoints, every `OIDC_*` constant carries its value, the secret equals the content of its file, scope, login type, user creation, linking and PKCE have their defaults, and the loader is registered.
- **F10** `tests/config-contract.sh` › oidc_settings_set — scope, login type `auto`, no user creation, linking by email, no PKCE and the internal identity provider reach the constants.
- **F10** `tests/config-contract.sh` › oidc_issuer_as_configured_without_discovery — without a discovery document the issuer expected in ID tokens is the configured `WORDPRESS_OIDC_ISSUER`.
- **F10** `tests/config-contract.sh` › oidc_login_type_invalid_keeps_button — an unknown login type keeps `button` and is named in the log.
- **F10** `tests/config-contract.sh` › oidc_client_id_without_secret_stays_off, oidc_secret_file_unreadable_stays_off — a missing or unreadable secret file leaves OpenID Connect off and is named in the log.
- **F10** `tests/config-contract.sh` › oidc_without_endpoints_stays_off, oidc_endpoint_no_http_address_stays_off, oidc_issuer_no_http_address_stays_off — a missing login address and an address that is no http or https address leave OpenID Connect off and are named in the log.
- **F10** `tests/config-contract.sh` › oidc_scope_without_openid_stays_off — a scope without `openid` leaves OpenID Connect off and is named in the log.
- **F10** `tests/config-contract.sh` › oidc_issuer_unreachable_stays_off — an issuer that answers no discovery document is named in the log and leaves OpenID Connect off.
- **F10** `tests/config-contract.sh` › oidc_jwks_missing_stays_off — without a JWKS address OpenID Connect stays off and the log names the variable.
- **F10** `tests/config-contract.sh` › oidc_discovery_ttl_invalid_keeps_default, oidc_discovery_timeout_in_log — an invalid number of seconds keeps its default and is named; the timeout appears in the log line of a failed discovery.
- **F10** `tests/config-contract.sh` › oidc_http_issuer_warned — an `http://` issuer is named in the log with its consequence.
- **F10** `tests/config-contract.sh` › oidc_discovery_only_on_login_request — a request for `/index.php` never asks the issuer.
- **F10** `tests/config-contract.sh` › oidc_second_request_does_not_wait_for_a_silent_issuer — with an issuer that accepts the connection and never answers, the first request holds the lock of the refresh and the second request loads `wp-config.php` in less than 1.5 seconds without OpenID Connect while the first one still waits (`tests/wp-config-hang-probe.php`).
- **F11** `tests/config-contract.sh` › oidc_secret_masked_in_every_form — a secret with `& " < > '` and an entity, printed raw, through `esc_attr()` and through `htmlspecialchars()`, is masked in all three forms.
- **F10** `tests/config-contract.sh` › oidc_host_header_gets_the_port_of_the_token_request — the Host header of the token and refresh request gets the port of the token address; the userinfo request, a token address without port and another host stay as they are.
- **F11** `tests/config-contract.sh` › oidc_other_copy_none, oidc_other_copy_active — a plugin list with `openid-connect-generic.php` in any folder is found as an active copy.
- **F11** `tests/e2e-oidc/test_oidc.py` › test_client_secret_is_printed_nowhere of `mwaeckerlin/wordpress` — the settings page shows the secret masked; no row of the options table holds it.
- **F11** `tests/config-contract.sh` › oidc_plugin_in_image — the plugin file exists in `/app` of the built image.
- **F10, F11** The discovery of the endpoints and the plugin at work run in the end-to-end suite of mwaeckerlin/wordpress, `tests/e2e-oidc/`.

## Tooling

`tests/image-check.sh` builds the image under a tag of its own for this checkout (`tests/docker-compose.yml`), runs the image contract or the config contract against it under the lock of the checkout and removes the tag; the probes of the contracts carry the owner label of the checkout, and an absent interpreter counts only with status 127. `tests/stack-ownership.sh` (`npm run test:ownership`) checks this against a fake `docker`, including the failed build, the failed removal of the tag and the held lock, and `tests/unprivileged-contract.sh` (`npm run test:unprivileged`) checks that every helper runs unprivileged.

## Workflow contract

- **F9** `tests/workflow-contract.sh` of `mwaeckerlin/scratch` — the reusable workflow selects exactly the images a repository publishes; this repository calls it from `.github/workflows/docker.yml`.

## End-to-end

The combination with mwaeckerlin/wordpress-nginx and a database runs in the end-to-end suite of mwaeckerlin/wordpress, `tests/e2e/`, which installs WordPress, logs in and recreates the containers on the same volumes.
