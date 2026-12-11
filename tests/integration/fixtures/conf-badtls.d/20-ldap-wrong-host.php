<?php
// The certificate of the test LDAP server names ldap.test, not wrong.test.
// A login must fail: TestLink may not accept a certificate for another host.
$tlCfg->authentication['ldap'][1]['ldap_server'] = 'ldaps://wrong.test:636';
