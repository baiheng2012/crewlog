# CrewLog – agent instructions

## Ground rules
- Every change must keep `flutter test` (mobile/) and `dotnet test` (server/) green. Run them before declaring a task done.
- Sync protocol is specified in docs/sync-protocol.md. Do not change its behavior without updating that file and adding a test.
- Never use last-write-wins. Version mismatch => 409 + SyncConflicts row.
- Saving a report and enqueuing its outbox entry happen in one local transaction.
- No device clock for ordering; server Version is the only ordering.
- Photo files are stored by file name relative to the photos directory; never persist absolute paths.
- Delete photo files only after the database change that removes them has committed.
- Database schema changes bump schemaVersion and add an `if (from < N)` step in onUpgrade; never edit a released step.
- An outbox operation that has been attempted (attempts > 0) is immutable; later edits create a new operation.
- After an operation is accepted, queued operations for the same report are rebased onto the returned version.
- The sync engine sends strictly in seq order; a backing-off head operation blocks the queue.
- A 409 response is stored on the report row (conflict kind, server version, server copy). Any local save clears it.
- "Keep mine" resubmits with the server's version as base; it never forces an overwrite. "Use server" adopts the server copy and marks the report synced.

## Style
- Code comments in Chinese; user-facing strings, logs and API messages in English.
- Dart: Riverpod for DI, drift for storage, SyncEngine stays pure Dart (no Flutter imports).
- Flutter 3.50: import Material widgets from `package:material_ui/material_ui.dart`, never `package:flutter/material.dart` (deprecated since 3.47).
- C#: Minimal APIs; domain logic in CrewLog.Domain with no EF Core dependency.
- Target net10.0 (LTS). Framework-bound Microsoft.* packages (ASP.NET Core, EF Core) must be pinned to 10.0.x; never take 11.x.
- Small commits, Conventional Commits messages.
- Compare DateTime values with isAtSameMomentAs, never ==; drift returns local DateTime while computed values may be UTC.s
- Never put an arrow function in the middle of a cascade chain; its body swallows the rest of the chain.
- Test doubles (fakes, adapters) live under test/, never under lib/.
- Blazor components may initialize concurrently within one request: services used by .razor files take IDbContextFactory and create a DbContext per method. Never inject a scoped DbContext into code called from components.

## Dev environment
- Windows host. Flutter + Android emulator on Windows; SQL Server in Docker Desktop.
- Android emulator reaches the host API at http://10.0.2.2:5080.

## Commands
- docker compose up -d
- cd mobile; dart run build_runner builds; flutter analyze; flutter test