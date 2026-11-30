See the [Talker repository README](../README.md) for Android build, test and installation instructions.

## Spending and transaction history

The app opens on **Spending**. Choose Day, Week, Month or Custom to see confirmed EGP totals, expenses awaiting sync and the category breakdown. The displayed dates use Cairo time and weeks start Monday. Tap a category to see the matching transactions. Select **Add expense** to record a manual cash entry with a category.

The local ledger keeps entries visible after sync and while the desktop is offline. An Android upgrade brings existing version-1 queued entries forward with their original IDs and amounts. In **Sync**, connect to a desktop that supports the ledger API to retrieve previously synced history. An older desktop can still accept uncategorized cash events. Categorized events stay queued on the phone until the updated desktop is available.

Changing the category of an existing expense uses a separate desktop write contract. The category picker on this build applies to new manual expenses.
