<?php

namespace Modules\ModuleSipPhonePush\Lib;

use MikoPBX\Core\System\Util;
use MikoPBX\Modules\Config\ConfigClass;

/**
 * Hooks the module into MikoPBX: before an extension is dialed, push its iPhone awake and
 * wait briefly for it to re-register, so the INVITE reaches a live app.
 */
class SipPhonePushConf extends ConfigClass
{
    public const CONTEXT = 'sipphone-push';

    /**
     * Runs in [internal-users] after the extension is known to exist, before busy checks and Dial.
     */
    public function extensionGenInternalUsersPreDial(): string
    {
        return 'same => n,Gosub(' . self::CONTEXT . ',${EXTEN},1)' . " \n\t";
    }

    public function extensionGenContexts(): string
    {
        $state = '${DEVICE_STATE(PJSIP/${EXTEN})}';
        return '[' . self::CONTEXT . ']' . PHP_EOL
            . 'exten => _X!,1,NoOp(SipPhone push for ${EXTEN})' . PHP_EOL . "\t"
            // Already on a call or ringing: the app is awake, no push needed.
            . 'same => n,ExecIf($["' . $state . '" == "INUSE" || "' . $state . '" == "BUSY" || "'
            . $state . '" == "RINGING" || "' . $state . '" == "RINGINUSE" || "' . $state . '" == "ONHOLD"]?Return())'
            . PHP_EOL . "\t"
            . 'same => n,AGI(sipphone_push.php,${EXTEN})' . PHP_EOL . "\t"
            . 'same => n,Return()' . PHP_EOL . PHP_EOL;
    }

    /**
     * GET /pbxcore/api/sipphone/extensions for the app's Extensions tab. Marked "no auth" for
     * MikoPBX's API keys: the controller checks the extension's own SIP credentials instead.
     */
    public function getPBXCoreRESTAdditionalRoutes(): array
    {
        return [
            [ExtensionsApiController::class, 'listAction', ExtensionsApiController::PREFIX, 'get', '/extensions', true],
        ];
    }

    /**
     * Every minute, remember push tokens from current registrations.
     */
    public function createCronTasks(array &$tasks): void
    {
        $php = Util::which('php');
        $script = $this->moduleDir . '/bin/collect_tokens.php';
        $tasks[] = "*/1 * * * * {$php} -f {$script} > /dev/null 2> /dev/null" . PHP_EOL;
    }
}
