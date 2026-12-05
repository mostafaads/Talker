# First-seen receipt item categories

Use the authenticated `POST /v1/receipt-item-category-suggestions` route to ask for advisory category help with one reviewed item. No remembered correction is needed. The existing Remember and Undo routes keep their [current contract](RECEIPT_ITEM_LEARNING.md).

Send JSON up to 8 KiB with `item` and optional `currency` (three uppercase letters). The item can carry a validated `barcode`, redacted `product` wording, or both. Optional `merchant` context requires product wording. Merchant and product use NFKC, case folding, and whitespace normalization. Send only the single reviewed item identity. The route accepts no price, receipt transcript, image or transaction fields. Currency is returned as supplied and does not affect categorization.

HTTP 200 returns `currency` (null when absent), `status`, `suggestion`, `proposed_label`, `evidence`, `public_lookup`, `revision` and `revision_basis`.

| Status | Result |
| --- | --- |
| `suggested` | `suggestion` contains an existing `category_id`, a `reason`, and `rule_version` (null for first-seen evidence). |
| `product_unidentified` | No source identified the product. |
| `product_ambiguous` | Multiple candidates or different wording categories remain plausible. |
| `category_gap` | A product was identified without an existing category. `proposed_label` can hold a catalog label for owner review. |

`suggestion` is null outside `suggested`. `proposed_label` is null unless a catalog or adapter provides a label for a category gap. The current ledger accepts its existing category IDs. A proposed label creates no category.

- Active remembered corrections win, with an exact barcode checked before exact normalized merchant and product. `revision_basis` tells the client which identity to use with the existing Remember or Undo route (`barcode`, `merchant_product`, or null when neither is available). `revision` is the current revision of that identity. Without an active rule, a submitted barcode takes priority over the merchant/product pair for the revision. Undoing the last rule restores first-seen behavior.
- The first-seen order is exact barcode in the optional local catalog, exact wording in that catalog (merchant-specific before generic), then the existing built-in receipt wording rules. Competing matches stay ambiguous. Each evidence entry contains `source` and `match`. Sources are `remembered`, `local_catalog`, `builtin_wording`, and `public_lookup`. Match types are `barcode`, `merchant_product`, and `product`.
- The optional local catalog is a JSON array of objects with `product`, `category_id` (existing ID or null), and optional `barcode`, `merchant`, and `proposed_label`. A proposed label requires a null category ID. Configure it with `--receipt-product-catalog`. Catalogs supplied for a development test should contain synthetic products.
- A future public product lookup can implement `PublicProductLookup.lookup(*, barcode, product)` and return a sequence of `ProductCategory` candidates. An empty sequence means no match; a provider raises `OSError` when unavailable. If enabled after owner approval, the interface receives only a validated barcode or, when no barcode is supplied, normalized product wording after the local sources return unidentified. It receives no merchant, amount, currency, receipt or account data. The shipped CLI configures no public provider. The response reports `public_lookup` as `not_used`, `matched`, `no_match`, or `unavailable`.

The service performs a read-only lookup. Neither a suggestion nor a proposed label creates a ledger entry, changes an existing category, or writes a learned rule. The usual bounded request errors apply, including `400 receipt_item_invalid` for invalid fields and `413 receipt_item_too_large`.

See the [synthetic cases](tests/fixtures/receipt_first_seen_categories.json) for the inputs shared with Windows verification.
