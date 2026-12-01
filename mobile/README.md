See the [Talker repository README](../README.md) for Android build, test and installation instructions.

## Spending and transaction history

The app opens on **Spending**. Choose Day, Week, Month or Custom to see confirmed EGP totals, expenses awaiting sync and the category breakdown. The displayed dates use Cairo time and weeks start Monday. Tap a category to see the matching transactions. Select **Add expense** to record a manual cash entry with a category.

The local ledger keeps entries visible after sync and while the desktop is offline. An Android upgrade brings existing version-1 queued entries forward with their original IDs and amounts. In **Sync**, connect to a desktop that supports the ledger API to retrieve previously synced history. An older desktop can still accept uncategorized cash events. Categorized events stay queued on the phone until the updated desktop is available.

Changing the category of an existing expense uses a separate desktop write contract. The category picker on this build applies to new manual expenses.

## Cash flow

Open **Cash flow** from Spending to see money in, money out and net cash flow for a Cairo day, week, month or custom range. The statement groups by original currency. Linked refunds offset spending and transfers appear in the history. Locally queued and blocked expenses are displayed separately.

Sync requires a desktop with the v2 cash-flow feed. The app retains complete downloaded statements on the phone. If the initial download is interrupted, it continues from its saved checkpoint and shows confirmed totals after all pages are available. Older desktop versions can continue using expense sync.

## Safety net

Open **Safety net** from Spending to list reserves, investments, property and other assets. Set how readily the asset is available, then open it to record a dated EGP or USD valuation. Assets can be listed before a value is known. Each group uses the latest dated valuation per asset and keeps currency totals separate. Earlier valuations remain in the asset history.

Assets and valuations are saved locally and remain outside the spending ledger. This build keeps them on the phone while the desktop asset endpoints are being implemented.

## Share a receipt image

From Gallery or Files, share a PNG or JPEG to Talker. The Review tab opens with the local inbox. Tap an image to inspect and zoom in. Talker keeps one private copy of each image, verifies its type and keeps the inbox across restarts. Images can be shared without giving Talker general photo-library access.

This intake stage leaves the source image in place and adds nothing to the ledger. The app accepts images up to 15 MiB. Open an inbox image and select **Read text** to read text directly on the phone without a desktop connection. Choose **Arabic only** when the default English and Arabic setting misses an Arabic line. The text stays in the preview. Check it against the original image before using it. Structured suggestions, approval, matching and the verified Gallery move follow in the receipt pipeline.

Use **Take receipt photo** in Review to open the phone's camera. Talker gives the camera access to one private output file. A completed photo joins the offline inbox and is labelled **Camera photo**. If staging fails, Talker keeps the photo in private storage and offers **Retry saved photo**. Automatic detection of photos taken outside Talker is a separate opt-in task.

## Back up a receipt

Enter the HTTPS desktop URL and sync token in **Sync**. Open an image in **Review**, tap **Back up receipt**, then **Back up this receipt**. Talker uses Wi-Fi by default. Enable **Allow mobile data for backups** to use cellular data as well.

If a transfer stops, reopen the same receipt with the same desktop URL and tap **Resume backup**. Talker reuses its local transfer ID and continues from the desktop's durable byte offset. The image stays on the phone after success. This screen verifies the desktop's receipt against the image identity, size and original SHA-256. Backups in this build start and resume from the receipt screen.

## Approve receipt details

Set the HTTPS desktop address in **Sync**. Open a receipt in **Review** and choose **Approve receipt**. Enter the merchant, date, currency and total you can verify. Leave unknown fields blank. Select a confirmed expense if this image belongs to one already recorded.

Talker saves the approval locally even when the configured desktop is offline. During foreground sync it sends only the approved metadata and any chosen link. The link attaches the receipt to an existing expense. Use the separate backup action to send the original image.

## Review an expense category

Open a confirmed expense in **Transactions** and choose **Review category**. Pick a category and apply it. Enable the merchant switch to offer the same category for similar expenses in future reviews. Applying a suggestion is a separate action. **Undo last correction** restores the previous category.

If the connection drops after you apply a change, reopen the expense and choose **Retry category change**. Talker keeps the pending decision ID and payload on the phone. If the desktop reports a conflict, the screen reloads the latest category and asks you to choose again.

## Export transactions

Open **Transactions** and tap the export icon. Confirm the Cairo date range and choose CSV, JSON or Excel. **Save export** downloads the file from the configured desktop and opens Android's document picker. The picker lets you choose the destination. Talker clears its temporary download after a save or cancellation.

## Synthetic bank-alert review

The debug build has a **Synthetic bank alerts** button in **Review**. Set a desktop endpoint and token in **Sync** and start the desktop with the published synthetic source bindings. Add a sample and choose **Submit and check matches**. Link to a matching confirmed expense or dismiss the alert. A pending decision keeps its ID and payload so **Retry bank alert decision** can repeat it after a restart. This screen uses synthetic data, and the app requests no SMS permission.
