package com.talkerapp.talker

import android.util.Base64
import org.json.JSONObject
import java.time.OffsetDateTime

internal object LedgerArchiveReturn {
    const val FILENAME = "ledger-acknowledgement.json"
    const val MAX_ENVELOPE = 12 * 1024

    fun verify(
        envelope: String,
        prepared: LedgerArchiveStaging.Prepared,
        keyId: String,
        publicKey: String,
    ): String {
        check(envelope.length in 1..MAX_ENVELOPE)
        val signed = JSONObject(envelope)
        check(signed.length() == 2)
        val payload = decode(signed.getString("payload_b64"), 8192)
        val signature = decode(signed.getString("signature_b64"), 80)
        val key = decode(publicKey, 256)
        check(UsbArchiveSignature.verifyLedger(key, keyId, payload, signature))
        val acknowledgement = JSONObject(payload.toString(Charsets.UTF_8))
        check(acknowledgement.length() == 5 &&
            acknowledgement.getString("type") == "talker.usb.ledger.ack.v1" &&
            acknowledgement.getString("key_id") == keyId &&
            acknowledgement.getString("bundle_id") == prepared.id)

        val members = acknowledgement.getJSONArray("transaction_ids")
        check(members.length() == prepared.transactionIds.size)
        check(prepared.transactionIds.indices.all { members.get(it) == prepared.transactionIds[it] })

        val receipt = acknowledgement.getJSONObject("receipt")
        val manifest = receipt.getJSONObject("manifest")
        val expected = JSONObject(prepared.manifest.toString(Charsets.UTF_8))
        check(receipt.length() == 2 && manifest.length() == 4 &&
            expected.keys().asSequence().all { expected.get(it) == manifest.get(it) })
        val verifiedAt = receipt.getString("verified_at")
        check(OffsetDateTime.parse(verifiedAt).offset.totalSeconds == 0)
        return verifiedAt
    }

    private fun decode(value: String, limit: Int): ByteArray {
        val bytes = Base64.decode(value, Base64.DEFAULT)
        check(bytes.size in 1..limit && Base64.encodeToString(bytes, Base64.NO_WRAP) == value)
        return bytes
    }
}
