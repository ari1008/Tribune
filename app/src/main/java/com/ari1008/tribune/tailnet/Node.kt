// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

package com.ari1008.tribune.tailnet

/** The Tailscale node inside the app, from `Tailnet/` on the branch of the iPhone app (see `build-android.sh` there). */
internal object Node {
    /** False on a device it was not built for. */
    val isAvailable = runCatching { System.loadLibrary("tailnet") }.isSuccess

    external fun interfaces(text: String)
    external fun start(dir: String, name: String, control: String, saved: String): String
    external fun status(): String
    /** The port of this device that leads to [host]:[port], or 0. */
    external fun open(host: String, port: Int): Int
    /** Waits for the keys to change after version seen[0]. Null once the node stopped. */
    external fun nextKeys(seen: IntArray): String?
    external fun wake()
    external fun leave()
}
