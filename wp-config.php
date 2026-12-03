<?php
// WordPress configuration driven by environment variables (headless, no shell).

$db_name = getenv('WORDPRESS_DB_NAME') ?: 'wordpress';
$db_user = getenv('WORDPRESS_DB_USER') ?: 'wordpress';
// no default password: without WORDPRESS_DB_PASSWORD the connection fails at
// once instead of coming up on a publicly known credential
$db_password = (string) getenv('WORDPRESS_DB_PASSWORD');
$db_host_raw = getenv('WORDPRESS_DB_HOST') ?: 'mysql';
$db_port = getenv('WORDPRESS_DB_PORT') ?: '3306';
$db_host = (strpos($db_host_raw, ':') === false) ? ($db_host_raw . ':' . $db_port) : $db_host_raw;
$db_charset = getenv('WORDPRESS_DB_CHARSET') ?: 'utf8mb4';
$db_collate = getenv('WORDPRESS_DB_COLLATE') ?: '';

define('DB_NAME', $db_name);
define('DB_USER', $db_user);
define('DB_PASSWORD', $db_password);
define('DB_HOST', $db_host);
define('DB_CHARSET', $db_charset);
define('DB_COLLATE', $db_collate);

// an invalid value is logged and the default stays, so a typo never switches a setting silently
function wp_env_flag($name, $default)
{
    $value = getenv($name);
    if ($value === false || $value === '') {
        return $default;
    }
    $flag = filter_var($value, FILTER_VALIDATE_BOOLEAN, FILTER_NULL_ON_FAILURE);
    if ($flag === null) {
        error_log($name . '=' . $value . ' is neither true nor false, using ' . var_export($default, true));
        return $default;
    }
    return $flag;
}

// enforce direct FS writes to avoid FTP prompts
define('FS_METHOD', 'direct');

// false lets the administrator install and update plugins, themes and language packs
define('DISALLOW_FILE_MODS', wp_env_flag('WORDPRESS_DISALLOW_FILE_MODS', false));

$memory_limit = getenv('WORDPRESS_MEMORY_LIMIT');
if ($memory_limit !== false && $memory_limit !== '') {
    if (preg_match('/^[0-9]+[KMG]?$/i', $memory_limit)) {
        define('WP_MEMORY_LIMIT', $memory_limit);
    } else {
        error_log('WORDPRESS_MEMORY_LIMIT=' . $memory_limit . ' is no size such as 256M, WordPress keeps its own limit');
    }
}

$table_prefix = getenv('WORDPRESS_TABLE_PREFIX') ?: 'wp_';

// Secrets: prefer env, otherwise load/persist from wp-secrets.php (generated on first run).
$secrets_file = __DIR__ . '/wp-secrets/wp-secrets.php';

if (file_exists($secrets_file)) {

    require_once $secrets_file;

} else {

    $secret_map = [
        'AUTH_KEY' => 'WORDPRESS_AUTH_KEY',
        'SECURE_AUTH_KEY' => 'WORDPRESS_SECURE_AUTH_KEY',
        'LOGGED_IN_KEY' => 'WORDPRESS_LOGGED_IN_KEY',
        'NONCE_KEY' => 'WORDPRESS_NONCE_KEY',
        'AUTH_SALT' => 'WORDPRESS_AUTH_SALT',
        'SECURE_AUTH_SALT' => 'WORDPRESS_SECURE_AUTH_SALT',
        'LOGGED_IN_SALT' => 'WORDPRESS_LOGGED_IN_SALT',
        'NONCE_SALT' => 'WORDPRESS_NONCE_SALT',
    ];

    foreach ($secret_map as $const => $env_var) {
        if (defined($const)) {
            continue;
        }
        $env_val = getenv($env_var);
        if ($env_val !== false && $env_val !== '') {
            define($const, $env_val);
        } else {
            $generated = base64_encode(random_bytes(48));
            define($const, $generated);
        }
    }

    $data = "<?php\n";
    foreach (array_keys($secret_map) as $const) {
        $data .= "define('" . $const . "', " . var_export(constant($const), true) . ");\n";
    }
    // best-effort persist; ignore failures if volume is read-only
    @file_put_contents($secrets_file, $data);
}

