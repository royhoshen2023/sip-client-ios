<?php

namespace Modules\ModuleSipPhonePush\Lib;

use MikoPBX\Common\Models\Extensions;
use MikoPBX\Common\Models\Sip;
use MikoPBX\Core\System\SystemMessages;
use MikoPBX\PBXCoreREST\Lib\Extensions\GetAllStatusesAction;
use Phalcon\Mvc\Controller;

/**
 * GET /pbxcore/api/sipphone/extensions
 *
 * Lists all SIP extensions with name and status for the SipPhone app's Extensions tab.
 * Authenticated with the caller's own SIP credentials (HTTP Basic: extension + SIP password),
 * so the app needs no API key. Failed logins are logged in the same format as the web
 * interface's, so MikoPBX's fail2ban blocks brute-force attempts.
 */
class ExtensionsApiController extends Controller
{
    public const PREFIX = '/pbxcore/api/sipphone';

    public function listAction(): void
    {
        $me = $this->authenticatedExtension();
        if ($me === null) {
            $this->response->setHeader('WWW-Authenticate', 'Basic realm="SipPhone"');
            $this->response->setPayloadError('Wrong extension or SIP password', 401);
            return;
        }

        $disabled = [];
        foreach (Sip::find(['conditions' => "type = 'peer' AND disabled = '1'", 'columns' => 'extension']) as $peer) {
            $disabled[(string)$peer->extension] = true;
        }
        $statuses = self::currentStatuses();

        $list = [];
        $extensions = Extensions::find([
            'conditions' => 'type = :type:',
            'bind'       => ['type' => Extensions::TYPE_SIP],
            'columns'    => 'number,callerid',
        ]);
        foreach ($extensions as $extension) {
            $number = (string)$extension->number;
            $list[] = [
                'number' => $number,
                'name'   => (string)$extension->callerid,
                'status' => isset($disabled[$number]) ? 'Disabled' : ($statuses[$number] ?? 'Unknown'),
            ];
        }
        usort($list, static fn($a, $b) => strnatcmp($a['number'], $b['number']));

        $this->response->setPayloadSuccess(['result' => true, 'data' => $list, 'you' => $me]);
    }

    /**
     * Returns the extension number if the request carries valid SIP credentials.
     */
    private function authenticatedExtension(): ?string
    {
        $header = (string)$this->request->getHeader('Authorization');
        if (!preg_match('/^Basic\s+(\S+)$/i', $header, $m)) {
            return null;
        }
        $decoded = base64_decode($m[1], true);
        if ($decoded === false || !str_contains($decoded, ':')) {
            return null;
        }
        [$user, $password] = explode(':', $decoded, 2);

        $peer = $user === '' ? null : Sip::findFirst([
            'conditions' => "extension = :ext: AND type = 'peer'",
            'bind'       => ['ext' => $user],
        ]);
        if ($peer !== null && $peer->disabled !== '1' && $password !== ''
            && hash_equals((string)$peer->secret, $password)) {
            return $user;
        }

        $ip = (string)$this->request->getClientAddress();
        $agent = str_replace(["\r", "\n"], ' ', (string)$this->request->getUserAgent());
        // Same message as the web login, which MikoPBX's fail2ban jail watches.
        SystemMessages::sysLogMsg('web_auth', "From: {$ip} UserAgent: {$agent} Wrong password", LOG_WARNING);
        return null;
    }

    /** @return array<string, string> extension => Available / Unavailable / Unknown */
    private static function currentStatuses(): array
    {
        try {
            $result = GetAllStatusesAction::main(['simplified' => true, 'publishEvents' => false]);
            $statuses = [];
            foreach ((array)$result->data as $number => $row) {
                $statuses[(string)$number] = (string)($row['status'] ?? 'Unknown');
            }
            return $statuses;
        } catch (\Throwable $e) {
            SystemMessages::sysLogMsg(PushSender::LOG_TAG, 'Reading statuses failed: ' . $e->getMessage(), LOG_WARNING);
            return [];
        }
    }
}
