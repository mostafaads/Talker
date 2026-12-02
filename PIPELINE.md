# Talker data pipeline

The phone captures and reviews permitted information even when the Windows desktop is unavailable. The phone retains a readable ledger cache and records waiting for sync. The desktop maintains the canonical ledger, evidence index, reconciliation, versioned category rules and exports. Spending views read this pipeline's output.

```mermaid
flowchart TD
    Capture["Manual cash, allowed messages, screenshots and receipt photos"] --> Intake["Phone intake and local parsing"]
    Intake -->|Receipt candidate or uncertain result| Review["Local review inbox"]
    Intake -->|Unrelated screenshot| Keep["Keep original in place"]
    Intake -->|Manual entry or parsed source event| Queue["Durable phone outbox"]
    Review -->|User approval or correction| Queue
    Review -->|Explicit WTF save| Album["Talker/WTF"]
    Queue -->|Reachable authenticated connection| Desktop["Desktop evidence and reconciliation"]
    Desktop -->|Durable event acknowledgement| Queue
    Desktop --> Ledger["Canonical ledger and category rules"]
    Ledger --> Phone["Offline-readable ledger and rule cache"]
    Phone -->|Confirmed user feedback| Queue
    Desktop --> Exports["Ledger and evidence exports"]
    Review -->|Approved and verified evidence file| Stage["Protected evidence and archive staging"]
    Stage -->|Opted-in Wi-Fi, cellular or USB| Archive["Verified desktop archive or backup"]
```

## 1. Capture and receipt review

- Manual cash, the enabled NBE, Emirates NBD and valU SMS senders, and enabled Bybit card-app notifications feed capture. Use explicit permission and source allowlists. Filter out OTPs and unrelated traffic before storing or transmitting anything. An optional Gmail adapter uses only approved purchase sources and separate authorization.
- A new screenshot is examined locally when Android permissions and background execution allow. Use on-device text recognition and lightweight receipt checks. Keep ordinary screenshots in their original location and skip review notifications for them. Where useful, keep a compact local discard index with a MediaStore identifier or original filename, capture date, hash when feasible, classification and any override. Keep irrelevant screenshot pixels and OCR off the desktop.
- Give the owner **Take receipt photo** in Talker. Stage the full image privately and send it through the same local OCR and review path. Add a separate opt-in mode for new photos from the phone's Camera app when Android and the chosen photo permissions allow. Limit detection to eligible new camera photos from the approved source. Keep ordinary photos where they were taken and silent. Keep original Gallery camera photos in place when adding a Talker evidence copy.
- Put likely and uncertain receipts in a persistent review inbox. Manual Android Share lets the owner submit a missed receipt. The inbox shows the image, any extracted merchant, date, total, line items, tax, discounts, delivery and payment details, and suggestions for a matching expense and category. Leave unknown fields blank. Offer approve, edit and split a mixed basket, link as evidence to an existing expense, mark a duplicate or refund, or reject.
- Approval includes the receipt and initiates the actual move from Screenshots to Talker/Receipts. Use Android's MediaStore permission and system consent flow. Verify the destination and its content before removing the original. On permission denial or interrupted transfer, keep the original, record the failed move and offer a retry. Rejection preserves the original. Use Talker/WTF only for an explicit save.
- Record the review decision separately from the image location and expense. Approval while offline can finish local review and queue the decision. Track a pending Gallery move independently so retries stay safe. Use one grouped notification for outstanding reviews, with sensitive lock-screen content hidden by default.

## 2. Evidence, matching and spending

- Assign stable UUIDs to source events, evidence, transactions and decisions. Keep original capture time, currency and amount in integer minor units. Store evidence with hashes and relative locations. Redact full card and account numbers. A source event is a message, notification, screenshot submission or manual entry. The canonical transaction represents the expense. Multiple source events and receipts can support one transaction.
- Parse examples against synthetic fixtures first. Keep purchase amount separate from available balance or credit limit. Match using references, account tokens, amount, currency, merchant and time. If a receipt and an SMS describe one purchase, keep both evidence links and count the expense once. Flag ambiguous matches for review.
- Keep transaction confidence and category confidence separate. Include confirmed expenses in confirmed totals. Treat linked refunds as offsets. Exclude declines, internal transfers, card funding and repayments from spending. Track instalments without counting principal twice. Flag suspected silent reversals and repeated spend patterns for review. Preserve original foreign-currency values and count an EGP equivalent only when verified.
- Feed confirmed incoming money into an income view by source, and calculate net cash flow for the same Cairo date range. Match transfers between owned accounts before calculating income or spending. Keep a separate, dated safety-net asset register. Changes in valuation update its snapshots without creating cash-flow transactions.

## 3. Category learning

- Start with default, editable categories. Suggest a category using merchant and, where visible, item evidence. Support splits. Show uncertain suggestions in review and keep Uncategorized available for unknowns.
- Log the initial prediction, confidence, rule version and reason. Append the owner's approval, correction or rejection with its time and any resulting rule change. Train or update merchant/item rules only from confirmed decisions. Keep rules versioned, reversible and exportable. Retain selected false positives and false negatives with owner control and keep unreviewed predictions separate from confirmed cases.
- The planned first implementation uses the last synchronized rule set for offline suggestions, queues feedback locally, and has the desktop publish new rule versions after reconciliation. Keep category-rule results explainable in the app. Optional learning exports summarize confirmations and corrections.