// Optional: site URLs, internal routing, and debug flags.
// NGINX_HOST: internal hostname:port for container-to-container requests (e.g., wordpress-nginx:8080)
// Used to route REST API, WP-Cron, and other self-referencing requests through Docker container network.
if ($nginx_host = getenv('NGINX_HOST')) {
    define('NGINX_INTERNAL_HOST', $nginx_host);
}

if ($home = getenv('WORDPRESS_HOME')) {
    define('WP_HOME', $home);
}
if ($siteurl = getenv('WORDPRESS_SITEURL')) {
    define('WP_SITEURL', $siteurl);
}
$debug_mode = getenv('WORDPRESS_DEBUG');
$debug_log_path = getenv('WORDPRESS_DEBUG_LOG');

$wp_debug = false;
$wp_debug_log = false;

if (!($debug_mode === false || $debug_mode === '' || strtolower($debug_mode) === 'false' || $debug_mode === '0')) {
    switch (strtolower($debug_mode)) {
        case 'true':
        case 'on':
        case 'yes':
        case '1':
        case 'display':
            $wp_debug = true;
            break;
        case 'log':
        case 'all':
            $wp_debug = true;
            $wp_debug_log = true;
            break;
        default:
            $wp_debug = wp_env_flag('WORDPRESS_DEBUG', false);
    }
}

if ($debug_log_path !== false && $debug_log_path !== '') {
    // Allow overriding the debug log destination, e.g. wp-content/logs/debug.log
    $wp_debug = true;  // Auto-enable debug when log path is explicitly set
    $wp_debug_log = $debug_log_path;
}

define('WP_DEBUG', $wp_debug);
define('WP_DEBUG_LOG', $wp_debug_log);
// Errors are never shown to the client: the mwaeckerlin/php-fpm base forces
// php_admin_flag[display_errors]=off, which ini_set() cannot override. Debug
// output goes to the container log (WORDPRESS_DEBUG=true) or the WP debug log
// (WORDPRESS_DEBUG=log).
define('WP_DEBUG_DISPLAY', false);

// OpenID Connect login. WORDPRESS_OIDC_CLIENT_ID switches it on: OpenID Connect Generic Client,
// shipped in /app outside the wp-content volume, is then loaded before the other plugins; it reads
// the constants defined here and shows them as fixed on its settings page. A missing or invalid
// value is logged and leaves OpenID Connect off, so the normal login always works.
function wp_oidc_url($value)
{
    if (!is_string($value)) {
        return false;
    }
    $parts = parse_url($value);
    return is_array($parts) && isset($parts['host']) && in_array(strtolower($parts['scheme'] ?? ''), ['http', 'https'], true);
}

// a positive whole number of seconds from the environment; anything else is logged and the default stays
function wp_oidc_seconds($name, $default)
{
    $value = getenv($name);
    if ($value === false || $value === '') {
        return $default;
    }
    if (!ctype_digit($value) || (int) $value < 1) {
        error_log($name . '=' . $value . ' is no positive number of seconds, using ' . $default);
        return $default;
    }
    return (int) $value;
}

// logs a message once per period, however many requests meet its cause
function wp_oidc_log_once($key, $message, $period)
{
    $marker = sys_get_temp_dir() . '/wp-oidc-logged-' . md5($key);
    if (is_file($marker) && time() - filemtime($marker) < $period) {
        return;
    }
    @touch($marker);
    error_log($message);
}

// only the requests that need the endpoints refresh the discovery document
function wp_oidc_login_request()
{
    $script = basename($_SERVER['SCRIPT_NAME'] ?? '');
    if ($script === 'admin-ajax.php') {
        return ($_REQUEST['action'] ?? '') === 'openid-connect-authorize';
    }
    if ($script === 'options-general.php') {
        return ($_GET['page'] ?? '') === 'openid-connect-generic-settings';
    }
    return $script === 'wp-login.php';
}

