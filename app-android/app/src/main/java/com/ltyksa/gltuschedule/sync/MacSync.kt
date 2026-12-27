package com.ltyksa.gltuschedule.sync

import android.content.Context
import android.util.AtomicFile
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import androidx.compose.runtime.*
import kotlinx.coroutines.*
import okhttp3.*
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.UUID
import java.util.concurrent.TimeUnit
import javax.net.ssl.*

internal fun fingerprint(bytes: ByteArray) =
    MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

internal fun checkedPairing(raw: String) = JSONObject(raw).apply {
    require(getInt("version") == 1 && getString("pin").matches(Regex("[0-9a-f]{64}")))
    require(getString("code").length in 32..128 && !has("token"))
    require(getString("service") == "GLTU-"+getString("pin").take(12))
}

@Suppress("DEPRECATION")
internal class MacSync(private val context: Context) {
    private val nsd = context.getSystemService(NsdManager::class.java)
    private val file = AtomicFile(File(context.noBackupFilesDir, "mac-pair.json"))
    private fun persist(info: JSONObject) {
        val stream = file.startWrite()
        try {
            stream.write(info.toString().toByteArray())
            file.finishWrite(stream)
        } catch (e: Exception) {
            file.failWrite(stream)
            throw e
        }
    }
    private var pair = runCatching { JSONObject(file.readFully().decodeToString()) }.getOrNull()
    private var job: Job? = null
    private var pending = false
    var status by mutableStateOf(if (pair == null) "未配对" else "等待连接")
        private set
    var paired by mutableStateOf(pair != null)
        private set

    fun scan(raw: String) {
        val info = runCatching { checkedPairing(raw) }.getOrNull()
        if (info == null) { status = "二维码无效，请扫描 Mac 配对码"; return }
        stop()
        pair = info.put("owner", owner(context)).put("sourceId",UUID.randomUUID().toString())
        paired = false
        pending = true
        start()
    }

    fun forget() {
        stop()
        file.delete()
        pair = null
        paired = false
        status = "已清除此手机的配对，请同时在 Mac 解绑"
    }

    fun stop() { job?.cancel(); job = null }
    fun refresh() { stop(); start() }
    fun start() {
        val info = pair ?: return
        if (job?.isActive == true) return
        job = CoroutineScope(Dispatchers.Main.immediate).launch {
            while (isActive) {
                if (info.getString("owner") != owner(context)) {
                    status = "账号已切换，请重新配对"
                    break
                }
                status = "正在查找 Mac…"
                try {
                    val service = withTimeoutOrNull(12000) { discover(info.getString("service")) }
                    if (service != null) connect(info, service)
                    else status = "未找到 Mac，请检查同一局域网及设备隔离"
                } catch (e: CancellationException) { throw e }
                catch (_: Exception) { status = "同步失败，请检查网络和配对状态" }
                delay(15000)
            }
        }
    }

    private suspend fun discover(name: String): NsdServiceInfo {
        val result = CompletableDeferred<NsdServiceInfo>()
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(t: String) {}
            override fun onDiscoveryStopped(t: String) {}
            override fun onStopDiscoveryFailed(t: String, error: Int) {}
            override fun onStartDiscoveryFailed(t: String, error: Int) { result.completeExceptionally(Exception()) }
            override fun onServiceLost(s: NsdServiceInfo) {}
            override fun onServiceFound(s: NsdServiceInfo) {
                if (s.serviceName != name) return
                nsd.resolveService(s, object : NsdManager.ResolveListener {
                    override fun onServiceResolved(found: NsdServiceInfo) { result.complete(found) }
                    override fun onResolveFailed(s: NsdServiceInfo, code: Int) { result.completeExceptionally(Exception()) }
                })
            }
        }
        nsd.discoverServices("_gltuschedule._tcp.",NsdManager.PROTOCOL_DNS_SD,listener)
        return try { result.await() } finally { runCatching { nsd.stopServiceDiscovery(listener) } }
    }

    private suspend fun connect(info: JSONObject, service: NsdServiceInfo) = coroutineScope {
        val pin = info.getString("pin")
        val trust = object : X509TrustManager {
            override fun getAcceptedIssuers() = emptyArray<X509Certificate>()
            override fun checkClientTrusted(c: Array<X509Certificate>, a: String) { throw CertificateException() }
            override fun checkServerTrusted(c: Array<X509Certificate>, a: String) {
                if (c.isEmpty() || fingerprint(c[0].encoded) != pin) throw CertificateException()
                c[0].checkValidity()
            }
        }
        val tls = SSLContext.getInstance("TLS").apply { init(null,arrayOf(trust),null) }
        val client = OkHttpClient.Builder().sslSocketFactory(tls.socketFactory,trust)
            .hostnameVerifier { _, session -> fingerprint(session.peerCertificates.first().encoded) == pin }
            .followRedirects(false).pingInterval(25,TimeUnit.SECONDS).build()
        val endpoint = HttpUrl.Builder().scheme("https").host(service.host.hostAddress!!).port(service.port).build()
        val done = CompletableDeferred<Unit>()
        var ready = false
        var force = true
        val source = info.getString("sourceId")
        val hello = JSONObject().put("type","hello").put("sourceId",source)
            .put("credential",info.optString("token",info.optString("code"))).toString()
        val socket = client.newWebSocket(Request.Builder().url(endpoint).build(),object: WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) { webSocket.send(hello) }
            override fun onMessage(webSocket: WebSocket, text: String) {
                launch(Dispatchers.Main) {
                    val msg = runCatching { JSONObject(text) }.getOrNull() ?: return@launch
                    when(msg.optString("type")) {
                        "ready" -> {
                            if (pending) {
                                val token = msg.optString("token")
                                if (token.isBlank()) { done.complete(Unit); return@launch }
                                info.remove("code")
                                info.put("token",token)
                                persist(info)
                                paired = true
                                pending = false
                            }
                            ready = true
                        }
                        "requestSnapshot" -> force = true
                        "ack" -> status = "已同步 · "+java.time.LocalTime.now().toString().take(5)
                        "error" -> { status = "Mac 拒绝同步，请检查配对"; done.complete(Unit) }
                    }
                }
            }
            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) { done.complete(Unit) }
            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) { done.complete(Unit) }
            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { done.complete(Unit) }
        })
        try {
            var previous = ""
            var ticks = 0
            while (!done.isCompleted) {
                if (ready) {
                    val packet = withContext(Dispatchers.IO) { snapshot(context,info.getString("owner")) }
                    val value = packet.toString()
                    if (force || value != previous) {
                        val rev = info.optLong("revision")+1
                        info.put("revision",rev)
                        persist(info)
                        status = "正在同步…"
                        if (!socket.send(packet.put("sourceId",source).put("revision",rev).toString())) break
                        previous = value
                        force = false
                    }
                } else if (++ticks > 12) break
                delay(if (ready) 4000 else 1000)
            }
            if (!status.contains("拒绝")) status = "连接断开，稍后重试"
        } finally { socket.cancel(); client.connectionPool.evictAll() }
    }
}
