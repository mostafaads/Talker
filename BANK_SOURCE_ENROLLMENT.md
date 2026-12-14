# Synthetic bank source enrollment

Enrollment is disabled by default. Start the desktop service with `--enable-bank-enrollment` to use managed bindings. This mode uses the canonical ledger database and is separate from the existing `--bank-source-config` fixture mode. Native capture and enrollment for real bank sources require separate owner coordination.

## Android API

Use the desktop bearer token and TLS policy. Send `PUT /v1/bank-source-enrollments/{enrollment_id}` with exactly `provider` (`nbe` or `valu`) and `channel` (`sms`). The client creates and persists a lowercase UUIDv4 for the enrollment. The first submission returns 201 with the enrollment ID and `status: pending`. Exact replay returns the same acknowledgement with 200, even after the owner decides. A changed body under the same ID returns `409 bank_enrollment_id_conflict`.

Read `GET /v1/bank-source-enrollments/{enrollment_id}` to discover the current state. The response contains `enrollment_id`, `status`, `provider`, `channel` and `binding`. Only active enrollments return a binding object with opaque `source_id` and `account_id`. The existing synthetic alert API takes those fields as the configured source. Unknown IDs return 404. Invalid input returns 400. Disabled routes return 404.

## Explicit owner action

The desktop owner reviews the request locally. The HTTP bearer permits requests and discovery. Activation and revocation are local commands on the host, under the owner's operating-system access to the ledger database. Use the same database file as the running service, with a different UUIDv4 decision ID per action.

```powershell
python -m desktop.bank_source_admin --db data/ledger.sqlite3 show ENROLLMENT_UUID
python -m desktop.bank_source_admin --db data/ledger.sqlite3 activate ENROLLMENT_UUID --decision-id DECISION_UUID
python -m desktop.bank_source_admin --db data/ledger.sqlite3 revoke ENROLLMENT_UUID --decision-id NEW_DECISION_UUID
```

Activation generates an opaque account UUID. To authorize another source for an account already enrolled on this desktop, explicitly supply `--account-id` with that existing account UUID. Revocation is terminal for the enrollment. A new binding requires a new request and decision. Replaying the same local decision returns its original result. A different action or payload under that ID conflicts. The audit retains each committed decision, its enrollment, action and UTC recording time.

Every bank candidate and reconciliation request checks the current binding. Revoked bindings are refused even if a prior session cached their IDs. Previously confirmed ledger entries and evidence exports remain available. The server accepts only the supported synthetic provider/channel combinations and stores no sender identifier, account number or message body.

Use the [synthetic HTTP fixture](tests/fixtures/bank_source_enrollment.json) for pending and revoked read responses. Active binding IDs come from the server rather than the fixture.
