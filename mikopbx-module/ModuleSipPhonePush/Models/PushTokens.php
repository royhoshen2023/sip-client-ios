<?php

namespace Modules\ModuleSipPhonePush\Models;

use MikoPBX\Modules\Models\ModulesModelsBase;

/**
 * VoIP push tokens seen in extensions' REGISTER Contact headers (RFC 8599 parameters).
 * Kept after the registration expires, so a suspended or closed app can still be woken.
 */
class PushTokens extends ModulesModelsBase
{
    /**
     * @Primary
     * @Identity
     * @Column(type="integer", nullable=false)
     */
    public $id;

    /**
     * @Column(type="string", nullable=true)
     */
    public $extension;

    /**
     * APNs VoIP device token (hex)
     *
     * @Column(type="string", nullable=true)
     */
    public $token;

    /**
     * apns or apns.dev (sandbox)
     *
     * @Column(type="string", nullable=true)
     */
    public $provider;

    /**
     * APNs topic: the app's bundle ID + ".voip"
     *
     * @Column(type="string", nullable=true)
     */
    public $topic;

    /**
     * Unix time the token was last seen in a registration
     *
     * @Column(type="integer", nullable=true)
     */
    public $updated_at;

    public function initialize(): void
    {
        $this->setSource('m_ModuleSipPhonePush_tokens');
        parent::initialize();
    }
}
