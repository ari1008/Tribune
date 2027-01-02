// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.app.NotificationCompat
import androidx.core.content.edit
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import androidx.compose.ui.res.stringResource
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Switch
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.alerts.isTv
import com.ari1008.tribune.people.Viewer
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.widgets.TribuneLink
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/** Tells people that what they asked for can be watched: by a notification, or on a TV, which shows none of ours, in the app. */
class ReadyNews(private val app: TribuneApp) {
    private val saved = app.getSharedPreferences("alerts", Context.MODE_PRIVATE)
    private val _isOn = MutableStateFlow(saved.getBoolean("wantsReady", true))
    val isOn = _isOn.asStateFlow()
    private val key get() = Viewer.key(KEY, app.people.state.value.suffix)
    private val requests = ReadyRequests(
        // Never for a child, nor before someone said who they are.
        here = {
            val people = app.people.state.value
            val center = app.requests
            if (people.childAge != null) null else center.account.value?.let { account -> center.client?.let { ReadyRequests.Here(account, it, key) } }
        },
        isOn = { isOn.value }, read = { saved.getString(it, null) }, write = { key, text -> saved.edit { putString(key, text) } },
    )
    private val turn = Mutex()

    fun want(isOn: Boolean) {
        saved.edit { putBoolean("wantsReady", isOn) }; _isOn.value = isOn
        if (isOn) app.background.launch { refresh() } else {
            app.people.state.value.viewers.forEach { requests.forget(Viewer.key(KEY, it.suffix)) }
            leave()
        }
    }
    fun forget(who: String) = requests.forget(Viewer.key(KEY, who))

    /** On a phone or a tablet, looks and notifies. On a TV it only learns what is asked for: [ReadyNotice] says the rest. */
    suspend fun refresh() {
        turn.withLock {
            if (isTv(app)) { withContext(Dispatchers.Main) { look() }; return }
            val news = withContext(Dispatchers.Main) { look() }
            // Without the permission they are not lost: they come once it is given.
            if (news.isNotEmpty() && mayNotify()) { ReadyRequests.messages(news).forEach(::tell); requests.markTold(news) }
            ReadyJob.schedule(app, isOn.value && app.requests.account.value != null, requests.isWaiting)
        }
    }

    /** Pages that show these titles ask for them again. */
    private suspend fun look(): List<Requested> = requests.check().also { news -> if (news.isNotEmpty()) app.requests.arrived(news.map { it.request.key }) }

    private fun mayNotify() = app.getSystemService(NotificationManager::class.java).areNotificationsEnabled() &&
        (Build.VERSION.SDK_INT < 33 || app.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED)

    private fun tell(news: List<Requested>) {
        val manager = app.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(NotificationChannel(CHANNEL, app.getString(R.string.ready_channel), NotificationManager.IMPORTANCE_DEFAULT))
        val (title, text) = words(app, news)
        val open = PendingIntent.getActivity(app, 0, TribuneLink.wanted(app, news.singleOrNull()?.request?.key), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val note: Notification = NotificationCompat.Builder(app, CHANNEL).setSmallIcon(R.drawable.ic_ready).setContentTitle(title).setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text)).setDefaults(NotificationCompat.DEFAULT_ALL).setContentIntent(open).setAutoCancel(true).build()
        runCatching { manager.notify(KEY, news[0].request.id.hashCode(), note) }
    }

    /** Someone else takes the device: these were for the last person. */
    fun leave() {
        val manager = app.getSystemService(NotificationManager::class.java)
        manager.activeNotifications.filter { it.tag == KEY }.forEach { manager.cancel(KEY, it.id) }
        cameForward()
    }

    // In the app, on a TV

    private var lookedAt = 0L
    /** The app opens, or comes back: time to look again. */
    fun cameForward() { lookedAt = 0; if (!isTv(app)) app.background.launch { refresh() } }
    /** Shows what arrived with [show], once a quarter of an hour. A message cut short comes back. */
    internal suspend fun watch(show: suspend (List<Requested>) -> Unit) {
        while (true) {
            delay((lookedAt + EVERY_MS - System.currentTimeMillis()).coerceIn(0, EVERY_MS))
            lookedAt = System.currentTimeMillis()
            val news = look()
            try { ReadyRequests.messages(news).forEach { show(it) } } catch (e: CancellationException) { lookedAt = 0; throw e }
            requests.markTold(news)
        }
    }

    companion object {
        private const val KEY = "ready"
        private const val CHANNEL = "ready"
        private const val EVERY_MS = 15 * 60_000L

        fun words(context: Context, news: List<Requested>): Pair<String, String> {
            val one = news.singleOrNull() ?: return context.getString(R.string.ready_many, news.size) to news.joinToString(", ") { it.title.name }
            // Its season, when one alone was asked for.
            val season = one.request.seasonNumbers.singleOrNull()?.takeIf { !one.title.key.isFilm }
            return context.getString(if (one.title.key.isFilm) R.string.ready_film else R.string.ready_series) to
                if (season == null) one.title.name else context.getString(R.string.ready_season, one.title.name, season)
        }
    }
}

