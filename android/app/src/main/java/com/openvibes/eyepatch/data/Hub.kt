package com.openvibes.eyepatch.data

import java.io.IOException
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlin.math.min
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

/** Something a person can read. `gone` means the hub no longer knows this phone. */
class HubProblem(message: String, val gone: Boolean = false) : IOException(message)

enum class Reach { Connecting, Open, Away, Refused }

val http: OkHttpClient = OkHttpClient.Builder().connectTimeout(6, TimeUnit.SECONDS).readTimeout(20, TimeUnit.SECONDS).pingInterval(12, TimeUnit.SECONDS).build()

/** One hub: its live list of cameras and microphones, and everything that can be asked of it. */
class Hub(val saved: SavedHub, private val scope: CoroutineScope) {
    val sources = MutableStateFlow(Sources())
    val reach = MutableStateFlow(Reach.Connecting)
    private var job: Job? = null
    private var socket: WebSocket? = null
    private val bell = Channel<Unit>(Channel.CONFLATED)

    fun open() {
        if (job?.isActive == true) return
        job = scope.launch(Dispatchers.IO) {
            var tries = 0
            while (isActive) {
                val end = Channel<Int>(Channel.CONFLATED)
                socket = http.newWebSocket(request("events"), object : WebSocketListener() {
                    override fun onOpen(webSocket: WebSocket, response: Response) { reach.value = Reach.Open; tries = 0 }
                    override fun onMessage(webSocket: WebSocket, text: String) { runCatching { lenient.decodeFromString<Sources>(text) }.onSuccess { sources.value = it } }
                    override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { webSocket.close(1000, null); end.trySend(code) }
                    override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) { end.trySend(response?.code ?: 0) }
                })
                val why = end.receive()
                if (why == 401 || why == 403 || why == 4401) { reach.value = Reach.Refused; return@launch }
                if (tries > 0) reach.value = Reach.Away
                kotlinx.coroutines.withTimeoutOrNull(min(10_000L, 600L shl min(tries, 4))) { bell.receive() }
                tries++
            }
        }
    }
    fun close() { job?.cancel(); job = null; socket?.close(1000, null); socket = null }
    /** The network came back: don't wait out the pause. */
    fun nudge() { bell.trySend(Unit) }

    fun request(path: String): Request = Request.Builder().url("${saved.address}/api/v1/$path").header("Authorization", "Bearer ${saved.key}").build()

    suspend fun call(path: String, body: Map<String, Any?>? = null, method: String = if (body == null) "GET" else "POST"): String =
        send(request(path).newBuilder().method(method, if (method == "GET") null else json(body ?: emptyMap()).toRequestBody(jsonType)).build())

    suspend fun act(studio: String, action: String, value: Any? = null) { call("studios/$studio/do", buildMap { put("action", action); if (value != null) put("value", value) }) }
    suspend fun controls(eye: String): List<Control> = lenient.decodeFromString(call("eyes/$eye/controls"))
    suspend fun turn(eye: String, id: Int, value: Int): List<Control> = lenient.decodeFromString(call("eyes/$eye/controls", mapOf("id" to id, "value" to value)))
    suspend fun picture(eye: String): ByteArray = withContext(Dispatchers.IO) { http.newCall(request("eyes/$eye/frame.jpg")).execute().use { r -> if (!r.isSuccessful) throw problem(r); r.body!!.bytes() } }

    companion object {
        private val jsonType = "application/json".toMediaType()
        private fun json(m: Map<String, Any?>): String = JsonObject(m.mapValues { element(it.value) }).toString()
        private fun element(v: Any?): JsonElement = when (v) { null -> JsonNull; is Boolean -> JsonPrimitive(v); is Number -> JsonPrimitive(v); else -> JsonPrimitive(v.toString()) }

        private fun problem(r: Response): HubProblem {
            val said = runCatching { lenient.decodeFromString<Refusal>(r.body!!.string()).error }.getOrNull()
            return HubProblem(said?.takeIf { it.isNotBlank() } ?: "The hub answered ${r.code}.", r.code == 401)
        }
        private suspend fun send(q: Request): String = withContext(Dispatchers.IO) {
            try { http.newCall(q).execute().use { r -> if (!r.isSuccessful) throw problem(r); r.body!!.string() } }
            catch (e: HubProblem) { throw e }
            catch (e: IOException) { throw HubProblem("${q.url.host} isn't answering. Is your VPN on?") }
        }

        /** Trades a six-digit code for a key of this phone's own. */
        suspend fun join(link: PairLink, name: String): SavedHub {
            val found = runCatching { lenient.parseToJsonElement(send(Request.Builder().url("${link.server}/api/v1/health").build())).jsonObject["app"] }.getOrElse { if (it is CancellationException) throw it; throw if (it is HubProblem) it else HubProblem("That address isn't an Eyepatch hub.") }
            if (found != JsonPrimitive("eyepatch")) throw HubProblem("That address isn't an Eyepatch hub.")
            val got = lenient.decodeFromString<Claimed>(send(Request.Builder().url("${link.server}/api/v1/pair/claim").post(json(mapOf("code" to link.code, "name" to name, "kind" to "phone")).toRequestBody(jsonType)).build()))
            return SavedHub(UUID.randomUUID().toString(), got.hub.name, link.server, got.key)
        }
    }
}
