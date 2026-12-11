<?php
/**
 * Coverage image only: replaces proxy.php as auto_prepend_file.
 *
 * Writes the lines pcov recorded to /coverage when the request or the CLI
 * run ends, also after exit(). Web requests then get proxy.php as usual.
 */

// pcov.enabled only loads pcov: recording starts here, before the script runs.
\pcov\start();

register_shutdown_function(static function (): void {
    \pcov\stop();
    $data = \pcov\collect(\pcov\all);
    if ($data !== []) {
        file_put_contents('/coverage/' . getmypid() . '-' . hrtime(true) . '.json', json_encode($data));
    }
});

if (PHP_SAPI !== 'cli') {
    require '/usr/local/lib/testlink/proxy.php';
}
