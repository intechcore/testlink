<?php
/**
 * Custom configuration of the TestLink image.
 *
 * Do not mount over this file. Put your settings into one or more PHP files
 * in /etc/testlink/conf.d/. They are read in name order, after config.inc.php.
 */

// The image keeps uploads in the database-independent volume /var/testlink.
$g_repositoryType = TL_REPOSITORY_TYPE_FS;

// No warning banner about the installer: the image does not ship it.
$tlCfg->config_check_warning_mode = 'SILENT';

$tlImageConfFiles = glob('/etc/testlink/conf.d/*.php');
if ($tlImageConfFiles !== false) {
    sort($tlImageConfFiles, SORT_STRING);
    foreach ($tlImageConfFiles as $tlImageConfFile) {
        require $tlImageConfFile;
    }
}
unset($tlImageConfFiles, $tlImageConfFile);
