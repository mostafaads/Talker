# Authenticated receipt session analysis

Send `POST /v1/receipt-sessions/analyze` over the existing authenticated Talker desktop connection. Use the existing bearer authorization and an `application/json` request with a single Content-Length. Development uses loopback. The route accepts UTF-8 JSON up to 128 KiB.

The request contains exactly two fields. Set `redacted` to true after the phone removes sensitive OCR content. Put the version 1 [receipt session](RECEIPT_SESSIONS.md) in `session`, including explicit `approved: true`, stable IDs, and the approved text for each segment. Existing session and segment limits apply. Send text only, without images, paths, binary data, or raw payment details.

HTTP 200 returns the [session analysis result](RECEIPT_SESSIONS.md) directly. It includes one review-only draft, original currency when known, provenance, issues, unplaced items and signed reconciliation suggestions. An ambiguous payable currency returns the review draft with no currency total and a `currency_unresolved` issue. Exact retries reproduce the same result, including after restart. Analysis is performed in memory and does not store the submitted OCR, a draft, or a ledger change.

| Result | Meaning |
| --- | --- |
| `400 receipt_session_invalid` | Malformed or duplicate JSON fields, invalid session, missing redaction or approval, or conflicting segment replay. |
| `400 invalid_body_length` | Invalid or missing body length, unsupported transfer framing, or a truncated body. |
| `401 unauthorized` | Existing Talker bearer authentication failed. |
| `413 receipt_session_too_large` | The declared HTTP body exceeds 128 KiB. |
| `415 expected_json` | The request did not use the JSON media type. |

Errors do not return OCR text or partial results. The [synthetic exchanges](tests/fixtures/receipt_session_analysis.json) show repeated purchases, an unresolved multi-currency receipt and a USD remainder with two review explanations.

## Discarded-response smoke

Use the [S9 loopback setup](https://github.com/mostafaads/Talker/pull/103#issuecomment-7383663539) with backend PR #104 at `a9c221f` and separate disposable ledger and receipt databases. Send the serialized `repeated_purchases.request` from the [synthetic exchanges](tests/fixtures/receipt_session_analysis.json). After receiving HTTP 200, close the client connection without reading its response body. Restart the server with the same stores. Resend the identical approved request bytes and compare the HTTP 200 body with `repeated_purchases.response`.

The [laptop rehearsal](https://github.com/mostafaads/Talker/blob/0b9c0be/PROGRESS.md#restart-safe-receipt-analysis) matched the expected EUR 10.00 draft with two EUR 5.00 chocolate rows. The ledger's `transactions` and `source_events` tables and the receipt database's `receipt_submission` table stayed empty. This smoke checks service replay after response loss. Phone restart and explicit resend are covered by the separate physical-device check.
