package com.openvibes.eyepatch.data

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive

/** What the hub says, as in CONTRACT.md. Everything has a default: the contract may grow. */
val lenient = Json { ignoreUnknownKeys = true; coerceInputValues = true; encodeDefaults = true; explicitNulls = false }

@Serializable data class HubInfo(val name: String = "Hub", val version: String = "")
@Serializable data class Sources(val hub: HubInfo = HubInfo(), val eyes: List<Eye> = emptyList(), val ears: List<Ear> = emptyList(), val studios: List<Studio> = emptyList())

@Serializable data class Focus(val auto: Boolean = true, val value: Double? = null, val min: Double = 0.0, val max: Double = 0.0, val finding: Boolean = false)
@Serializable data class PhoneLens(val id: String, val label: String = "Camera", val facing: String = "back", @SerialName("min_zoom") val minZoom: Float = 1f, @SerialName("max_zoom") val maxZoom: Float = 1f)
@Serializable data class PhoneInfo(
    val model: String = "", val lenses: List<PhoneLens> = emptyList(), val lens: String? = null, val zoom: Float = 1f, val torch: Boolean = false,
    @SerialName("has_torch") val hasTorch: Boolean = false, val rotation: Int = 0, val battery: Int? = null, val charging: Boolean = false,
)

@Serializable data class Eye(
    val id: String, val name: String = "Camera", val kind: String = "usb", val state: String = "off", val message: String? = null, val online: Boolean = true,
    val size: List<Int>? = null, val fps: Double? = null, val viewers: Int = 0, val quality: String? = null, val qualities: List<String> = emptyList(), val focus: Focus? = null,
    val controls: Boolean = false, val h264: Boolean = false, val phone: PhoneInfo? = null, val hidden: Boolean = false,
)

@Serializable data class Ear(
    val id: String, val name: String = "Microphone", val kind: String = "mic", val state: String = "off", val message: String? = null, val online: Boolean = true,
    val listeners: Int = 0, val level: Double? = null, val eye: String? = null, val filters: List<String> = emptyList(), val hidden: Boolean = false,
)

@Serializable data class StudioState(
    val eye: String? = null, val ear: String? = null, @SerialName("eye_name") val eyeName: String? = null, @SerialName("ear_name") val earName: String? = null,
    val live: Boolean = false, @SerialName("in_call") val inCall: Boolean = false, val recording: Boolean = false, val hidden: Boolean = false, val muted: Boolean = false,
    val scene: String? = null, val scenes: List<String> = emptyList(), val backdrop: String? = null, val effect: String? = null, val reactions: List<String> = emptyList(),
)
@Serializable data class Studio(val id: String, val name: String = "Mac", val state: StudioState = StudioState(), val online: Boolean = true)

@Serializable data class MenuItem(val value: Int, val name: String)
@Serializable data class Control(
    val id: Int, val name: String, val kind: String = "int", val min: Int = 0, val max: Int = 1, val step: Int = 1, val default: Int = 0, val value: Int = 0,
    val inactive: Boolean = false, val menu: List<MenuItem> = emptyList(),
)

@Serializable data class Claimed(val key: String, val hub: HubInfo = HubInfo())
@Serializable data class Refusal(val error: String = "")

/** A hub this phone is paired with. */
@Serializable data class SavedHub(val id: String, val name: String, val address: String, val key: String)

/** What the hub asks of this phone. */
@Serializable data class Order(
    val type: String = "", val eye: Boolean = false, val ear: Boolean = false, val height: Int = 1080, val fps: Int = 30, val bitrate: Int = 8_000_000,
    val lens: String? = null, val zoom: Float? = null, val torch: Boolean? = null, val count: Int = 0,
)

fun str(s: String?) = JsonPrimitive(s)

/** Where to pair and with what code, from a scanned or tapped link: eyepatch://pair?server=…&code=… */
data class PairLink(val server: String, val code: String) {
    companion object {
        fun read(text: String): PairLink? {
            val m = Regex("^eyepatch://pair/?\\?(.+)$").find(text.trim()) ?: return null
            val q = m.groupValues[1].split('&').mapNotNull { it.split('=', limit = 2).takeIf { p -> p.size == 2 }?.let { p -> p[0] to java.net.URLDecoder.decode(p[1], "UTF-8") } }.toMap()
            val server = q["server"]?.let(::address) ?: return null
            return PairLink(server, q["code"]?.filter(Char::isDigit)?.takeIf { it.length == 6 } ?: return null)
        }

        /** "my-server:8970/app/" → "http://my-server:8970" */
        fun address(typed: String): String? {
            val t = typed.trim().let { if ("://" in it) it else "http://$it" }
            val u = runCatching { java.net.URI(t) }.getOrNull() ?: return null
            if (u.scheme !in listOf("http", "https") || u.host.isNullOrBlank()) return null
            return "${u.scheme}://${u.host}" + if (u.port > 0) ":${u.port}" else if ("://" in typed) "" else ":8970"
        }
    }
}
