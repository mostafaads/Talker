# Isolated ledger backup job rehearsal

The test `JobService` is outside the Android source sets. The preparation script exports one Git revision into ignored local storage, gives the APK its own application ID, and copies the service and manifest into that export's debug source set. Both native fixture components require that test application ID.

From the repository root on the laptop, prepare and build the isolated APK.

```powershell
$fixture = python mobile/tool/ledger_archive_job_smoke/prepare.py HEAD
Set-Location $fixture
flutter pub get --offline
flutter build apk --debug --no-pub --target tool/ledger_archive_job_smoke/main.dart
```

Use a disposable Android emulator. Replace `emulator-5566` with its emulator serial. The runner rejects physical devices, uses a disposable loopback endpoint and fixture-only token, and removes the synthetic APK and its USB reverse mapping afterward.

```powershell
python tool/ledger_archive_job_smoke/verify.py emulator-5566 build/app/outputs/flutter-apk/app-debug.apk
```

The runner forces the one-shot callback through Android `JobScheduler` to exercise the callback independently of OS timing. It supplies a synthetic clock and network classification. The real archive policy, private staging store, upload client, and receipt store are used. The loopback fixture delays or drops responses to verify that the exact frozen bundle resumes without duplicate chunks. Production scheduling and OS-managed timing are separate work.
