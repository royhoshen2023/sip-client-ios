<?php

/**
 * Prints what the module sees, for troubleshooting over SSH:
 *
 *   php -f bin/diagnose.php                 overview of all extensions that use the app
 *   php -f bin/diagnose.php 201             the same, plus extension 201's live contacts
 *   php -f bin/diagnose.php 201 push        also sends a test call push (the iPhone rings for ~25 s)
 *   php -f bin/diagnose.php 201 reload      also regenerates pjsip.conf and shows the result
 */

use MikoPBX\Core\System\Processes;
use MikoPBX\Core\System\Util;
use Modules\ModuleSipPhonePush\Lib\PushSender;
use Modules\ModuleSipPhonePush\Lib\SipPhonePushConf;

require_once 'Globals.php';

$extension = preg_replace('/[^0-9A-Za-z_\-]/', '', $argv[1] ?? '');
$action = $argv[2] ?? '';
$asterisk = Util::which('asterisk');

function line(string $label, string $value): void
{
    printf("%-28s %s\n", $label . ':', $value);
}

function aorSettings(string $asterisk, string $ext): string
{
    $out = [];
    Processes::mwExec("{$asterisk} -rx 'pjsip show aor {$ext}'", $out);
    $found = [];
    foreach ($out as $row) {
        if (preg_match('/^\s*(qualify_frequency|remove_unavailable)\s*:\s*(\S+)/', $row, $m)) {
            $found[] = "{$m[1]}={$m[2]}";
        }
    }
    return $found ? implode(', ', $found) : '(no such AOR)';
}

$sender = new PushSender();
echo "== ModuleSipPhonePush diagnostics ==\n";
if ($sender->mode() === 'relay') {
    line('Pushes sent via', 'SipPhone push relay, ' . $sender->relayUrl());
    $health = $sender->relayHealth();
    line('Relay reachable', $health === 'ok' ? 'yes' : "NO ({$health}: the PBX must reach it over HTTPS, port 443)");
} else {
    line('Pushes sent via', "this PBX's own APNs key");
    line('APNs key configured', $sender->isConfigured() ? 'yes' : 'NO (enter Team ID, Key ID and .p8 key in the module settings)');
    $http2 = function_exists('curl_version') && defined('CURL_VERSION_HTTP2') && (curl_version()['features'] & CURL_VERSION_HTTP2);
    line('PHP libcurl HTTP/2', $http2 ? 'yes' : 'no (the bundled helper is used)');
    line('CPU', php_uname('m'));
    line('apns-send helper', PushSender::helperPath() ?? 'MISSING');
}
line('Module overrides hook', method_exists(SipPhonePushConf::class, 'overridePJSIPOptions') ? 'present' : 'MISSING');

$stamp = sys_get_temp_dir() . '/sipphone-push-reload';
line('Last automatic reload', is_file($stamp) ? date('Y-m-d H:i:s', (int)file_get_contents($stamp)) : 'never');

echo "\n== Extensions with a push token (use the app) ==\n";
$apps = PushSender::extensionsWithTokens();
if ($apps === []) {
    echo "(none yet: register the app on a real iPhone, then wait a minute)\n";
}
$conf = new SipPhonePushConf();
foreach ($apps as $ext) {
    $override = $conf->overridePJSIPOptions($ext, ['type' => 'aor', 'qualify_frequency' => '60', 'remove_unavailable' => 'yes']);
    line($ext, 'Asterisk: ' . aorSettings($asterisk, $ext)
        . ' | module wants: qualify_frequency=' . $override['qualify_frequency']);
    foreach (PushSender::storedTargets($ext) as $t) {
        line('  token', substr($t['token'], 0, 8) . "… {$t['provider']} {$t['topic']}");
    }
}

if ($extension !== '') {
    echo "\n== Live contacts of {$extension} ==\n";
    $contacts = PushSender::getContacts($extension);
    if ($contacts === []) {
        echo "(not registered)\n";
    }
    foreach ($contacts as $c) {
        $p = PushSender::parsePushParams($c['uri']);
        echo preg_replace('/pn-prid=[0-9a-fA-F]{8}[^;&]*/', 'pn-prid=…', $c['uri']) . "\n";
        line('  push params', $p ? "{$p['provider']} " . substr($p['token'], 0, 8) . "… {$p['topic']}" : 'none (not the iPhone app, or the Simulator)');
    }
    PushSender::rememberTokens($extension, $contacts);
}

if ($extension !== '' && $action === 'push') {
    echo "\n== Test push to {$extension} ==\n";
    $targets = PushSender::storedTargets($extension);
    if ($targets === []) {
        echo "No push token for {$extension}.\n";
    }
    $payload = ['aps' => new \stdClass(), 'type' => 'call', 'callId' => 'test-' . time(), 'extension' => $extension,
                'caller' => 'test', 'callerName' => 'SipPhone test', 'sentAt' => time()];
    foreach ($targets as $t) {
        $result = $sender->send($t, $payload);
        line(substr($t['token'], 0, 8) . '…', "{$result} ({$sender->lastResult})");
    }
}

if ($extension !== '' && $action === 'reload') {
    echo "\n== Regenerating pjsip.conf ==\n";
    \MikoPBX\Core\Asterisk\Configs\SIPConf::reload();
    sleep(2);
    line($extension, aorSettings($asterisk, $extension));
}
