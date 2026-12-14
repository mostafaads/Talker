package com.talkerapp.talker

internal enum class MailReceiptIntakeResult {
    IGNORED,
    ADDED_TO_REVIEW,
    ALREADY_IN_REVIEW,
}

/** Gate one offline selection before opening any attachment. */
internal fun stageSelectedMailReceipt(
    ownerSelected: Boolean,
    sender: String?,
    allowedSenders: Set<String>,
    recognizedReceipt: Boolean,
    stageInReview: () -> Boolean,
): MailReceiptIntakeResult {
    if (!ownerSelected || sender == null || sender !in allowedSenders || !recognizedReceipt) {
        return MailReceiptIntakeResult.IGNORED
    }
    return if (stageInReview()) MailReceiptIntakeResult.ADDED_TO_REVIEW
    else MailReceiptIntakeResult.ALREADY_IN_REVIEW
}
