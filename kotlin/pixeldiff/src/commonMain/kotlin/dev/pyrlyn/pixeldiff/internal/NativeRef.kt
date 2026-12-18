// SPDX-License-Identifier: Apache-2.0
package dev.pyrlyn.pixeldiff.internal

import kotlin.concurrent.atomics.AtomicBoolean
import kotlin.concurrent.atomics.AtomicLong

/**
 * Owns one core handle and frees it exactly once.
 *
 * The C ABI is thread-safe "as long as a handle is not freed while in use", so every call goes
 * through [borrow], which counts active users. [close] marks the handle closed; it is freed right
 * away when nobody is using it, otherwise by the last user on its way out. After [close] new
 * borrows throw [IllegalStateException], so a closed object can never reach freed memory, even
 * when [close] races with calls on other threads or a cleaner runs while a method is still
 * executing (the owner may become unreachable before its last native call returns).
 */
internal class NativeRef(private val handle: Long, private val free: (Long) -> Unit, private val what: String) {
    // Bit 62 marks "closed"; the low bits count active borrows.
    private val state = AtomicLong(0L)
    private val freed = AtomicBoolean(false)

    val isClosed: Boolean get() = state.load() and CLOSED != 0L

    fun <R> borrow(block: (Long) -> R): R {
        acquire()
        try {
            return block(handle)
        } finally {
            releaseBorrow()
        }
    }

    private fun acquire() {
        while (true) {
            val s = state.load()
            check(s and CLOSED == 0L) { "$what is closed" }
            if (state.compareAndSet(s, s + 1)) return
        }
    }

    private fun releaseBorrow() {
        if (state.addAndFetch(-1L) == CLOSED) freeOnce()
    }

    /** Idempotent. */
    fun close() {
        while (true) {
            val s = state.load()
            if (s and CLOSED != 0L) return
            if (state.compareAndSet(s, s or CLOSED)) {
                if (s == 0L) freeOnce()
                return
            }
        }
    }

    private fun freeOnce() {
        if (freed.compareAndSet(false, true)) free(handle)
    }

    private companion object {
        const val CLOSED: Long = 1L shl 62
    }
}

/**
 * Frees [ref] when [owner] becomes unreachable without [NativeRef.close]. The returned object
 * must be kept in a field of [owner] (Kotlin/Native cleaners stop working once collected).
 */
internal expect fun registerCleaner(owner: Any, ref: NativeRef): Any
