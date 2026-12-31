// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.update

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.edit
import com.ari1008.tribune.BuildConfig
import com.ari1008.tribune.MainActivity
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.alerts.isTv
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.recording.RecordingState
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.services.ServiceHttp
import java.io.IOException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.SerializationException
import okhttp3.OkHttpClient
import okhttp3.Request

sealed interface UpdateStep {
    data object Offered : UpdateStep
    /** Android wants the person's word before Tribune installs anything. */
    data object Permission : UpdateStep
    data class Downloading(val progress: Float) : UpdateStep
    /** Android's own question, to be shown over the app. */
    data class Question(val screen: Intent) : UpdateStep
    /** [question] was shown and has had no answer: coming back by the app's icon closes Android's window without a word. */
    data class Installing(val question: Intent? = null) : UpdateStep
    data class Failed(val why: UpdateTrouble) : UpdateStep
}
enum class UpdateTrouble { NETWORK, WRONG_FILE, NO_SPACE, RECORDING, REFUSED }
enum class Look { NOT_YET, LOOKING, DONE, FAILED }

data class UpdateState(
    /** The version after this one, if there is one. */
    val release: AppRelease? = null,
    val step: UpdateStep = UpdateStep.Offered,
    /** Whether the window that offers it is up. */
    val isOpen: Boolean = false,
    val look: Look = Look.NOT_YET,
)

/** Looks for a newer Tribune when the app opens, and installs it when the person says so. */
class UpdateCenter(private val app: TribuneApp, http: OkHttpClient) {
    private val saved = app.getSharedPreferences("updates", Context.MODE_PRIVATE)
    private val service = ServiceHttp(http)
    private val installer = UpdateInstaller(app, http)
    private val _state = MutableStateFlow(UpdateState())
    val state = _state.asStateFlow()
    private var work: Job? = null
    private var session: Int? = null
    private var lookedAt = 0L

    /** The app opens, or comes back. */
    fun cameForward() {
        val now = System.currentTimeMillis()
        // Android may close the app as the permission is given: what was asked for goes on.
        if (now - saved.getLong(ASKED, 0) in 0..PERMISSION_MS && installer.isAllowed) {
            saved.edit { remove(ASKED) }
            app.background.launch { if (state.value.release == null) look(); if (state.value.release != null) start() }
        } else if (now - lookedAt !in 0..EVERY_MS) app.background.launch { look() }
    }

    /** The person asks. */
    fun lookNow() { app.background.launch { look(); if (state.value.release != null) open() } }

    private suspend fun look() {
        if (state.value.look == Look.LOOKING || work?.isActive == true) return
        val current = Version.of(BuildConfig.VERSION_NAME) ?: return
        _state.update { it.copy(look = Look.LOOKING) }
        val found = try {
            AppReleases.newest(service.ask(Request.Builder().url(AppReleases.ADDRESS).build()).checked().text, current)
        } catch (_: ServiceError) { return _state.update { it.copy(look = Look.FAILED) } } catch (_: SerializationException) { return _state.update { it.copy(look = Look.FAILED) } }
        val now = System.currentTimeMillis()
        lookedAt = now
        val isPutOff = found != null && saved.getString(LATER, null) == "${found.version}" && now - saved.getLong(LATER_AT, 0) in 0..LATER_MS
        _state.update { it.copy(release = found, look = Look.DONE, isOpen = it.isOpen || found != null && !isPutOff) }
    }

    fun open() = _state.update { it.copy(isOpen = it.release != null) }

    /** Put off, or stopped on the way. */
    fun close() {
        saved.edit { putString(LATER, "${state.value.release?.version}"); putLong(LATER_AT, System.currentTimeMillis()); remove(ASKED) }
        work?.cancel()
        session?.let(installer::discard); session = null
        _state.update { it.copy(isOpen = false, step = UpdateStep.Offered) }
    }

    fun start() {
        val release = state.value.release ?: return
        if (work?.isActive == true) return
        if (!installer.isAllowed) return _state.update { it.copy(isOpen = true, step = UpdateStep.Permission) }
        fetch(release)
    }

