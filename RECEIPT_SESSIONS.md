# Multi-photo receipt drafts

A locally approved camera or screenshot session produces one review draft. Send a JSON object with exactly `schema_version` (1), `approved` (true), `session_id`, `source` (`camera_photo` or `screenshot`), `expected_segments` (1–12), and `segments`.

Use the [authenticated analysis endpoint](RECEIPT_SESSION_ANALYSIS.md) when the phone submits a redacted session to the desktop.

Each segment contains `segment_id`, `ordinal` (1-based within the session), `view` (`wide` or `close`), `start_row` (a one-based printed item position or null), and `text` (approved UTF-8 OCR). IDs are lowercase UUIDv4. Supply a row hint only when it is visible from the receipt or wide guide. Exact replay of a segment is ignored. A reused ID with changed content or two different IDs for the same ordinal is rejected. Delivery order does not determine assembly order.

Use the [optional view suggestion contract](RECEIPT_VIEW_SUGGESTIONS.md) to request a suggested role with `auto` or `unknown`.

The result contains `schema_version`, `session_id`, `source`, `draft`, `totals_by_currency`, `issues` and `suggestions`. The draft preserves the [receipt line-item review fields](RECEIPT_LINE_ITEMS.md) and adds `rounding_minor`. Items add a one-based draft `row`, optional `barcode`, and `sources`. Each source gives `segment_id`, `ordinal`, `line` and `view`. The legacy `line` field is the preferred source's physical line. Explicit item barcodes use the suffix `[barcode: 4006381333931]` and must pass the GTIN check digit. No original OCR text or images are returned.

A wide view supplies an ordered guide. A close-up can fill a compatible position using an explicit row hint or a unique alignment with a readable anchor. Close-ups may improve names, quantities, prices or barcodes at a confirmed position. Between close shots without a wide guide, matching contiguous boundary rows need two distinct anchors or a compatible explicit position. A repeated product name, amount or barcode alone cannot justify merging two separate purchases. Uncertain close rows outside the wide draft remain available in the corresponding issue and can contribute to review suggestions. Without a wide guide, uncertain boundary rows remain in the draft and can be flagged as possible duplicates.

The `issues` list contains objects with a `code` and `sources`. Missing ordinals use `missing_segments` with an additional `ordinals` list. Unplaced close-ups with `alignment_uncertain` include an `items` array of normalized rows with null draft positions. Other issue codes include `possible_duplicate`, `gap_or_second_receipt`, `possible_second_receipt`, `currency_unresolved`, and `rounding_unresolved`.

The payable total preserves its original ISO currency. Supported currencies are EGP, USD and EUR. A bare dollar sign cannot establish a currency. Conflicting payable currency is unresolved. Explicit `Equivalent` or `Secondary total` displays are excluded from payable totals. Each draft contributes at most one entry to `totals_by_currency`. Clearly marked signed rounding is included alongside the stated tax, discount and fees.

`suggestions` contains bounded exact arithmetic explanations. Each has `delta_minor` (net change to the draft), `currency`, and `changes`. Each change contains `action` (`add` or `remove`), `amount_minor`, a draft `row` or null, and `sources`. The search considers up to 24 flagged rows and combinations of up to three, and returns up to 12 exact explanations. A mixed add/remove search allows offsetting amounts. An exact match is review evidence and never changes the returned draft.

The [synthetic fixture](tests/fixtures/receipt_sessions.json) includes ordered overlap, a wide view with identical purchases at different positions, and competing same-currency explanations for a USD 10 remainder.

For local review, pass a single approved session object as UTF-8 JSON through standard input. Each segment is limited to 32 KiB and 200 lines.

```powershell
Get-Content -LiteralPath data/synthetic-session.json -Raw | python -m desktop.receipt_sessions
```
