// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build

object MusicOutputs {

    data class Output(val key: String, val kind: String, val name: String)

    data class Device(val type: Int, val productName: String, val address: String)

    private const val SPEAKER = 2
    private const val WIRED_HEADSET = 3
    private const val WIRED_HEADPHONES = 4
    private const val LINE_ANALOG = 5
    private const val LINE_DIGITAL = 6
    private const val BLUETOOTH_A2DP = 8
    private const val HDMI = 9
    private const val HDMI_ARC = 10
    private const val USB_DEVICE = 11
    private const val USB_ACCESSORY = 12
    private const val DOCK = 13
    private const val AUX_LINE = 19
    private const val USB_HEADSET = 22
    private const val HEARING_AID = 23
    private const val BLE_HEADSET = 26
    private const val BLE_SPEAKER = 27
    private const val HDMI_EARC = 29
    private const val DOCK_ANALOG = 31

    fun kindOf(type: Int): String? = when (type) {
        SPEAKER -> "speaker"
        WIRED_HEADSET, WIRED_HEADPHONES -> "wired"
        BLUETOOTH_A2DP, BLE_HEADSET, BLE_SPEAKER -> "bluetooth"
        HDMI -> "hdmi"
        HDMI_ARC, HDMI_EARC -> "hdmi_arc"
        USB_DEVICE, USB_ACCESSORY, USB_HEADSET -> "usb"
        LINE_ANALOG, AUX_LINE -> "line"
        LINE_DIGITAL -> "digital"
        DOCK, DOCK_ANALOG -> "dock"
        HEARING_AID -> "hearing"
        else -> null
    }

    private val order = listOf(
        "speaker", "wired", "usb", "bluetooth", "hearing", "hdmi", "hdmi_arc", "digital", "line", "dock",
    )

    fun keyOf(device: Device): String? {
        val kind = kindOf(device.type) ?: return null
        val id = device.address.trim().ifEmpty { device.productName.trim() }
        return "$kind|$id"
    }

    fun pick(devices: List<Device>): List<Output> {
        val seen = mutableSetOf<String>()
        val out = mutableListOf<Output>()
        for (d in devices) {
            val key = keyOf(d) ?: continue
            if (!seen.add(key)) continue
            out += Output(key, kindOf(d.type)!!, d.productName.trim())
        }
        return out.sortedBy { order.indexOf(it.kind) }
    }

    fun guessInUse(outputs: List<Output>): String? {
        val rank = listOf("hearing", "bluetooth", "usb", "wired", "dock", "line", "hdmi_arc", "hdmi", "digital", "speaker")
        return outputs.minByOrNull { rank.indexOf(it.kind).let { r -> if (r < 0) rank.size else r } }?.key
    }

    private fun deviceOf(info: AudioDeviceInfo) = Device(
        type = info.type,
        productName = info.productName?.toString().orEmpty(),
        address = if (Build.VERSION.SDK_INT >= 28) info.address.orEmpty() else "",
    )

    private fun outputsOf(context: Context): List<Pair<Device, AudioDeviceInfo>> {
        val audio = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return emptyList()
        return audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).filter { it.isSink }.map { deviceOf(it) to it }
    }

    fun find(context: Context, key: String?): AudioDeviceInfo? {
        if (key == null) return null
        return outputsOf(context).firstOrNull { keyOf(it.first) == key }?.second
    }

    fun describe(context: Context, preferred: String?): List<Map<String, Any?>> {
        val devices = outputsOf(context)
        val outputs = pick(devices.map { it.first })
        val inUse = when {
            preferred != null && outputs.any { it.key == preferred } -> preferred
            else -> systemChoice(context) ?: guessInUse(outputs)
        }
        return outputs.map { o ->
            mapOf("id" to o.key, "kind" to o.kind, "name" to o.name, "inUse" to (o.key == inUse))
        }
    }

    private fun systemChoice(context: Context): String? {
        if (Build.VERSION.SDK_INT < 33) return null
        val audio = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return null
        return try {
            val music = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                .build()
            audio.getAudioDevicesForAttributes(music).firstNotNullOfOrNull { keyOf(deviceOf(it)) }
        } catch (e: RuntimeException) {
            null
        }
    }
}
