<?php

/**
 * Cron (every minute): remembers push tokens from current registrations of all extensions,
 * so a phone can still be woken after its registration has expired. When an extension uses the
 * app for the first time, PJSIP is reloaded so the extension stays online while the app sleeps.
 */

use MikoPBX\Common\Models\Sip;
use MikoPBX\Core\System\SystemMessages;
use Modules\ModuleSipPhonePush\Lib\PushSender;

require_once 'Globals.php';

try {
    $before = PushSender::extensionsWithTokens();
    $peers = Sip::find([
        'conditions' => 'type = :type: AND (disabled IS NULL OR disabled <> :disabled:)',
        'bind'       => ['type' => 'peer', 'disabled' => '1'],
        'columns'    => 'extension',
    ]);
    foreach ($peers as $peer) {
        $extension = (string)$peer->extension;
        if ($extension !== '') {
            PushSender::rememberTokens($extension, PushSender::getContacts($extension));
        }
    }

    // An extension registered from the iPhone app for the first time: regenerate pjsip.conf so
    // it gets the "stay online while the app sleeps" settings (see SipPhonePushConf).
    $new = array_diff(PushSender::extensionsWithTokens(), $before);
    if ($new !== [] && (new PushSender())->isConfigured()
        && method_exists(\MikoPBX\Core\Asterisk\Configs\SIPConf::class, 'reload')) {
        SystemMessages::sysLogMsg(PushSender::LOG_TAG,
            'iPhone app registered on ' . implode(', ', $new) . ', reloading PJSIP', LOG_INFO);
        \MikoPBX\Core\Asterisk\Configs\SIPConf::reload();
    }
} catch (\Throwable $e) {
    SystemMessages::sysLogMsg(PushSender::LOG_TAG, 'Token collection failed: ' . $e->getMessage(), LOG_WARNING);
}
