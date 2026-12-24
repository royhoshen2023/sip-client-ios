<?php

namespace Modules\ModuleSipPhonePush\App\Controllers;

use MikoPBX\AdminCabinet\Controllers\BaseController;
use MikoPBX\AdminCabinet\Providers\AssetProvider;
use Modules\ModuleSipPhonePush\App\Forms\ModuleSipPhonePushForm;
use Modules\ModuleSipPhonePush\Models\ModuleSipPhonePush;
use Modules\ModuleSipPhonePush\Models\PushTokens;

class ModuleSipPhonePushController extends BaseController
{
    private string $moduleUniqueID = 'ModuleSipPhonePush';

    public function initialize(): void
    {
        $this->view->logoImagePath = $this->url->get() . 'assets/img/cache/' . $this->moduleUniqueID . '/logo.svg';
        $this->view->submitMode = null;
        parent::initialize();
    }

    /**
     * Settings page: how pushes are sent, plus the devices that currently have a push token.
     */
    public function indexAction(): void
    {
        $this->assets->collection(AssetProvider::FOOTER_JS)
            ->addJs('js/pbx/main/form.js', true)
            ->addJs('js/cache/' . $this->moduleUniqueID . '/module-sip-phone-push-index.js', true);

        $settings = ModuleSipPhonePush::findFirst();
        if ($settings === null) {
            $settings = new ModuleSipPhonePush();
            $settings->wait_seconds = 20;
        }
        $this->view->form = new ModuleSipPhonePushForm($settings);
        $this->view->keyIsSet = trim((string)$settings->auth_key) !== '';

        $devices = [];
        foreach (PushTokens::find(['order' => 'extension, updated_at DESC']) as $record) {
            $devices[] = [
                'extension' => $record->extension,
                'app'       => preg_replace('/\.voip$/', '', (string)$record->topic),
                'sandbox'   => $record->provider === 'apns.dev',
                'token'     => substr((string)$record->token, 0, 8) . '…',
                'seen'      => date('Y-m-d H:i', (int)$record->updated_at),
            ];
        }
        $this->view->devices = $devices;

        $this->view->pick('Modules/' . $this->moduleUniqueID . '/ModuleSipPhonePush/index');
    }

    public function saveAction(): void
    {
        if (!$this->request->isPost()) {
            return;
        }
        $data = $this->request->getPost();
        $record = ModuleSipPhonePush::findFirst();
        if ($record === null) {
            $record = new ModuleSipPhonePush();
        }
        $mode = (string)($data['push_mode'] ?? '');
        $record->push_mode = in_array($mode, ['relay', 'own'], true) ? $mode : null;
        $url = rtrim(trim((string)($data['relay_url'] ?? '')), '/');
        $record->relay_url = preg_match('~^https://[^\s/]+~', $url) ? $url : '';
        $record->team_id = strtoupper(trim((string)($data['team_id'] ?? '')));
        $record->key_id = strtoupper(trim((string)($data['key_id'] ?? '')));
        // The key field is left empty to keep the stored key.
        $newKey = trim((string)($data['auth_key'] ?? ''));
        if ($newKey !== '') {
            $record->auth_key = $newKey;
        }
        $record->wait_seconds = max(3, min(30, (int)($data['wait_seconds'] ?? 20)));

        $this->saveEntity($record);
    }
}
