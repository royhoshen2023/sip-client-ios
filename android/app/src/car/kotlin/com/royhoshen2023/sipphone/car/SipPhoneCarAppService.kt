package com.royhoshen2023.sipphone.car

import android.content.Intent
import android.graphics.Canvas
import android.graphics.Paint
import androidx.annotation.DrawableRes
import androidx.car.app.CarAppService
import androidx.car.app.CarContext
import androidx.car.app.CarToast
import androidx.car.app.Screen
import androidx.car.app.Session
import androidx.car.app.constraints.ConstraintManager
import androidx.car.app.model.Action
import androidx.car.app.model.CarColor
import androidx.car.app.model.CarIcon
import androidx.car.app.model.ItemList
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.SectionedItemList
import androidx.car.app.model.Tab
import androidx.car.app.model.TabContents
import androidx.car.app.model.TabTemplate
import androidx.car.app.model.Template
import androidx.car.app.validation.HostValidator
import androidx.compose.ui.graphics.toArgb
import androidx.core.graphics.createBitmap
import androidx.core.graphics.drawable.IconCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.lifecycleScope
import com.royhoshen2023.sipphone.BuildConfig
import com.royhoshen2023.sipphone.R
import com.royhoshen2023.sipphone.history.CallHistory
import com.royhoshen2023.sipphone.pbx.Presence
import com.royhoshen2023.sipphone.pbx.PresenceViewer
import com.royhoshen2023.sipphone.pbx.StatusTone
import com.royhoshen2023.sipphone.sip.AppLog
import com.royhoshen2023.sipphone.sip.SipManager
import com.royhoshen2023.sipphone.ui.color
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.launch

/**
 * SipPhone on the car's screen (Android Auto), as on the iPhone's CarPlay: a Recents tab and an Extensions
 * tab with live status. Tapping a row calls through the app's call (Android's call system), and the car
 * shows its own call screen: apps for cars can't draw a dialer or call screen. Account settings stay on
 * the phone.
 */
class SipPhoneCarAppService : CarAppService() {
    /** Test builds talk to any Android Auto (the Desktop Head Unit too); Play builds only to Google's. */
    override fun createHostValidator(): HostValidator =
        if (BuildConfig.DEBUG) HostValidator.ALLOW_ALL_HOSTS_VALIDATOR
        else HostValidator.Builder(applicationContext).addAllowedHosts(R.array.car_hosts).build()

    override fun onCreateSession(): Session = SipPhoneCarSession()
}

class SipPhoneCarSession : Session() {
    init {
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onCreate(owner: LifecycleOwner) {
                AppLog.log("SipPhone: Android Auto connected")
                // The extension list is loaded when the phone's Extensions tab opens; in the car the phone
                // may not have been opened, so load it now (it's kept between launches).
                lifecycleScope.launch { Presence.refreshDirectory() }
            }
            // Live status only while the car shows the app, as on the phone's screen.
            override fun onStart(owner: LifecycleOwner) = Presence.setShown(PresenceViewer.CAR, true)
            override fun onStop(owner: LifecycleOwner) = Presence.setShown(PresenceViewer.CAR, false)
            override fun onDestroy(owner: LifecycleOwner) = AppLog.log("SipPhone: Android Auto disconnected")
        })
    }

    override fun onCreateScreen(intent: Intent): Screen = SipPhoneCarScreen(carContext)
}

private const val RECENTS = "recents"
private const val EXTENSIONS = "extensions"

@OptIn(FlowPreview::class)
class SipPhoneCarScreen(carContext: CarContext) : Screen(carContext) {
    private var tab = RECENTS
    private val dots = mutableMapOf<StatusTone, CarIcon>()

    init {
        // Keep both lists current. Presence changes come in bursts (one NOTIFY per extension), so they're
        // gathered for a second before redrawing.
        lifecycleScope.launch {
            merge(
                Presence.state.debounce(1_000).map { },
                merge(
                    CallHistory.records.map { },
                    SipManager.state.map { it.isRegistered }.distinctUntilChanged().map { },
                    SipManager.settings.map { },
                ).debounce(200),
            ).collect { invalidate() }
        }
    }

