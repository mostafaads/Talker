package com.talkerapp.talker

import java.security.MessageDigest

private data class MailFixture(
    val mailId: String,
    val sender: String?,
    val ownerSelected: Boolean,
    val recognizedReceipt: Boolean,
    val attachment: ByteArray,
)

fun main() {
    val sender = "receipts@example.test"
    val available = setOf(sender)
    val receipt = MailFixture("synthetic-mail-02", sender, true, true, byteArrayOf(42, 46))
    val pending = mutableSetOf<List<Byte>>()
    var opened = 0

    fun stage(mail: MailFixture) = stageSelectedMailReceipt(
        mail.ownerSelected, mail.sender, available, mail.recognizedReceipt,
    ) {
        opened += 1
        pending.add(MessageDigest.getInstance("SHA-256").digest(mail.attachment).toList())
    }

    check(stage(receipt.copy(mailId = "synthetic-mail-01", recognizedReceipt = false)) ==
        MailReceiptIntakeResult.IGNORED)
    check(stage(receipt.copy(sender = "receipts@example.test.invalid")) ==
        MailReceiptIntakeResult.IGNORED)
    check(stage(receipt.copy(sender = null)) == MailReceiptIntakeResult.IGNORED)
    check(stage(receipt.copy(ownerSelected = false)) == MailReceiptIntakeResult.IGNORED)
    check(opened == 0 && pending.isEmpty())

    check(stage(receipt) == MailReceiptIntakeResult.ADDED_TO_REVIEW)
    check(stage(receipt) == MailReceiptIntakeResult.ALREADY_IN_REVIEW)
    val duplicate = receipt.copy(mailId = "synthetic-mail-03", attachment = receipt.attachment.copyOf())
    check(duplicate.mailId != receipt.mailId)
    check(stage(duplicate) == MailReceiptIntakeResult.ALREADY_IN_REVIEW)
    check(opened == 3 && pending.size == 1)
    println("Selected mail receipt fixtures passed.")
}
