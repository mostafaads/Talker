# Synthetic bank alert normalization

This handoff normalizes the synthetic NBE and valU cases in the Talker scope. The [fixture](tests/fixtures/synthetic_bank_alerts.json) records the accepted test grammar, expected metadata and rejects. It uses invented message formatting and contains no actual bank messages or account material.

Call `desktop.bank_alerts.parse_alert(provider, text)` only after the capture adapter verifies the source against an explicitly approved allowlist. The provider argument is `nbe` or `valu`. The message prefix must agree with that argument. A pasted sender label does not authenticate a message.

The result contains the provider, event kind, original currency and integer minor-unit amount, optional merchant, optional Cairo date, optional reference and transfer direction. Keep these as source-event candidates. The parser keeps available balance and remaining limit out of the amount and result. A declined purchase remains a decline, a refund remains unlinked, and transfer debit and credit remain separate legs. Verify account ownership and linkage before classifying an internal transfer. Matching balances never confirm a silent reversal.

The parser rejects unsupported providers or currencies, unknown forms, explicit OTP language, invalid dates, duplicate fields and account-like numbers in retained metadata. It emits neither the original message nor a truncated copy. Review user-approved redacted templates before adding real-provider formats or connecting native capture.
