<?php
/**
 * Runs before every TestLink request (auto_prepend_file).
 *
 * TestLink builds its base URL from X-Forwarded-Host and X-Forwarded-Proto
 * and keeps it in the session. Any client could otherwise set these headers.
 * This file accepts the X-Forwarded-* headers only from a trusted proxy,
 * TESTLINK_TRUSTED_PROXIES (comma separated CIDRs, default: loopback only).
 * From a trusted proxy it also takes the client address from X-Forwarded-For.
 */

namespace IntechcoreTestlinkProxy;

// Loopback only: a private network may hold other containers or a NAT gateway.
const DEFAULT_TRUSTED = '127.0.0.0/8,::1/128';
const FORWARDED = [
    'HTTP_X_FORWARDED_FOR',
    'HTTP_X_FORWARDED_HOST',
    'HTTP_X_FORWARDED_PROTO',
    'HTTP_X_FORWARDED_PORT',
    'HTTP_X_REAL_IP',
    'HTTP_FORWARDED',
];

function inCidr(string $ip, string $cidr): bool
{
    $parts = explode('/', trim($cidr), 2);
    $net = @inet_pton($parts[0]);
    $addr = @inet_pton($ip);
    if ($net === false || $addr === false || strlen($net) !== strlen($addr)) {
        return false;
    }
    $width = strlen($net) * 8;
    // A malformed prefix such as "10.0.0.0/" must never widen to /0.
    if (isset($parts[1]) && (preg_match('/^\d{1,3}$/', $parts[1]) !== 1 || (int) $parts[1] > $width)) {
        error_log("TESTLINK_TRUSTED_PROXIES: ignored malformed entry {$cidr}");
        return false;
    }
    $bits = isset($parts[1]) ? (int) $parts[1] : $width;
    $bytes = intdiv($bits, 8);
    if (strncmp($net, $addr, $bytes) !== 0) {
        return false;
    }
    $rest = $bits % 8;
    if ($rest === 0) {
        return true;
    }
    $mask = (0xff << (8 - $rest)) & 0xff;
    return (ord($net[$bytes]) & $mask) === (ord($addr[$bytes]) & $mask);
}

function isTrusted(string $ip, array $cidrs): bool
{
    foreach ($cidrs as $cidr) {
        if ($cidr !== '' && inCidr($ip, $cidr)) {
            return true;
        }
    }
    return false;
}

function dropForwarded(): void
{
    foreach (FORWARDED as $key) {
        unset($_SERVER[$key]);
    }
}

function apply(): void
{
    $remote = $_SERVER['REMOTE_ADDR'] ?? '';
    $list = getenv('TESTLINK_TRUSTED_PROXIES');
    $cidrs = explode(',', ($list === false || trim($list) === '') ? DEFAULT_TRUSTED : $list);

    if ($remote === '' || !isTrusted($remote, $cidrs)) {
        dropForwarded();
        return;
    }

    $proto = strtolower(trim($_SERVER['HTTP_X_FORWARDED_PROTO'] ?? ''));
    if ($proto === 'https') {
        $_SERVER['HTTPS'] = 'on';
        // Apache sees plain HTTP from the proxy: mark the session cookie Secure here.
        ini_set('session.cookie_secure', '1');
        $_SERVER['HTTP_X_FORWARDED_PROTO'] = 'https';
    } elseif ($proto === 'http') {
        $_SERVER['HTTP_X_FORWARDED_PROTO'] = 'http';
    } else {
        unset($_SERVER['HTTP_X_FORWARDED_PROTO']);
    }

    $host = trim(explode(',', $_SERVER['HTTP_X_FORWARDED_HOST'] ?? '')[0]);
    if (preg_match('/^([A-Za-z0-9.-]+|\[[0-9A-Fa-f:.]+\])(:\d{1,5})?$/', $host) === 1) {
        $_SERVER['HTTP_X_FORWARDED_HOST'] = $host;
    } else {
        unset($_SERVER['HTTP_X_FORWARDED_HOST']);
    }

    $port = trim($_SERVER['HTTP_X_FORWARDED_PORT'] ?? '');
    if (preg_match('/^\d{1,5}$/', $port) === 1) {
        $_SERVER['SERVER_PORT'] = $port;
    }

    // The client is the rightmost address that is not a trusted proxy.
    $chain = array_reverse(array_map('trim', explode(',', $_SERVER['HTTP_X_FORWARDED_FOR'] ?? '')));
    foreach ($chain as $ip) {
        if (filter_var($ip, FILTER_VALIDATE_IP) === false) {
            break;
        }
        $_SERVER['REMOTE_ADDR'] = $ip;
        if (!isTrusted($ip, $cidrs)) {
            break;
        }
    }
}

apply();