// seconds a failed refresh of the discovery document waits before the next attempt
const WP_OIDC_DISCOVERY_RETRY = 60;

// The cached document serves while it is fresh and, stale, on every request that does not
// need the endpoints. A request that does takes the lock without waiting; the others use the
// stale copy. A failed refresh is not tried again for WP_OIDC_DISCOVERY_RETRY seconds.
function wp_oidc_discover($issuer, $ttl, $timeout)
{
    $base = sys_get_temp_dir() . '/wp-oidc-discovery-' . md5($issuer);
    $cached = is_file($base . '.json') ? json_decode((string) file_get_contents($base . '.json'), true) : null;
    $cached = is_array($cached) ? $cached : null;
    if ($cached !== null && time() - filemtime($base . '.json') < $ttl) {
        return $cached;
    }
    if (!wp_oidc_login_request()) {
        return $cached;
    }
    if (is_file($base . '.failed') && time() - filemtime($base . '.failed') < WP_OIDC_DISCOVERY_RETRY) {
        return $cached;
    }
    $lock = @fopen($base . '.lock', 'c');
    if ($lock === false || !flock($lock, LOCK_EX | LOCK_NB)) {
        return $cached;
    }
    $address = rtrim($issuer, '/') . '/.well-known/openid-configuration';
    $previous = ini_set('default_socket_timeout', (string) $timeout);
    $body = @file_get_contents($address, false, stream_context_create(['http' => ['timeout' => $timeout, 'follow_location' => 0]]));
    ini_set('default_socket_timeout', (string) $previous);
    $document = is_string($body) ? json_decode($body, true) : null;
    if (is_array($document)) {
        @file_put_contents($base . '.tmp', $body);
        @rename($base . '.tmp', $base . '.json');
        @unlink($base . '.failed');
    } else {
        @touch($base . '.failed');
        error_log('WORDPRESS_OIDC_ISSUER: ' . $address . ' did not answer with a discovery document within ' . $timeout . ' seconds');
    }
    flock($lock, LOCK_UN);
    fclose($lock);
    return is_array($document) ? $document : $cached;
}

// the plugin of the image stays unloaded where the site runs its own copy, which would declare the same classes
function wp_oidc_other_copy_active()
{
    $active = (array) get_option('active_plugins', []);
    $network = is_multisite() ? array_keys((array) get_site_option('active_sitewide_plugins', [])) : [];
    foreach (array_merge($active, $network) as $plugin) {
        if (basename((string) $plugin) === 'openid-connect-generic.php') {
            return true;
        }
    }
    return false;
}

// The settings page prints the client secret through esc_attr() in the value of its field. The
// secret is replaced as it is and in the forms that esc_attr() and htmlspecialchars() give it, so a
// secret with & < > " or ' is masked too.
function wp_oidc_mask_secret($page, $secret)
{
    return str_replace(array_unique([$secret, esc_attr($secret), htmlspecialchars($secret, ENT_QUOTES)]), '********', $page);
}

// the plugin sends the host name of the token endpoint as Host header and drops its port, so an
// identity provider on a port builds the issuer of the ID token without it and WordPress refuses the token
function wp_oidc_host_header($request, $operation, $token_url)
{
    $parts = parse_url($token_url);
    if (in_array($operation, ['get-authentication-token', 'refresh-token'], true)
        && isset($parts['port'], $request['headers']['Host']) && $request['headers']['Host'] === $parts['host']) {
        $request['headers']['Host'] .= ':' . $parts['port'];
    }
    return $request;
}

