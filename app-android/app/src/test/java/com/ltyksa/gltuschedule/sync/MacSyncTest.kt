package com.ltyksa.gltuschedule.sync

import org.junit.Assert.*
import org.junit.Test
import org.json.JSONObject
import java.io.File

class MacSyncTest {
    @Test fun scanValidatesVersionAndServiceIdentity() {
        val pin = fingerprint("schedule".toByteArray())
        val payload = JSONObject().put("version",1).put("pin",pin)
            .put("service","GLTU-"+pin.take(12)).put("code","x".repeat(64))
        assertEquals(pin, checkedPairing(payload.toString()).getString("pin"))
        assertTrue(runCatching { checkedPairing(payload.put("version",2).toString()) }.isFailure)
        assertTrue(runCatching { checkedPairing(payload.put("version",1).put("service","wrong").toString()) }.isFailure)
        assertTrue(runCatching { checkedPairing("https://example.org") }.isFailure)
    }

    @Test fun sharedFixture() {
        val data = JSONObject(File("../../docs/sync/snapshot.json").readText())
        assertEquals(1,data.getInt("version"))
        val list = data.getJSONArray("events")
        assertFalse(list.getJSONObject(0).getBoolean("exam"))
        assertTrue(list.getJSONObject(1).getBoolean("exam"))
        assertTrue(list.getJSONObject(1).getLong("start") < list.getJSONObject(0).getLong("end"))
    }
}
