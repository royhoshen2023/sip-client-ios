<?php

namespace Modules\ModuleSipPhonePush\Models;

use MikoPBX\Modules\Models\ModulesModelsBase;

/**
 * Module settings: the APNs auth key used to send VoIP pushes.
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
