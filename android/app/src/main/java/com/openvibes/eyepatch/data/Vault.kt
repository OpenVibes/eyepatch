package com.openvibes.eyepatch.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.content.edit
import java.security.KeyStore
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.serialization.encodeToString

/** The paired hubs, encrypted with a key that never leaves the phone's keystore, and a few plain choices. */
class Vault(context: Context) {
    private val prefs = context.getSharedPreferences("eyepatch", Context.MODE_PRIVATE)
    val hubs = MutableStateFlow(load())
    val using = MutableStateFlow(prefs.getString("using", null))

    /** Stays the same for this install, so the hub knows this phone again. */
    val uid: String = prefs.getString("uid", null) ?: UUID.randomUUID().toString().also { prefs.edit { putString("uid", it) } }

    fun add(h: SavedHub) { hubs.value = hubs.value.filter { it.address != h.address } + h; save(); use(h.id) }
    fun forget(id: String) { hubs.value = hubs.value.filter { it.id != id }; save(); if (using.value == id) use(hubs.value.firstOrNull()?.id) }
    fun use(id: String?) { using.value = id; prefs.edit { putString("using", id) } }

    fun flag(name: String, fallback: Boolean) = prefs.getBoolean(name, fallback)
    fun flag(name: String, on: Boolean?) = prefs.edit { if (on == null) remove(name) else putBoolean(name, on) }
    fun text(name: String) = prefs.getString(name, null)
    fun keep(name: String, value: String?) = prefs.edit { putString(name, value) }

    private fun load(): List<SavedHub> = runCatching { lenient.decodeFromString<List<SavedHub>>(open(prefs.getString("hubs", null) ?: return emptyList())) }.getOrDefault(emptyList())
    private fun save() = prefs.edit { putString("hubs", close(lenient.encodeToString(hubs.value))) }

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey("hubs", null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder("hubs", KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT).setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    private fun close(plain: String): String { val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }; return Base64.encodeToString(c.iv + c.doFinal(plain.toByteArray()), Base64.NO_WRAP) }
    private fun open(sealed: String): String { val b = Base64.decode(sealed, Base64.NO_WRAP); val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, b, 0, 12)) }; return String(c.doFinal(b, 12, b.size - 12)) }
}
