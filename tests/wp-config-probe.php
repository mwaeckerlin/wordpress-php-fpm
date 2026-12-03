<?php
// Loads /app/wp-config.php of the image with an empty wp-settings.php and prints what it defines and registers.
// Usage: docker run -i --rm --entrypoint /usr/bin/php [-e VAR=value ...] IMAGE < tests/wp-config-probe.php

$probe_root = sys_get_temp_dir() . '/wp-probe/';
@mkdir($probe_root);
file_put_contents($probe_root . 'wp-settings.php', "<?php\n");
define('ABSPATH', $probe_root);

$probe_filters = [];

function add_filter($tag, $callback, $priority = 10, $accepted_args = 1)
{
    $GLOBALS['probe_filters'][$tag][$priority][] = [$callback, $accepted_args];
}

function apply_filters($tag, $value, ...$args)
{
    $by_priority = $GLOBALS['probe_filters'][$tag] ?? [];
    ksort($by_priority);
    foreach ($by_priority as $callbacks) {
        foreach ($callbacks as [$callback, $accepted_args]) {
            $value = call_user_func_array($callback, array_slice(array_merge([$value], $args), 0, $accepted_args));
        }
    }
    return $value;
}

// WordPress functions the OpenID Connect part of wp-config.php calls after WordPress is loaded
function get_option($name, $default = false)
{
    return $name === 'active_plugins' ? array_filter(explode(',', (string) getenv('PROBE_ACTIVE_PLUGINS'))) : $default;
}

function is_multisite()
{
    return false;
}

// WordPress encodes & < > " ' in an attribute and leaves an entity that stands there already
function esc_attr($text)
{
    return htmlspecialchars($text, ENT_QUOTES, 'UTF-8', false);
}

$_SERVER['SCRIPT_NAME'] = getenv('PROBE_SCRIPT') ?: '/wp-login.php';

require '/app/wp-config.php';

$home = defined('WP_HOME') && WP_HOME !== '' ? WP_HOME : 'http://localhost';
$request = apply_filters('http_request_args', [], 'http://localhost/wp-cron.php');

echo 'WP_DEBUG=' . var_export(WP_DEBUG, true) . "\n";
echo 'WP_DEBUG_LOG=' . var_export(WP_DEBUG_LOG, true) . "\n";
echo 'DISALLOW_FILE_MODS=' . var_export(DISALLOW_FILE_MODS, true) . "\n";
echo 'WP_MEMORY_LIMIT=' . (defined('WP_MEMORY_LIMIT') ? var_export(WP_MEMORY_LIMIT, true) : 'undefined') . "\n";
echo 'rest_url=' . apply_filters('rest_url', rtrim($home, '/') . '/wp-json/') . "\n";
echo 'self_call=' . ($request['url'] ?? 'http://localhost/wp-cron.php') . "\n";

foreach (['OIDC_CLIENT_ID', 'OIDC_CLIENT_SCOPE', 'OIDC_LOGIN_TYPE', 'OIDC_ENDPOINT_LOGIN_URL', 'OIDC_ENDPOINT_TOKEN_URL',
          'OIDC_ENDPOINT_USERINFO_URL', 'OIDC_ENDPOINT_LOGOUT_URL', 'OIDC_ENDPOINT_JWKS_URL',
          'OIDC_CREATE_IF_DOES_NOT_EXIST', 'OIDC_LINK_EXISTING_USERS', 'OIDC_ENABLE_PKCE', 'OIDC_ALLOW_INTERNAL_IDP', 'OIDC_ISSUER'] as $name) {
    echo $name . '=' . (defined($name) ? var_export(constant($name), true) : 'undefined') . "\n";
}
// the secret is compared with its file and never printed
$secret_file = getenv('WORDPRESS_OIDC_CLIENT_SECRET_FILE');
echo 'OIDC_CLIENT_SECRET=' . (!defined('OIDC_CLIENT_SECRET') ? 'undefined'
    : (OIDC_CLIENT_SECRET === rtrim((string) file_get_contents($secret_file), "\r\n") ? 'the content of the file' : 'another value')) . "\n";
echo 'OIDC_LOADER=' . (isset($GLOBALS['wp_filter']['muplugins_loaded'][10]['wp_oidc_load']) ? 'registered' : 'none') . "\n";
// a secret with every character that an attribute encodes, in the three forms the settings page may print it
$secret = 'a&b"c<d>e\'f&amp;g';
$forms = [$secret, esc_attr($secret), htmlspecialchars($secret, ENT_QUOTES)];
$masked = wp_oidc_mask_secret('<input value="' . $forms[1] . '"> ' . $forms[0] . ' ' . $forms[2], $secret);
echo 'MASK_FORMS=' . count(array_unique($forms)) . "\n";
echo 'MASK_LEFT=' . (array_filter($forms, fn($form) => strpos($masked, $form) !== false) ? 'a form of the secret' : 'nothing') . "\n";
echo 'MASK_MASKED=' . substr_count($masked, '********') . "\n";
echo 'OIDC_OTHER_COPY=' . (wp_oidc_other_copy_active() ? 'active' : 'none') . "\n";
foreach (['token' => ['get-authentication-token', 'idp', 'http://idp:9000/token'],
          'refresh' => ['refresh-token', 'idp', 'http://idp:9000/token'],
          'userinfo' => ['get-userinfo', 'idp', 'http://idp:9000/token'],
          'no_port' => ['get-authentication-token', 'idp', 'http://idp/token'],
          'other_host' => ['get-authentication-token', 'other', 'http://idp:9000/token']] as $name => [$operation, $host, $url]) {
    echo 'HOST_' . $name . '=' . wp_oidc_host_header(['headers' => ['Host' => $host]], $operation, $url)['headers']['Host'] . "\n";
}