    override fun onGetTemplate(): Template {
        val limit = try {
            carContext.getCarService(ConstraintManager::class.java).getContentLimit(ConstraintManager.CONTENT_LIMIT_TYPE_LIST)
        } catch (_: Exception) {
            6
        }
        val ready = SipManager.settings.value.isComplete
        val content = if (tab == RECENTS) {
            list(
                if (ready) CarLists.recents(CallHistory.records.value, limit, Presence::name) else emptyList(),
                empty = if (ready) CarLists.NO_RECENTS else CarLists.NOT_SET_UP,
            )
        } else {
            val presence = Presence.state.value
            list(
                if (ready) {
                    CarLists.extensions(presence.watched, presence.live, presence.isActive, SipManager.settings.value.username, limit)
                } else emptyList(),
                empty = if (ready) CarLists.noExtensions(presence.isLoading, presence.directoryError) else CarLists.NOT_SET_UP,
                header = if (ready && !presence.isActive) CarLists.NOT_REGISTERED else null,
            )
        }
        return tabs(content)
    }

    /** Recents and Extensions, showing [content] for the one chosen. */
    internal fun tabs(content: ListTemplate): TabTemplate = TabTemplate.Builder(object : TabTemplate.TabCallback {
        override fun onTabSelected(tabContentId: String) {
            tab = tabContentId
            invalidate()
        }
    })
        .setHeaderAction(Action.APP_ICON)
        .addTab(Tab.Builder().setTitle("Recents").setIcon(icon(R.drawable.car_history)).setContentId(RECENTS).build())
        .addTab(Tab.Builder().setTitle("Extensions").setIcon(icon(R.drawable.car_groups)).setContentId(EXTENSIONS).build())
        .setTabContents(TabContents.Builder(content).build())
        .setActiveTabContentId(tab)
        .build()

    /** A list of [rows], or [empty] when there are none; [header] above the rows, if any. */
    internal fun list(rows: List<CarRow>, empty: String, header: String? = null): ListTemplate {
        val list = ItemList.Builder().setNoItemsMessage(empty)
        rows.forEach { list.addItem(row(it)) }
        val template = ListTemplate.Builder()
        // A sectioned list can't be empty.
        if (rows.isNotEmpty() && header != null) {
            template.addSectionedList(SectionedItemList.create(list.build(), header))
        } else {
            template.setSingleList(list.build())
        }
        return template.build()
    }

    private fun row(row: CarRow): Row = Row.Builder()
        .setTitle(row.title)
        .addText(row.detail)
        .apply {
            when (row.glyph) {
                CarGlyph.DOT -> setImage(dot(row.tone), Row.IMAGE_TYPE_SMALL)
                CarGlyph.MISSED -> setImage(icon(R.drawable.car_call_missed, CarColor.RED), Row.IMAGE_TYPE_ICON)
                CarGlyph.INCOMING -> setImage(icon(R.drawable.car_call_received), Row.IMAGE_TYPE_ICON)
                CarGlyph.OUTGOING -> setImage(icon(R.drawable.car_call_made), Row.IMAGE_TYPE_ICON)
            }
        }
        .setOnClickListener { call(row.number) }
        .build()

    private fun call(number: String) {
        if (!SipManager.state.value.isRegistered) {
            CarToast.makeText(carContext, CarLists.NOT_CONNECTED, CarToast.LENGTH_LONG).show()
            return
        }
        AppLog.log("SipPhone: Android Auto call to $number")
        SipManager.dial(number)
    }

    private fun icon(@DrawableRes id: Int, tint: CarColor = CarColor.DEFAULT) =
        CarIcon.Builder(IconCompat.createWithResource(carContext, id)).setTint(tint).build()

    /** A status dot in the phone's Extensions colours, centred in a square so the rows line up. */
    private fun dot(tone: StatusTone): CarIcon = dots.getOrPut(tone) {
        val bitmap = createBitmap(88, 88)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = tone.color().toArgb() }
        Canvas(bitmap).drawCircle(44f, 44f, 20f, paint)
        CarIcon.Builder(IconCompat.createWithBitmap(bitmap)).build()
    }
}
