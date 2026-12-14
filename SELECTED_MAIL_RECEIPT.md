# Offline selected mail receipt draft

This slice covers one receipt image the owner explicitly selects. It uses synthetic input and the existing Android receipt inbox. There is no registered caller for the adapter.

## Intake and review

The calling boundary supplies the explicit selection, one already-parsed sender address, the allowlist for that local source, and a receipt classification independent of the allowlist. The adapter compares the address exactly with a configured entry. A display name, domain suffix, subject or sender allowlist entry alone is insufficient. Missing selection, an unknown sender or unrelated content leaves the attachment unopened. The draft assumes the caller supplies trustworthy sender and classification results. Establishing that trust for a real mail provider requires separate review.

An accepted selection supplies a single readable local content URI and hands it to the existing PNG/JPEG Share staging routine. The same size and image validation apply. The inbox records the private image and its existing evidence UUID, original-byte SHA-256, staging time and size. Exact bytes reuse the existing pending evidence even when selected through another synthetic mail ID. Mail IDs and sender values are admission context only. The bridge stores no mail body, headers, attachment filename or raw mail ID, and emits no logs. Receipt bodies and PDFs are outside this image-only draft.

An imported image enters ordinary pending Review as `manual_share`. This keeps the existing [receipt envelope](RECEIPT_CONTRACT.md) and lets the owner approve only the minimized receipt fields. Selection adds no approval, link, exchange rate or expense. A later approved foreign receipt supplies its original currency and amount to the existing [cross-currency review](CROSS_CURRENCY_RECEIPT_MATCHING.md). For example, an explicitly linked USD 10.00 receipt is evidence against an already confirmed EGP 500.00 debit. The canonical expense remains in EGP.

## Synthetic verification

The [JVM fixture](mobile/android/app/src/test/kotlin/com/talkerapp/talker/SelectedMailReceiptFixture.kt) uses made-up mail IDs, a reserved sender domain and synthetic bytes. It checks unrelated mail from an allowlisted sender, an unlisted or missing sender, missing selection, and a valid selection followed by exact-byte replay under the same and a different mail ID. Its pending sink substitutes a hash set for Android storage. Compile that file and `SelectedMailReceipt.kt` together using Kotlin 2.2.20, then run `com.talkerapp.talker.SelectedMailReceiptFixtureKt`.

The [Android emulator rehearsal](PROGRESS.md#2026-12-14--offline-selected-mail-receipt-emulator-verification) applied the Android patch from #169 to the reviewed beta Android revision. A debug-only entry point used the existing `FileProvider` to supply synthetic attachment URIs to the actual inbox. The Review screen showed one pending image through same-message replay, replay under a second synthetic mail ID, and process restart. The receipt row and image bytes stayed identical, and the paired test endpoint recorded zero writes.
