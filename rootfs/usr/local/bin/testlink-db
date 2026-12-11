#!/usr/local/bin/php
<?php
/**
 * Database schema tool of the TestLink image.
 *
 *   testlink-db status    print the schema version, or "empty"
 *   testlink-db install   create the schema in an empty database
 *   testlink-db upgrade   apply the upgrade scripts from the current version
 *
 * It reads the database settings of the image, see config_db.inc.php.
 * install sets the password of the user "admin" from TESTLINK_ADMIN_PASSWORD.
 */

declare(strict_types=1);

try {
    require '/var/www/html/config_db.inc.php';
} catch (RuntimeException $e) {
    fwrite(STDERR, 'testlink-db: ' . $e->getMessage() . "\n");
    exit(1);
}

const LATEST = 'DB 1.9.20';
// Upgrade steps in order: the version a step starts from, and its directory.
const UPGRADES = [
    'DB 1.9.19' => 'alter_tables/1.9.20/mysql/DB.1.9.20',
];

$sqlDir = getenv('TESTLINK_SQL_DIR') ?: '/usr/share/testlink/sql';

function fail(string $message): never
{
    fwrite(STDERR, "testlink-db: {$message}\n");
    exit(1);
}

function connect(): mysqli
{
    mysqli_report(MYSQLI_REPORT_ERROR | MYSQLI_REPORT_STRICT);
    // Host and port from the environment: DB_HOST joins them, which breaks IPv6.
    $host = trim(tl_image_env('TESTLINK_DB_HOST', 'mariadb'), '[]');
    $port = tl_image_env('TESTLINK_DB_PORT', '3306');
    $wait = getenv('TESTLINK_DB_WAIT');
    $wait = ($wait === false || $wait === '') ? 60 : (int) $wait;
    for ($i = 0;; $i++) {
        try {
            $db = new mysqli($host, DB_USER, DB_PASS, DB_NAME, (int) $port);
            $db->set_charset('utf8mb4');
            return $db;
        } catch (mysqli_sql_exception $e) {
            if ($i >= $wait) {
                fail('database ' . DB_NAME . " on {$host}:{$port} is not reachable: " . $e->getMessage());
            }
            sleep(1);
        }
    }
}

function scalar(mysqli $db, string $sql): ?string
{
    $row = $db->query($sql)->fetch_row();
    return $row === null ? null : (string) $row[0];
}

function currentVersion(mysqli $db): string
{
    $tables = scalar($db, 'SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = DATABASE()');
    if ($tables === '0') {
        return 'empty';
    }
    try {
        $version = scalar($db, 'SELECT version FROM ' . DB_TABLE_PREFIX . 'db_version ORDER BY upgrade_ts DESC, version DESC LIMIT 1');
    } catch (mysqli_sql_exception $e) {
        // Tables, but no TestLink schema: another application, or a broken install.
        return 'unknown';
    }
    return $version ?? 'unknown';
}

/** Serializes install and upgrade of one database, across containers. */
function lock(mysqli $db): void
{
    if (scalar($db, "SELECT GET_LOCK(CONCAT('testlink-db:', DATABASE()), 600)") !== '1') {
        fail('another testlink-db run holds the lock of database ' . DB_NAME);
    }
}

/** Drops every table and view of the database: undoes a partial install. */
function dropAllTables(mysqli $db): void
{
    $db->query('SET FOREIGN_KEY_CHECKS = 0');
    $tables = $db->query('SELECT table_name, table_type FROM information_schema.tables WHERE table_schema = DATABASE()');
    foreach ($tables->fetch_all() as [$table, $type]) {
        $kind = $type === 'VIEW' ? 'VIEW' : 'TABLE';
        $db->query("DROP {$kind} IF EXISTS `" . str_replace('`', '``', $table) . '`');
    }
    $db->query('SET FOREIGN_KEY_CHECKS = 1');
}

/** Runs an upstream SQL file, with the table prefix filled in. */
function runSql(mysqli $db, string $file): void
{
    if (!is_readable($file)) {
        throw new RuntimeException("missing SQL file {$file}");
    }
    $sql = str_replace('/*prefix*/', DB_TABLE_PREFIX, file_get_contents($file));
    try {
        $db->multi_query($sql);
        do {
            $result = $db->store_result();
            if ($result instanceof mysqli_result) {
                $result->free();
            }
        } while ($db->more_results() && $db->next_result());
    } catch (mysqli_sql_exception $e) {
        throw new RuntimeException(basename($file) . ': ' . $e->getMessage(), 0, $e);
    }
}

