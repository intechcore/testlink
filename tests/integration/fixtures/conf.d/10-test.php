<?php
// TestLink settings of the integration test, close to a production setup:
// LDAP login over LDAPS with a read-only bind, local accounts as fallback.

$tlCfg->authentication['domain'] = [
    'DB' => ['description' => 'DB', 'allowPasswordManagement' => true],
    'LDAP' => ['description' => 'LDAP', 'allowPasswordManagement' => false],
];
$tlCfg->authentication['method'] = 'LDAP';
$tlCfg->authentication['ldap_automatic_user_creation'] = true;
$tlCfg->authentication['ldap'] = [];
$tlCfg->authentication['ldap'][1]['ldap_server'] = 'ldaps://ldap.test:636';
$tlCfg->authentication['ldap'][1]['ldap_port'] = '636';
$tlCfg->authentication['ldap'][1]['ldap_version'] = '3';
$tlCfg->authentication['ldap'][1]['ldap_root_dn'] = 'ou=people,dc=example,dc=org';
$tlCfg->authentication['ldap'][1]['ldap_bind_dn'] = 'cn=readonly,dc=example,dc=org';
$tlCfg->authentication['ldap'][1]['ldap_bind_passwd'] = getenv('TEST_LDAP_BIND_SECRET');
$tlCfg->authentication['ldap'][1]['ldap_tls'] = false;
$tlCfg->authentication['ldap'][1]['ldap_organization'] = '';
$tlCfg->authentication['ldap'][1]['ldap_uid_field'] = 'uid';
$tlCfg->authentication['ldap'][1]['ldap_email_field'] = 'mail';
$tlCfg->authentication['ldap'][1]['ldap_firstname_field'] = 'givenname';
$tlCfg->authentication['ldap'][1]['ldap_surname_field'] = 'sn';

$tlCfg->user_self_signup = false;

$g_smtp_host = 'mailpit';
$g_smtp_port = 1025;
$g_tl_admin_email = 'testlink@example.org';
$g_from_email = 'testlink@example.org';
$g_return_path_email = 'testlink@example.org';
