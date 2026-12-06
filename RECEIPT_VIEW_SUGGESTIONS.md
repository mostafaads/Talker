# Optional receipt view suggestions

Use the existing [approved receipt session analysis request](RECEIPT_SESSION_ANALYSIS.md) for camera and screenshot sessions. The segment `view` accepts the existing manual values `wide` and `close`, plus `auto` and `unknown`. Both new values request a suggestion. Existing requests with only manual roles keep their existing response shape.

A segment may include a `layout` object with optional coarse fields. `coverage` accepts `full_receipt`, `partial` or `unknown`. `shape` accepts `wide`, `tall` or `unknown`. Omit the object or fields when unavailable. Image bytes and pixel dimensions are outside this text-only contract. Shape and capture order alone do not suggest a role.

If any segment uses `auto` or `unknown`, the response includes `view_suggestions` in ordinal order. Each requested segment gets one object containing `segment_id`, `ordinal`, `suggested_view` (`wide`, `close` or null), and `cues` (an ordered list of codes). Exact segment replay adds no suggestion. A manual role is authoritative and receives no suggestion.

| Cue | Meaning |
| --- | --- |
| `merchant_heading`, `payable_total` | Approved text includes a labeled merchant and a readable single payable total, respectively. |
| `multiple_readable_rows`, `item_detail` | Text contains several readable priced item rows, or a readable quantity, unit price or valid barcode. |
| `full_coverage_hint`, `partial_coverage_hint` | The phone supplied a coarse receipt coverage hint. |
| `coverage_conflicts` | The hint conflicts with the readable text. |
| `possible_second_receipt` | The segment's labeled merchant differs from the draft's merchant. |
| `insufficient_cues` | No distinguishing evidence was found. |

The analyzer can suggest wide when multiple readable rows have a payable total and a merchant heading or full coverage. It can suggest close when readable rows have partial coverage or detailed item evidence without a merchant heading or payable total. Contradictory evidence leaves the role unresolved. Suggestions are advisory. They never assign a role to an unconfirmed segment, establish a wide guide, combine purchases or change the draft. Existing corroborated overlap and explicit row positions still work independently.

The [synthetic fixture](tests/fixtures/receipt_view_suggestions.json) covers close-first order, wide page evidence, all-close captures, misleading shape, and ambiguous text.
