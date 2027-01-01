# AI Agent Codemap

## Purpose

RandomDom is a cross-platform random task selector with two implementations and
one optional synchronization service:

- The primary maintained UI is the Flutter app in `flutter_app/`.
- `randomdom.py` is the legacy Python CLI/desktop implementation.
- `server/` is an optional todo-sync HTTP service backed by SQLite.

When changing product behavior, start with the Flutter app unless the task
explicitly targets the legacy Python version or sync server.

## Repository map

| Path | Responsibility |
| --- | --- |
| `flutter_app/lib/main.dart` | Flutter app shell, config loading/saving, selection UI, mood state, and app startup |
| `flutter_app/lib/todo_screen.dart` | Todo list UI, CRUD dialogs, CSV import UI, and sync settings |
| `flutter_app/lib/domain/models.dart` | RandomDom config, lists, items, moods, and JSON conversion |
| `flutter_app/lib/domain/engine.dart` | Weighted selection, nested-list resolution, mood adjustment, and folder-file selection |
| `flutter_app/lib/domain/executor.dart` | Platform action execution for text, links, files, folders, and Android apps |
| `flutter_app/lib/domain/todo_models.dart` | Todo entities and persisted todo-store data |
| `flutter_app/lib/domain/todo_logic.dart` | Recurrence, visibility, sorting, completion, and merge logic |
| `flutter_app/lib/domain/todo_csv.dart` | Microsoft To Do CSV import parsing |
| `flutter_app/lib/domain/todo_sync.dart` | Sync URL validation and HTTP synchronization client |
| `flutter_app/test/` | Flutter unit and widget tests |
| `randomdom.py` | Legacy Python selector and platform action implementation |
| `test_randomdom.py` | Legacy Python tests |
| `server/app.py` | Todo-sync HTTP server and SQLite last-write-wins storage |
| `server/test_app.py` | Sync server and HTTP framing tests |
| `server/compose.yaml` | Docker Compose deployment for the sync server |
| `config.json` | Runtime configuration; ignored by Git and may contain machine-specific paths |
| `flutter_app/build_windows_portable.bat` | Windows portable build plus Android APK build |
| `build_windows.bat` | Legacy Python/PyInstaller build; do not use for Flutter |

## Key runtime flows

### Flutter startup and config

1. `main()` starts `RandomDomApp`.
2. The app searches for `config.json` in application/work locations, with an
   on-screen recovery flow when it is absent or invalid.
3. `RandomDomConfig.fromJson` owns config parsing and backward-compatible
   defaults.
4. Edits are serialized back through `models.dart` and saved to the resolved
   config location.

Preserve `schema_version`, `lists`, `mood_policy`, and item JSON compatibility.
Do not remove support for legacy item fields/types.

### Selection

1. `RandomDomEngine.selectFromList` resolves a list and weighted item.
2. Nested lists recurse until a concrete item is selected.
3. Folder items resolve to a recursively selected file.
4. `executor.dart` performs the selected platform action.

Keep selection and action execution separate: selection belongs in `engine.dart`;
platform side effects belong in `executor.dart`.

### Todo data

Todo records live in `todo_models.dart`; business behavior lives in
`todo_logic.dart`. `todo_screen.dart` is presentation and state coordination.
Changes should update persisted data through the app callbacks rather than
writing directly from widgets.

Sync uses ISO timestamps and last-write-wins semantics. The server or a client
with an equal timestamp wins ties. Tombstones remain represented by `deleted`.
Do not overwrite a newer remote/local record with an older update.

## Configuration contract

The config is JSON:

- Top level: `schema_version`, `mood_policy`, `lists`
- Each list: `name`, `items`
- Each item: `id`, `type`, `value`, `weight`, `category`
- Categories: `fun` or `serious`
- Item types: `text`, `link`, `file`, `folder`, `application`,
  `nested_list`, `random_file_from_folder`

Changes to this shape require migration or backward-compatible parsing.
`config.json` is intentionally ignored and may contain Windows paths or user
data; never copy it into commits or documentation output.

## Server contract

Run the sync server only with `RANDOMDOM_SYNC_TOKEN` set. The Flutter client sends
`POST /sync` with `Authorization: Bearer <token>` and a JSON `todos` array.
The server:

- requires exactly one valid request framing;
- stores tombstones as payloads;
- uses SQLite transactions;
- rejects ambiguous, oversized, invalid, or incomplete bodies.

The service has no TLS. For real network use, place it behind HTTPS or a secure
private tunnel and never expose it directly to the public internet.

## Validation

Run the smallest relevant test suite first.

Flutter:

```powershell
Push-Location flutter_app
& 'C:\tools\flutter\bin\flutter.bat' pub get
& 'C:\tools\flutter\bin\flutter.bat' analyze
& 'C:\tools\flutter\bin\flutter.bat' test
Pop-Location
```

On a machine with Flutter on `PATH`, `flutter` may replace the full executable
path above.

Legacy Python:

```powershell
python test_randomdom.py
```

Sync server:

```powershell
python -m unittest discover -s server
```

Windows Flutter release:

```powershell
flutter_app\build_windows_portable.bat
```

The script builds outside the OneDrive/VS Code working tree at
`C:\dev\randomdom_win_build`, creates the portable Windows output, and also
attempts an Android APK build.

## Environment and build constraints

- Flutter desktop builds must run on the Windows host; do not use WSL for the
  Windows release.
- Android release work on this Windows ARM64 environment uses
  `C:\tools\flutter\bin\flutter.bat` and the Windows Android SDK.
- The root `build_windows.bat` builds only the legacy Python app.
- Avoid destructive cleanup of `build/`, `.dart_tool/`, or release directories;
  the portable build script and local build copies already isolate or recreate
  the relevant locations.
- Do not print or modify `android/key.properties`, keystore passwords, sync
  tokens, or private config paths unless the task explicitly requires it.
- Be cautious on OneDrive-backed checkouts: build lock issues are why
  `build_windows_portable.bat` copies to `C:\dev\randomdom_win_build`.

## Change checklist

- Add focused tests for behavior changes.
- Keep Flutter domain logic independent from widgets where practical.
- Preserve legacy Python behavior unless explicitly changing it.
- Preserve config migration compatibility and sync merge semantics.
- Update directly related README/server documentation when commands or contracts
  change.
- Run targeted tests, then broader analysis/tests if the change is shared.
