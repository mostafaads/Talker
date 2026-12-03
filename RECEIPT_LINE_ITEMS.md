# Receipt line-item review suggestions

Pass explicitly approved OCR text to the local desktop parser. This first phase uses synthetic text. The result is for review. It creates no transaction, category change, or persistent learning. Raw OCR, images and rejected text are excluded from output and storage.

The version 1 result has `schema_version`, `currency`, `total_minor`, `subtotal_minor`, `discount_minor`, `tax_minor`, `fees_minor`, `items` and `reconciliation`. The preserved total is the single supported amount explicitly labeled as the total. Conflicting or unreadable totals stay unknown. Amounts are integer minor units of the printed EGP, USD or EUR currency. Unknown fields are null.

Each item has `line` (one-based source line), `description`, `quantity` (decimal string or null), `unit_price_minor`, `amount_minor`, `amount_source`, `category`, `subcategory` and `reason`. A readable printed amount uses `printed`. An amount calculated from explicit quantity and unit price uses `calculated`, rounded half up to the nearest minor unit. If a printed line total disagrees with the calculation, preserve the printed amount and flag it for review.

| Reason | Meaning |
| --- | --- |
| `matched_keyword` | A supported keyword suggests a category. Tissues suggest `shopping` / `household_supplies` and chocolate suggests `groceries` / `sweets`. |
| `category_unknown` | The description is readable and no unambiguous category rule matches. |
| `unreadable_description` | A printed amount was readable but the description was unsafe or unreadable. |
| `unpriced_or_unsupported` | No supported item format was found. The row has no description or amount. |
| `currency_unknown` or `currency_mismatch` | A single supported receipt currency could not be established, or the line explicitly used a different currency. |
| `line_total_mismatch` | The printed total differs from explicit quantity times unit price. |

Unresolved rows have null category and subcategory. Use the source line number to find them in the local review UI. Reviewable descriptions keep a normalized item name. Metadata such as dates, payment details, and explicitly marked merchant headings stays out of the item list.

Supported examples are `Chocolate 14.50 EGP`, `2 x Tissues 24.50 EGP`, `Tissues 2 x 12.25 = 24.50 EGP` and `Chocolate 1.5 x 10.01 EGP`. A standalone line amount needs a decimal point or a currency code. Quantities support up to four whole and three decimal digits. An unpriced item name followed by an indented amount-bearing line can form a single wrapped item. Arabic-Indic digits, the Arabic decimal point, `ج.م` and the summary labels in the Arabic fixture are supported. Other layouts stay unresolved.

`reconciliation` includes `state` (`balanced`, `needs_review`, or `unknown_total`), `item_sum_minor`, `subtotal_remainder_minor`, `total_remainder_minor`, and `subtotal_to_total_remainder_minor`. Remainders are signed. They compare the printed subtotal with the sum of known items, the printed total with that sum after adjustments, and the printed total with the adjusted printed subtotal. Explicitly labeled discounts subtract and added tax and fees add. Omitted adjustments contribute zero to the arithmetic. If a displayed adjustment is conflicting, unreadable or marked inclusive, total remainders stay null. Remainders are never assigned to a category or distributed among items.

The [synthetic fixture](tests/fixtures/receipt_line_items.json) includes tissues and chocolate, mixed Arabic/English EGP text, and an unresolved example with a preserved remainder.

## Local review command

Pass UTF-8 text through standard input after explicit approval. The command is bounded to 32 KiB and 200 lines and prints the review JSON.

```powershell
Get-Content -LiteralPath data/synthetic-receipt.txt -Raw | python -m desktop.receipt_line_items --approved
```
