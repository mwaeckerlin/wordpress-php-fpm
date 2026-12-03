<?php
// A request that waits for an identity provider which accepts the connection and never answers
// holds up no second request: the first request of a child process takes the lock of the discovery
// refresh, and the second request of this process loads wp-config.php without waiting for it.
// Usage: docker run -i --rm --entrypoint /usr/bin/php IMAGE < tests/wp-config-hang-probe.php

$server = stream_socket_server('tcp://127.0.0.1:0');
$port = (int) substr(strrchr(stream_socket_get_name($server, false), ':'), 1);
$issuer = 'http://127.0.0.1:' . $port . '/';
$environment = [
    'WORDPRESS_OIDC_CLIENT_ID' => 'wordpress',
    'WORDPRESS_OIDC_CLIENT_SECRET_FILE' => '/etc/hostname',
    'WORDPRESS_OIDC_ISSUER' => $issuer,
    // the first request waits longer than the second needs on a loaded machine
    'WORDPRESS_OIDC_DISCOVERY_TIMEOUT' => '20',
];
foreach ($environment as $name => $value) {
    putenv($name . '=' . $value);
}

$request = <<<'PHP'
$root = sys_get_temp_dir() . '/wp-probe-child/';
@mkdir($root);
file_put_contents($root . 'wp-settings.php', "<?php\n");
define('ABSPATH', $root);
$_SERVER['SCRIPT_NAME'] = '/wp-login.php';
function add_filter() {}
require '/app/wp-config.php';
PHP;

$first = proc_open([PHP_BINARY, '-r', $request], [['pipe', 'r'], ['file', '/dev/null', 'w'], ['file', '/dev/null', 'w']], $pipes);
$lock = sys_get_temp_dir() . '/wp-oidc-discovery-' . md5($issuer) . '.lock';
// whether another process holds the lock of the refresh
function lock_held($lock)
{
    $probe = file_exists($lock) ? fopen($lock, 'c') : false;
    if ($probe === false) {
        return false;
    }
    $held = !flock($probe, LOCK_EX | LOCK_NB);
    fclose($probe);
    return $held;
}

// no event tells that the child waits for the answer: the lock is polled, bounded by the time a
// loaded machine needs to start a PHP process
$deadline = microtime(true) + 15;
while (!lock_held($lock) && microtime(true) < $deadline) {
    usleep(20000);
}
echo 'FIRST_REQUEST_HOLDS_LOCK=' . (lock_held($lock) ? 'yes' : 'no') . "\n";

$root = sys_get_temp_dir() . '/wp-probe/';
@mkdir($root);
file_put_contents($root . 'wp-settings.php', "<?php\n");
define('ABSPATH', $root);
$_SERVER['SCRIPT_NAME'] = '/wp-login.php';
// the filters that wp-config.php adds after wp-settings.php
function add_filter() {}
$start = microtime(true);
require '/app/wp-config.php';
$waited = microtime(true) - $start;
echo 'SECOND_REQUEST_WAITED=' . ($waited < 1.5 ? 'no' : 'yes') . "\n";
// the first request still waited for the answer while the second one finished, and the second one,
// with no cached document, runs without OpenID Connect
echo 'FIRST_REQUEST_STILL_HOLDS_LOCK=' . (lock_held($lock) ? 'yes' : 'no') . "\n";
echo 'OIDC_CLIENT_ID=' . (defined('OIDC_CLIENT_ID') ? 'defined' : 'undefined') . "\n";
proc_terminate($first);
