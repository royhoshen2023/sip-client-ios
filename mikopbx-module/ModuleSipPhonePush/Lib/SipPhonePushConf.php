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

    /** Extensions that use the iPhone app (have a push token), loaded once per config run. */
    private ?array $appExtensions = null;

    /**
     * Keeps iPhone-app extensions "online" while the app sleeps in the background.
     *
     * iOS suspends the app soon after it leaves the screen, so it can't answer Asterisk's
     * qualify OPTIONS. MikoPBX would then mark the contact unavailable and remove it
     * (remove_unavailable), so the extension shows offline. For extensions that registered
     * from the app, qualify is turned off: the contact stays until its registration expires,
     * and an incoming call wakes the phone with a VoIP push first (see the AGI script).
     */
    public function overridePJSIPOptions(string $extension, array $options): array
    {
        if (($options['type'] ?? '') !== 'aor' || !in_array($extension, $this->appExtensions(), true)) {
            return $options;
        }
        $options['qualify_frequency'] = '0';
        $options['remove_unavailable'] = 'no';
        return $options;
    }

    private function appExtensions(): array
    {
        if ($this->appExtensions === null) {
            $this->appExtensions = [];
            try {
                if ((new PushSender())->isConfigured()) {
                    $this->appExtensions = PushSender::extensionsWithTokens();
                }
            } catch (\Throwable $e) {
                // Module not set up yet: leave the PBX defaults.
            }
        }
        return $this->appExtensions;
    }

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
