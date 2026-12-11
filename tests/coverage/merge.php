<?php
/**
 * Merges the pcov dumps in /coverage into one SonarQube generic coverage
 * report on stdout, with repository paths. Prints a summary to stderr.
 *
 * pcov marks an executed line with 1 and an executable, not executed line
 * with -1. A line counts as covered when one run executed it.
 */

$lines = [];
foreach (glob('/coverage/*.json') as $dump) {
    foreach (json_decode(file_get_contents($dump), true) as $file => $hits) {
        foreach ($hits as $line => $hit) {
            $lines[$file][$line] = ($lines[$file][$line] ?? false) || $hit > 0;
        }
    }
}
ksort($lines);

$out = new XMLWriter();
$out->openURI('php://stdout');
$out->setIndent(true);
$out->startElement('coverage');
$out->writeAttribute('version', '1');
foreach ($lines as $file => $hits) {
    ksort($hits);
    $out->startElement('file');
    $out->writeAttribute('path', 'rootfs' . $file);
    foreach ($hits as $line => $covered) {
        $out->startElement('lineToCover');
        $out->writeAttribute('lineNumber', (string) $line);
        $out->writeAttribute('covered', $covered ? 'true' : 'false');
        $out->endElement();
    }
    $out->endElement();
    $done = count(array_filter($hits));
    fprintf(STDERR, "%5.1f%%  %3d of %3d lines  rootfs%s\n", 100 * $done / count($hits), $done, count($hits), $file);
}
$out->endElement();
$out->flush();