function wp_oidc_settings()
{
    $client_id = getenv('WORDPRESS_OIDC_CLIENT_ID');
    if ($client_id === false || $client_id === '') {
        return null;
    }
    $secret_file = getenv('WORDPRESS_OIDC_CLIENT_SECRET_FILE');
    $secret = ($secret_file === false || $secret_file === '') ? false : @file_get_contents($secret_file);
    $secret = is_string($secret) ? rtrim($secret, "\r\n") : '';
    if ($secret === '') {
        error_log('WORDPRESS_OIDC_CLIENT_SECRET_FILE is not set or names no readable file with a secret, OpenID Connect stays off');
        return null;
    }
    $endpoints = [
        'OIDC_ENDPOINT_LOGIN_URL' => ['WORDPRESS_OIDC_LOGIN_URL', 'authorization_endpoint'],
        'OIDC_ENDPOINT_TOKEN_URL' => ['WORDPRESS_OIDC_TOKEN_URL', 'token_endpoint'],
        'OIDC_ENDPOINT_USERINFO_URL' => ['WORDPRESS_OIDC_USERINFO_URL', 'userinfo_endpoint'],
        'OIDC_ENDPOINT_LOGOUT_URL' => ['WORDPRESS_OIDC_LOGOUT_URL', 'end_session_endpoint'],
        'OIDC_ENDPOINT_JWKS_URL' => ['WORDPRESS_OIDC_JWKS_URL', 'jwks_uri'],
    ];
    $issuer = getenv('WORDPRESS_OIDC_ISSUER');
    $discovered = [];
    if ($issuer !== false && $issuer !== '') {
        if (!wp_oidc_url($issuer)) {
            error_log('WORDPRESS_OIDC_ISSUER=' . $issuer . ' is no http or https address, OpenID Connect stays off');
            return null;
        }
        $ttl = wp_oidc_seconds('WORDPRESS_OIDC_DISCOVERY_TTL', 3600);
        if (parse_url($issuer, PHP_URL_SCHEME) === 'http') {
            wp_oidc_log_once('http-issuer', 'WORDPRESS_OIDC_ISSUER=' . $issuer . ' is an http address: the client secret and the tokens travel unencrypted', $ttl);
        }
        $discovered = wp_oidc_discover($issuer, $ttl, wp_oidc_seconds('WORDPRESS_OIDC_DISCOVERY_TIMEOUT', 5)) ?: [];
    }
    $settings = [];
    foreach ($endpoints as $constant => [$variable, $key]) {
        $value = getenv($variable);
        $value = ($value !== false && $value !== '') ? $value : ($discovered[$key] ?? '');
        if ($value !== '' && !wp_oidc_url($value)) {
            // a value that is no string stands in the message as its type
            $value = is_string($value) ? $value : gettype($value);
            error_log($variable . '=' . $value . ' is no http or https address, OpenID Connect stays off');
            return null;
        }
        $settings[$constant] = $value;
    }
    // without the keys the plugin takes the ID token as it comes, unsigned
    foreach (['OIDC_ENDPOINT_LOGIN_URL' => 'WORDPRESS_OIDC_LOGIN_URL', 'OIDC_ENDPOINT_TOKEN_URL' => 'WORDPRESS_OIDC_TOKEN_URL',
              'OIDC_ENDPOINT_JWKS_URL' => 'WORDPRESS_OIDC_JWKS_URL'] as $constant => $variable) {
        if ($settings[$constant] === '') {
            // a request that may not fetch the discovery document finds none until a login page did
            wp_oidc_log_once($variable, $variable . ' is not set and WORDPRESS_OIDC_ISSUER gives no discovery document with it, OpenID Connect stays off', WP_OIDC_DISCOVERY_RETRY);
            return null;
        }
    }
    $scope = getenv('WORDPRESS_OIDC_SCOPE');
    $scope = ($scope === false || $scope === '') ? 'openid email profile' : $scope;
    if (!preg_match('/^[A-Za-z0-9_:.\/-]+( [A-Za-z0-9_:.\/-]+)*$/', $scope) || !in_array('openid', explode(' ', $scope), true)) {
        error_log('WORDPRESS_OIDC_SCOPE=' . $scope . ' is no list of scopes separated by spaces with openid in it, OpenID Connect stays off');
        return null;
    }
    $login_type = getenv('WORDPRESS_OIDC_LOGIN_TYPE');
    $login_type = ($login_type === false || $login_type === '') ? 'button' : $login_type;
    if (!in_array($login_type, ['button', 'auto'], true)) {
        error_log('WORDPRESS_OIDC_LOGIN_TYPE=' . $login_type . ' is neither button nor auto, using button');
        $login_type = 'button';
    }
    $settings['OIDC_CLIENT_ID'] = $client_id;
    $settings['OIDC_CLIENT_SECRET'] = $secret;
    $settings['OIDC_CLIENT_SCOPE'] = $scope;
    $settings['OIDC_LOGIN_TYPE'] = $login_type;
    $settings['OIDC_CREATE_IF_DOES_NOT_EXIST'] = wp_env_flag('WORDPRESS_OIDC_CREATE_USER', true);
    $settings['OIDC_LINK_EXISTING_USERS'] = wp_env_flag('WORDPRESS_OIDC_LINK_BY_EMAIL', false);
    $settings['OIDC_ENABLE_PKCE'] = wp_env_flag('WORDPRESS_OIDC_PKCE', true);
    $settings['OIDC_ALLOW_INTERNAL_IDP'] = wp_env_flag('WORDPRESS_OIDC_ALLOW_INTERNAL_IDP', false);
    // the issuer the ID tokens name: the one of the discovery document, else the address as configured
    $expected_issuer = is_string($discovered['issuer'] ?? null) ? $discovered['issuer'] : (($issuer !== false) ? $issuer : '');
    if ($expected_issuer !== '') {
        $settings['OIDC_ISSUER'] = $expected_issuer;
    }
    return $settings;
}

