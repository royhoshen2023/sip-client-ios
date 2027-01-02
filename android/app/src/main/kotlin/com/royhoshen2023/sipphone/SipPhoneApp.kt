package com.royhoshen2023.sipphone

import com.royhoshen2023.sipphone.pbx.Presence
import com.royhoshen2023.sipphone.pbx.PresenceViewer
import com.royhoshen2023.sipphone.pbx.RecordingPlayer
import android.app.Application
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import com.royhoshen2023.sipphone.history.CallHistory
import com.royhoshen2023.sipphone.notify.MissedCalls
import com.royhoshen2023.sipphone.sip.SipManager
import com.royhoshen2023.sipphone.telecom.CallNotifications

class SipPhoneApp : Application() {
    override fun onCreate() {
        super.onCreate()
        CallNotifications.createChannels(this)
        MissedCalls.createChannel(this)
        CallHistory.start(this)
        SipManager.start(this)
        // Register again each time the app comes back to the screen, as the iPhone app does.
        ProcessLifecycleOwner.get().lifecycle.addObserver(object : DefaultLifecycleObserver {
            private var first = true
            override fun onStart(owner: LifecycleOwner) {
                Presence.setShown(PresenceViewer.PHONE, true)
                if (first) first = false else SipManager.appBecameActive()
            }
            override fun onStop(owner: LifecycleOwner) {
                Presence.setShown(PresenceViewer.PHONE, false)
                RecordingPlayer.pause()   // no player on the lock screen or in notifications
                SipManager.appWentToBackground()
            }
        })
    }
}
