<?php
/**
 * Database access from the environment, set by the TestLink image.
 *
 * TESTLINK_DB_HOST, TESTLINK_DB_PORT, TESTLINK_DB_NAME, TESTLINK_DB_USER and
 * TESTLINK_DB_PASSWORD. A variable with the suffix _FILE names a file that
 * holds the value, for example a Docker secret.
 */

function tl_image_env(string $name, string $default = ''): string
{
    $file = getenv($name . '_FILE');
    if ($file !== false && $file !== '') {
        $value = is_readable($file) ? file_get_contents($file) : false;
        if ($value === false) {
            // A secret that silently falls back to the default hides the cause.
            throw new RuntimeException("{$name}_FILE: cannot read {$file}");
        }
        return rtrim($value, "\r\n");
    }
    $value = getenv($name);
    // Compose often sets a variable to an empty string: that means the default.
    return ($value === false || $value === '') ? $default : $value;
}

$tlImageDbHost = tl_image_env('TESTLINK_DB_HOST', 'mariadb');
$tlImageDbPort = tl_image_env('TESTLINK_DB_PORT', '3306');

define('DB_TYPE', 'mysql');
define('DB_HOST', $tlImageDbPort === '3306' ? $tlImageDbHost : $tlImageDbHost . ':' . $tlImageDbPort);
define('DB_NAME', tl_image_env('TESTLINK_DB_NAME', 'testlink'));
define('DB_USER', tl_image_env('TESTLINK_DB_USER', 'testlink'));
define('DB_PASS', tl_image_env('TESTLINK_DB_PASSWORD'));
define('DB_TABLE_PREFIX', tl_image_env('TESTLINK_DB_TABLE_PREFIX'));