function wp_oidc_load()
{
    if (wp_oidc_other_copy_active()) {
        error_log('OpenID Connect Generic Client is active in wp-content/plugins, so the copy of the image stays unloaded; its settings are the WORDPRESS_OIDC_* ones');
        return;
    }
    $plugin = __DIR__ . '/daggerhart-openid-connect-generic/openid-connect-generic.php';
    if (!is_file($plugin)) {
        error_log($plugin . ' does not exist in this image, so OpenID Connect stays off');
        return;
    }
    require $plugin;
    // the settings page of the plugin prints the client secret in the field it shows as fixed
    add_action('admin_init', function () {
        if (($_GET['page'] ?? '') === 'openid-connect-generic-settings') {
            ob_start(function ($page) {
                return wp_oidc_mask_secret($page, OIDC_CLIENT_SECRET);
            });
        }
    });
    // The plugin has no constant for this setting, and it stores the value that its settings page
    // shows when an administrator saves the page; the environment decides, in both directions.
    add_filter('openid-connect-generic-settings', function ($settings) {
        $settings->allow_internal_idp = OIDC_ALLOW_INTERNAL_IDP ? 1 : 0;
        return $settings;
    });
    add_filter('openid-connect-generic-alter-request', function ($request, $operation) {
        return wp_oidc_host_header($request, $operation, OIDC_ENDPOINT_TOKEN_URL);
    }, 10, 2);
    // the plugin schedules its daily cleanup of stale logins on activation, which never happens here
    add_action('init', function () {
        if (!wp_next_scheduled('openid-connect-generic-cron-daily')) {
            if (is_callable(['OpenID_Connect_Generic', 'activation'])) {
                OpenID_Connect_Generic::activation();
            } else {
                wp_oidc_log_once('activation', 'OpenID_Connect_Generic::activation() does not exist in the plugin of this image, so its daily cleanup is not scheduled', 86400);
            }
        }
    });
}

$oidc_settings = wp_oidc_settings();
if ($oidc_settings !== null) {
    foreach ($oidc_settings as $constant => $value) {
        define($constant, $value);
    }
    // WordPress builds its hooks from $wp_filter, so this one exists before wp-settings.php runs
    $GLOBALS['wp_filter']['muplugins_loaded'][10]['wp_oidc_load'] = ['function' => 'wp_oidc_load', 'accepted_args' => 0];
}

