#!/usr/bin/php
<?php

/**
 * AGI(sipphone_push.php,<extension>)
 * Sends a VoIP push to the extension's iPhone app, then waits until the app has registered
 * again (or the configured timeout passes) so the following Dial reaches it.
 */

use MikoPBX\Core\Asterisk\AGI;
use MikoPBX\Core\System\SystemMessages;
use Modules\ModuleSipPhonePush\Lib\PushSender;

require_once 'Globals.php';

$extension = trim($argv[1] ?? '');
if ($extension === '') {
    exit(0);
}

try {
    $agi = new AGI();
    $sender = new PushSender();
    if (!$sender->isConfigured()) {
        exit(0);
    }

    $before = PushSender::snapshot(PushSender::getContacts($extension));
    $callerNum = (string)$agi->get_variable('CALLERID(num)', true);
    $callerName = (string)$agi->get_variable('CALLERID(name)', true);
    $callId = (string)$agi->get_variable('CHANNEL(linkedid)', true);

    if (!$sender->notifyIncomingCall($extension, $callerNum, $callerName, $callId)) {
        $agi->set_variable('SIPPHONE_PUSH_RESULT', 'none');
        exit(0);
    }

    // The caller hears ringing while the phone wakes up.
    $agi->exec('Ringing', '');

    $deadline = microtime(true) + $sender->waitSeconds();
    while (microtime(true) < $deadline) {
        usleep(250000);
        $now = PushSender::snapshot(PushSender::getContacts($extension));
        if (PushSender::hasReRegistered($before, $now)) {
            usleep(300000); // let the registration settle before Dial reads the contacts
            $agi->set_variable('SIPPHONE_PUSH_RESULT', 'registered');
            exit(0);
        }
    }
    $agi->set_variable('SIPPHONE_PUSH_RESULT', 'timeout');
} catch (\Throwable $e) {
    SystemMessages::sysLogMsg(PushSender::LOG_TAG, 'AGI error: ' . $e->getMessage(), LOG_ERR);
}
