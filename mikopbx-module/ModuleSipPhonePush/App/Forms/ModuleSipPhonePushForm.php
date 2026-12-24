<?php

namespace Modules\ModuleSipPhonePush\App\Forms;

use MikoPBX\AdminCabinet\Forms\BaseForm;
use Modules\ModuleSipPhonePush\Lib\PushSender;
use Phalcon\Forms\Element\Hidden;
use Phalcon\Forms\Element\Numeric;
use Phalcon\Forms\Element\Select;
use Phalcon\Forms\Element\Text;

class ModuleSipPhonePushForm extends BaseForm
{
    public function initialize($entity = null, $options = null): void
    {
        $this->add(new Hidden('id', ['value' => $entity->id]));
        $this->add(new Select('push_mode', [
            'relay' => $this->translation->_('module_sipphonepush_ModeRelay'),
            'own'   => $this->translation->_('module_sipphonepush_ModeOwn'),
        ], [
            'value'    => PushSender::effectiveMode($entity),
            'useEmpty' => false,
            'class'    => 'ui selection dropdown',
        ]));
        $this->add(new Text('relay_url', ['placeholder' => PushSender::DEFAULT_RELAY_URL]));
        $this->add(new Text('team_id', ['placeholder' => 'ABCDE12345', 'maxlength' => 10]));
        $this->add(new Text('key_id', ['placeholder' => 'ABC123DEFG', 'maxlength' => 10]));
        // Never send the stored key back to the browser.
        $this->addTextArea('auth_key', '', 90, [
            'placeholder' => '-----BEGIN PRIVATE KEY-----',
        ]);
        $this->add(new Numeric('wait_seconds', [
            'maxlength' => 2,
            'style'     => 'width: 80px;',
            'value'     => $entity->wait_seconds ?? 20,
        ]));
    }
}