if (!empty($_SERVER['HTTP_X_FORWARDED_PROTO']) && $_SERVER['HTTP_X_FORWARDED_PROTO'] === 'https') {
    $_SERVER['HTTPS'] = 'on';
    $_SERVER['SERVER_PORT'] = 443;
}

/* That's all, stop editing! Happy blogging. */
if (!defined('ABSPATH')) {
    define('ABSPATH', __DIR__ . '/');
}

require_once ABSPATH . 'wp-settings.php';

// Internal routing filter: reroute self-calls to the container network.
// - Always reroutes localhost/127.0.0.1 to the internal host (default: wordpress-nginx:8080).
// - Also reroutes WP_HOME / WP_SITEURL targets when set.
$internal_nginx_host = getenv('NGINX_HOST');
if ($internal_nginx_host === false || $internal_nginx_host === '') {
    $internal_nginx_host = 'wordpress-nginx:8080';
}

// Ensure REST URLs use external host for browser requests
add_filter('rest_url', function ($url) use ($internal_nginx_host) {
    // Only fix if URL contains internal nginx host
    if (strpos($url, $internal_nginx_host) !== false) {
        $external_url = '';
        if (defined('WP_HOME') && !empty(WP_HOME)) {
            $external_url = WP_HOME;
        } elseif (defined('WP_SITEURL') && !empty(WP_SITEURL)) {
            $external_url = WP_SITEURL;
        } elseif (!empty($_SERVER['HTTP_HOST'])) {
            $scheme = (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off') ? 'https' : 'http';
            $port = $_SERVER['SERVER_PORT'];
            $port_str = ($port != '80' && $port != '443') ? ':' . $port : '';
            $external_url = $scheme . '://' . $_SERVER['HTTP_HOST'] . $port_str;
        }

        if (!empty($external_url)) {
            // Replace the full internal URL with external URL
            $url = str_replace('http://' . $internal_nginx_host, rtrim($external_url, '/'), $url);
            $url = str_replace('https://' . $internal_nginx_host, rtrim($external_url, '/'), $url);
        }
    }
    return $url;
}, 999); // High priority to run last

function wp_internal_reroute_url($url, $internal_host)
{
    $parsed = parse_url($url);
    if ($parsed === false || !isset($parsed['host'])) {
        return $url;
    }

    $host = strtolower($parsed['host']);
    $scheme = isset($parsed['scheme']) ? $parsed['scheme'] : 'http';
    $path = isset($parsed['path']) ? $parsed['path'] : '';
    $query = isset($parsed['query']) ? '?' . $parsed['query'] : '';

    $should_reroute = ($host === 'localhost' || $host === '127.0.0.1');

    if (!$should_reroute) {
        $external_urls = array();
        if (defined('WP_HOME')) {
            $external_urls[] = WP_HOME;
        }
        if (defined('WP_SITEURL')) {
            $external_urls[] = WP_SITEURL;
        }

        foreach ($external_urls as $external_url) {
            if (!empty($external_url) && strpos($url, $external_url) === 0) {
                $should_reroute = true;
                break;
            }
        }
    }

    if ($should_reroute) {
        return $scheme . '://' . $internal_host . $path . $query;
    }

    return $url;
}

add_filter('http_request_args', function ($args, $url) use ($internal_nginx_host) {
    $new_url = wp_internal_reroute_url($url, $internal_nginx_host);
    if ($new_url !== $url) {
        $args['url'] = $new_url;
        $args['sslverify'] = false; // Same container network
    }
    return $args;
}, 10, 2);

// Ensure REST URLs themselves are generated with the internal host to avoid localhost targets.
add_filter('rest_url', function ($url) use ($internal_nginx_host) {
    return wp_internal_reroute_url($url, $internal_nginx_host);
});
