// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Secrets that never leave this device (V-Musik's YouTube Music sign-in, owner 2026-12-05): sealed
 * with an AES key made inside the Android Keystore (it can't be exported, so a copy of the file is
 * useless anywhere else) and kept in the folder Android's own backup skips (`noBackupFilesDir`).
 * Dart: `lib/services/music/ytm_account.dart` (`SecretFile`).
 */
object SecretBox {
    private const val ALIAS = "vespertv_secret_box"
    private const val IV_BYTES = 12

    fun connect(context: Context, messenger: BinaryMessenger) {
        MethodChannel(messenger, "vespertv/secret_box").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "dir" -> result.success(context.noBackupFilesDir.absolutePath)
                    "seal" -> result.success(seal(call.argument<String>("text") ?: ""))
                    "open" -> result.success(open(call.argument<String>("box") ?: ""))
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("secret_box", e.javaClass.simpleName, null)
            }
        }
    }

    private fun key(create: Boolean): SecretKey? {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getEntry(ALIAS, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        if (!create) return null
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return generator.generateKey()
    }

    /** [text] sealed: base64 of IV + ciphertext + tag. */
    fun seal(text: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key(true))
        val sealed = cipher.doFinal(text.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(cipher.iv + sealed, Base64.NO_WRAP)
    }

    /** The text, or null when this device can't open it (another device's file, the key gone). */
    fun open(box: String): String? {
        val key = key(false) ?: return null
        return try {
            val raw = Base64.decode(box, Base64.NO_WRAP)
            if (raw.size <= IV_BYTES) return null
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, raw, 0, IV_BYTES))
            String(cipher.doFinal(raw, IV_BYTES, raw.size - IV_BYTES), Charsets.UTF_8)
        } catch (e: Exception) {
            null
        }
    }
}
