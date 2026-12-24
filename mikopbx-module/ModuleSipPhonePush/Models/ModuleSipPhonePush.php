<?php

namespace Modules\ModuleSipPhonePush\Models;

use MikoPBX\Modules\Models\ModulesModelsBase;

/**
 * Module settings: how VoIP pushes are sent (the SipPhone push relay, or this PBX's own APNs key).
 */
class ModuleSipPhonePush extends ModulesModelsBase
{
    /**
     * @Primary
     * @Identity
     * @Column(type="integer", nullable=false)
     */
    public $id;

    /**
     * Apple Developer Team ID (10 characters)
     *
     * @Column(type="string", nullable=true)
     */
    public $team_id;

    /**
     * APNs auth key ID (10 characters, from the .p8 file name)
     *
     * @Column(type="string", nullable=true)
     */
    public $key_id;

    /**
     * Contents of the APNs .p8 auth key (PEM)
     *
     * @Column(type="string", nullable=true)
     */
    public $auth_key;

    /**
     * 'relay' (send through the SipPhone push relay) or 'own' (sign with the APNs key above).
     * Empty: 'own' if a key is stored, else 'relay'.
     *
     * @Column(type="string", nullable=true)
     */
    public $push_mode;

    /**
     * Push relay address; empty for PushSender::DEFAULT_RELAY_URL
     *
     * @Column(type="string", nullable=true)
     */
    public $relay_url;

    /**
     * Seconds to wait for the woken phone to re-register before dialing
     *
     * @Column(type="integer", default="10", nullable=true)
     */
    public $wait_seconds;

    public function initialize(): void
    {
        $this->setSource('m_ModuleSipPhonePush');
        parent::initialize();
    }
}
