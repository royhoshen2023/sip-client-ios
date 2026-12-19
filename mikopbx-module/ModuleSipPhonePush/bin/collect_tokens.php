<?php

/**
 * Cron (every minute): remembers push tokens from current registrations of all extensions,
 * so a phone can still be woken after its registration has expired.
 */

use MikoPBX\Common\Models\Sip;
use MikoPBX\Core\System\SystemMessages;
use Modules\ModuleSipPhonePush\Lib\PushSender;

require_once 'Globals.php';

try {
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
} catch (\Throwable $e) {
    SystemMessages::sysLogMsg(PushSender::LOG_TAG, 'Token collection failed: ' . $e->getMessage(), LOG_WARNING);
}