if (preg_match('/^[A-Za-z0-9_]*$/', DB_TABLE_PREFIX) !== 1) {
    fail('TESTLINK_DB_TABLE_PREFIX may hold letters, digits and _ only');
}

switch ($argv[1] ?? '') {
    case 'status':
        echo currentVersion(connect()), "\n";
        break;

    case 'install':
        try {
            $secret = tl_image_env('TESTLINK_ADMIN_PASSWORD');
        } catch (RuntimeException $e) {
            fail($e->getMessage());
        }
        if (strlen($secret) < 12) {
            fail('set TESTLINK_ADMIN_PASSWORD, at least 12 characters');
        }
        // Hash first: an invalid password must fail before any table exists.
        try {
            $hash = password_hash($secret, PASSWORD_DEFAULT);
        } catch (\ValueError $e) {
            fail('TESTLINK_ADMIN_PASSWORD is not usable: ' . $e->getMessage());
        }
        $db = connect();
        $before = currentVersion($db);
        // One install at a time: a second run must not drop the tables of the first.
        lock($db);
        $version = currentVersion($db);
        if (in_array($before, ['empty', 'unknown'], true) && $version === LATEST) {
            // Another container started at the same time and installed first.
            // Before the lock its schema may have been half created: "unknown".
            echo "testlink-db: already installed {$version} by another run\n";
            break;
        }
        if ($version === 'unknown') {
            fail('database ' . DB_NAME . ' holds tables but no TestLink version, maybe from a killed install.'
                . ' Drop all its tables by hand, then run install again');
        }
        if ($version !== 'empty') {
            fail('database ' . DB_NAME . ' is not empty, use upgrade');
        }
        // MySQL cannot roll back DDL. On any error drop what the run created,
        // so no admin with the default password stays and a retry works.
        try {
            runSql($db, "{$sqlDir}/mysql/testlink_create_tables.sql");
            // The default data holds INSERTs only, into InnoDB tables. One
            // transaction with the new password: a killed run leaves no admin
            // with the password "admin" behind.
            $db->begin_transaction();
            runSql($db, "{$sqlDir}/mysql/testlink_create_default_data.sql");
            // The default data sets the password "admin". Replace it with a bcrypt hash.
            $stmt = $db->prepare('UPDATE ' . DB_TABLE_PREFIX . "users SET password = ? WHERE login = 'admin'");
            $stmt->bind_param('s', $hash);
            $stmt->execute();
            if ($stmt->affected_rows !== 1) {
                throw new RuntimeException('the default data holds no user admin');
            }
            $db->commit();
        } catch (\Throwable $e) {
            try {
                $db->rollback();
                dropAllTables($db);
            } catch (\Throwable $cleanup) {
                fail('install failed: ' . $e->getMessage() . '. Cleanup failed too: ' . $cleanup->getMessage()
                    . '. Drop all tables of ' . DB_NAME . ' before a retry, the user admin may keep the password admin');
            }
            fail('install failed, the database is empty again: ' . $e->getMessage());
        }
        echo 'testlink-db: installed ', currentVersion($db), "\n";
        break;

    case 'upgrade':
        $db = connect();
        // A second container waits, then finds the schema already upgraded.
        lock($db);
        $version = currentVersion($db);
        if ($version === 'empty') {
            fail('database ' . DB_NAME . ' is empty, use install');
        }
        $applied = false;
        foreach (UPGRADES as $from => $dir) {
            if ($version === $from) {
                echo "testlink-db: upgrading from {$version}\n";
                try {
                    runSql($db, "{$sqlDir}/{$dir}/step1/db_schema_update.sql");
                    runSql($db, "{$sqlDir}/{$dir}/stepZ/z_final_step.sql");
                } catch (RuntimeException $e) {
                    fail('upgrade failed, restore the backup: ' . $e->getMessage());
                }
                $version = currentVersion($db);
                $applied = true;
            }
        }
        if ($version !== LATEST) {
            fail("cannot upgrade from {$version}, supported: " . implode(', ', array_keys(UPGRADES)) . ' to ' . LATEST);
        }
        echo $applied ? "testlink-db: upgraded to {$version}\n" : "testlink-db: already at {$version}\n";
        break;

    default:
        fwrite(STDERR, "usage: testlink-db status|install|upgrade\n");
        exit(2);
}