## 4. Desktop outages and recovery

- Capture, local receipt review, manual entry and cached spending history remain available when the desktop is asleep, offline or unreachable. Store permitted events, evidence references and review decisions in SQLite and private local storage. Show connection, queued count, pending review count, storage status, errors and last successful sync.
- Keep unsent records across restarts, power loss and app termination. Retry with connectivity checks, backoff and stable IDs. Send approved payloads through an authenticated encrypted transport. Clear outbox entries only after the desktop acknowledges their durable commit. If the desktop commits and its reply is lost, a replay returns the original result. For file transfers, retain the file until the destination verifies its hash and issues a durable receipt.
- On reconnect, drain the backlog with idempotent processing and download ledger changes and category rules. Resume interrupted uploads from a verified checkpoint. Batch review updates and reuse one grouped notification. An unavailable desktop delays delivery and archiving, and unsent records remain on the phone until a permitted transfer succeeds.

## 5. Backup, archive and network choices

| Mode | Expected behavior |
| --- | --- |
| Manual / USB | The owner can stage eligible files with a manifest and copy them over USB. The desktop verifies hashes and records a durable receipt before the app offers cleanup. |
| Wi-Fi | When automatic archive transfer is enabled, use an approved reachable desktop over authenticated encrypted transport. Prefer the home LAN. Honor the chosen schedule, charging, idle and bandwidth settings as Android allows. |
| Mobile data | Explicit opt-in. Use only a configured, reachable and authenticated route to the desktop. Apply the same integrity checks and resume behavior. |
| No permitted route or desktop down | Keep records and staged files locally. Show the blockage, maintain capture and review, and resume at the next eligible connection. |

Mobile data and automatic archival transfer start off. Keep ledger/event synchronization and evidence/backup transfers visible as separate jobs so the owner can tell what has reached the desktop. Monitor Talker-managed space including the outbox and staged evidence. At 5 GB decimal by default, notify and offer staging for eligible older files. Protect the last three months, unresolved reviews and unsynced evidence. If protected data alone exceeds the threshold, notify the owner and retain it. Staging still uses phone storage. Offer local cleanup only after verified durable archive receipt and protect the sole copy.

### Three-month archive and USB handoff

- Keep data dated within the last three calendar months on the phone. For the initial cutoff, use Cairo calendar dates and keep the cutoff day protected. Treat unknown dates, unresolved reviews and unsynced records as protected until they are eligible.
- Prepare copyable archive batches under a Talker archive subfolder for eligible older records and evidence. Keep an index on the phone so archived records remain findable. Expose the USB folder with stable batch and transfer IDs and a manifest of byte counts and hashes. Keep the protected source bytes on the phone while a copy is pending.
- Support manual transfer and an owner-chosen time window for automatic transfer. Default automatic transfer and mobile data to off. With automatic transfer enabled, obey the selected Wi-Fi-only or Wi-Fi plus mobile-data mode and the schedule. An outage or unavailable permitted connection leaves batches queued.
- USB copying and desktop verification can run without wireless. Copy the folder to the desktop and import it there. Keep the batch and its protected copies on the phone until Talker authenticates the desktop receipts and matches every expected ID, byte count and hash. The signed receipt folder can return over USB with both radios off. Compare the desktop public-key fingerprint through a trusted channel before using it to authenticate any receipt. An unverified copied receipt file, incomplete copy, or mismatch keeps the batch protected. Offer explicit cleanup after verification.

The archive manifest records UUIDs, hashes, sizes and original and archive locations. Retain ledger, evidence indexes and learned rules locally. Verify encrypted backups and a restore using synthetic data before relying on them for real records. Export XLSX, CSV, JSON/JSONL and a human-readable evidence mapping from the canonical ledger.

## Acceptance cases for both machines

| Case | Expected result |
| --- | --- |
| Ordinary screenshot | Original stays in place and there is no review notification. |
| Receipt screenshot, receipt photo, false positive, and missed receipt | Screenshot approval moves a verified file, a camera receipt enters the same review queue, ordinary photos and rejected images stay in place, and Share recovers a missed receipt. Verify the explicit WTF save separately. |
| Receipt and bank message match | One expense links both sources and contributes once to totals. |
| Review changes a suggested category | The original suggestion and correction remain traceable, a rule can be versioned from confirmed feedback, and the change is reversible. |
| Desktop offline during capture and restart | Entries and reviews survive, cached history opens, and reconnect drains the queue with one grouped review notice and no duplicates. |
| Duplicate acknowledgement, interrupted backup and corrupted bytes | Replay preserves one ledger entry, the backup resumes, and failed verification leaves the local copy intact. |
| Wi-Fi, optional cellular, USB and 5 GB threshold | Each transfer follows its mode and consent. Protected evidence stays local until eligible and verified. A restore resolves the archived evidence IDs. |
