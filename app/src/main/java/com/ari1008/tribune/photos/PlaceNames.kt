// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.photos

import android.content.Context
import android.location.Address
import android.location.Geocoder
import android.os.Build
import android.util.LruCache
import java.io.IOException
import java.util.Locale
import kotlin.coroutines.resume
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** The town a photo was taken in, as the device's own service says it. Asked for one photo at a time, and only when its details are open. */
object PlaceNames {
    private val known = LruCache<String, String>(200)

    suspend fun of(context: Context, latitude: Double, longitude: Double, locale: Locale): String? {
        if (latitude !in -90.0..90.0 || longitude !in -180.0..180.0 || !Geocoder.isPresent()) return null
        // About a hundred metres: the photos of one walk ask once, and nobody is told the exact spot.
        val (lat, lon) = near(latitude) to near(longitude)
        val key = "$lat,$lon,$locale"
        known[key]?.let { return it }
        val found = withTimeoutOrNull(8_000) { ask(Geocoder(context, locale), lat, lon) } ?: return null
        return name(found.subLocality, found.locality ?: found.subAdminArea ?: found.adminArea, found.countryName)?.also { known.put(key, it) }
    }

    private suspend fun ask(geocoder: Geocoder, latitude: Double, longitude: Double): Address? =
        if (Build.VERSION.SDK_INT >= 33) suspendCancellableCoroutine { waiting ->
            geocoder.getFromLocation(latitude, longitude, 1, object : Geocoder.GeocodeListener {
                override fun onGeocode(addresses: MutableList<Address>) { if (waiting.isActive) waiting.resume(addresses.firstOrNull()) }
                override fun onError(errorMessage: String?) { if (waiting.isActive) waiting.resume(null) }
            })
        } else withContext(Dispatchers.IO) { try { @Suppress("DEPRECATION") geocoder.getFromLocation(latitude, longitude, 1)?.firstOrNull() } catch (_: IOException) { null } }

    internal fun near(degrees: Double) = Math.round(degrees * 1000) / 1000.0
    internal fun name(district: String?, town: String?, country: String?): String? = listOfNotNull(district, town, country).filter { it.isNotBlank() }.distinct().joinToString(", ").ifEmpty { null }
}