/** Looks with the app closed: more often while something asked for is on its way. */
class ReadyJob : JobService() {
    private var work: Job? = null
    override fun onStartJob(params: JobParameters): Boolean {
        val app = application as TribuneApp
        work = app.background.launch { app.ready.refresh(); jobFinished(params, false) }
        return true
    }
    override fun onStopJob(params: JobParameters): Boolean { work?.cancel(); return true }

    companion object {
        private const val ID = 5
        fun schedule(context: Context, isWanted: Boolean, isWaiting: Boolean) {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            if (!isWanted) return scheduler.cancel(ID)
            val every = if (isWaiting) 30 * 60_000L else 4 * 3_600_000L
            // Planned again, it would start its wait over.
            if (scheduler.allPendingJobs.any { it.id == ID && it.intervalMillis == every }) return
            scheduler.schedule(JobInfo.Builder(ID, ComponentName(context, ReadyJob::class.java)).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setPeriodic(every).setPersisted(true).build())
        }
    }
}

/** Whether to be told. Only for who has somewhere to ask. */
@Composable
fun ReadySwitch(app: TribuneApp) {
    val account by app.requests.account.collectAsStateWithLifecycle()
    val isOn by app.ready.isOn.collectAsStateWithLifecycle()
    if (account != null) Switch(stringResource(R.string.ready_switch), stringResource(if (LocalMetrics.current.isTv) R.string.ready_about_tv else R.string.ready_about), isOn, onChange = app.ready::want)
}

/** "Ton film est prêt", at the top of a TV's main pages for a few seconds. It never takes the remote. */
@Composable
fun ReadyNotice(app: TribuneApp, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    var shown by remember { mutableStateOf<Pair<String, String>?>(null) }
    var isUp by remember { mutableStateOf(false) }
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(owner) {
        owner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            isUp = false
            app.ready.watch { news ->
                shown = ReadyNews.words(context, news); isUp = true
                delay(READING_MS)
                isUp = false
                delay(400)
            }
        }
    }
    AnimatedVisibility(isUp, modifier, enter = fadeIn(), exit = fadeOut()) {
        val (title, text) = shown ?: return@AnimatedVisibility
        // Below the bar and its button.
        Row(
            Modifier.padding(top = 84.dp, end = 40.dp).widthIn(max = 520.dp).background(Palette.raisedPanel, RoundedCornerShape(18.dp)).padding(horizontal = 20.dp, vertical = 14.dp).semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
            Arrangement.spacedBy(16.dp), Alignment.CenterVertically,
        ) {
            Icon(Icons.checkFilled, null, Modifier.size(28.dp), Palette.text)
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(title, style = Type.label)
                Text(text, color = Palette.secondary, style = Type.small, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

private const val READING_MS = 8_000L