    /** The settings are about to open. */
    fun askedPermission() = saved.edit { putLong(ASKED, System.currentTimeMillis()) }

    /** For a device that has no such setting: Android's own window then says what it needs. */
    fun startAnyway() { state.value.release?.let(::fetch) }

    private fun fetch(release: AppRelease) {
        if (isRecording) return fail(UpdateTrouble.RECORDING)
        _state.update { it.copy(isOpen = true, step = UpdateStep.Downloading(0f)) }
        work = app.background.launch {
            try {
                val id = installer.download(release) { done -> _state.update { if (it.step is UpdateStep.Downloading) it.copy(step = UpdateStep.Downloading(done)) else it } }
                session = id
                // One may have begun meanwhile, and the installation would cut it.
                if (isRecording) { installer.discard(id); session = null; return@launch fail(UpdateTrouble.RECORDING) }
                saved.edit(commit = true) { putString(INSTALLING, "${release.version}") }
                _state.update { it.copy(step = UpdateStep.Installing()) }
                installer.install(id)
            } catch (_: WrongFile) { fail(UpdateTrouble.WRONG_FILE) } catch (_: ServerError) { fail(UpdateTrouble.NETWORK) }
            catch (_: IOException) { fail(if (app.cacheDir.usableSpace < 2 * release.bytes) UpdateTrouble.NO_SPACE else UpdateTrouble.NETWORK) }
        }
    }

    private val isRecording get() = app.recordings.all.value.any { it.isRunning || it.state == RecordingState.COPYING }
    private fun fail(why: UpdateTrouble) = _state.update { it.copy(step = UpdateStep.Failed(why)) }

    /** Android's window was put up: the rest is up to the person. */
    fun questionShown(question: Intent) = _state.update { it.copy(step = UpdateStep.Installing(question)) }

    /** Success is never heard here: Android closes the app to replace it. */
    internal fun answered(id: Int, status: Int, question: Intent?) {
        if (id != session) return
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION && question != null) return _state.update { it.copy(step = UpdateStep.Question(question)) }
        session = null
        when (status) {
            PackageInstaller.STATUS_SUCCESS -> Unit
            // The person said no.
            PackageInstaller.STATUS_FAILURE_ABORTED -> _state.update { it.copy(step = UpdateStep.Offered) }
            PackageInstaller.STATUS_FAILURE_STORAGE -> fail(UpdateTrouble.NO_SPACE)
            else -> fail(UpdateTrouble.REFUSED)
        }
    }

    /** The new version runs for the first time, with nothing on screen: Android lets no app open itself. A TV shows no notification. */
    internal fun installed() {
        if (saved.getString(INSTALLING, null) == null) return
        saved.edit { remove(INSTALLING) }
        if (isTv(app)) return
        val manager = app.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(NotificationChannel(CHANNEL, app.getString(R.string.update_channel), NotificationManager.IMPORTANCE_DEFAULT))
        val open = PendingIntent.getActivity(app, 0, Intent(app, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val note = NotificationCompat.Builder(app, CHANNEL).setSmallIcon(R.drawable.ic_ready).setContentTitle(app.getString(R.string.update_done))
            .setContentText(app.getString(R.string.update_done_about, BuildConfig.VERSION_NAME)).setContentIntent(open).setAutoCancel(true).build()
        // Without the permission it is simply not shown.
        try { manager.notify(CHANNEL, 0, note) } catch (_: SecurityException) { }
    }

    private companion object {
        const val ASKED = "askedPermissionAt"
        const val LATER = "later"
        const val LATER_AT = "laterAt"
        const val INSTALLING = "installing"
        const val CHANNEL = "updates"
        const val EVERY_MS = 6 * 3_600_000L
        /** Put off, it is offered again after this. */
        const val LATER_MS = 3 * 86_400_000L
        const val PERMISSION_MS = 15 * 60_000L
    }
}
