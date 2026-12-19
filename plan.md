# Coding Efficiency Plan — Notification Hub

## Goal
Build the notification dashboard reliably by working in small, verifiable steps rather than giant "build the app" prompts. Keep the model in context and catch broken code before it propagates.

## Core Principles

### 1. Context Window Discipline
- **Never dump the entire `lib/` tree in a single prompt.** The model (Nemotron 3 Ultra, 128k context) will truncate and lose critical details.
- **Use `@file` references** to feed only the relevant files for the current step.
- **Keep conversation history tight** — delete or reset when switching task domains.

### 2. Step-by-Step Workflow
| Step | Action | Verification |
|------|--------|-------------|
| **Scaffold** | Create file + basic imports + skeleton widget | `flutter pub run build_runner build` passes |
| **Wire** | Add route + nav destination + import | App launches; nav taps switch screens |
| **Implement** | Add logic, state, data layer | Unit/widget tests pass; manual navigation works |
| **Integrate** | Connect to repo (DB, mDNS, channels) | Feature end-to-end works (no crashes) |
| **Refactor** | Clean up, rename, consolidate | `dart analyze` zero warnings; `git diff` is minimal |

**Never skip a step.** If the model wants to "just do it all," redirect to the scaffold step and verify first.

### 3. File Boundaries & Ownership
- **One feature = one directory** under `lib/features/`. No scattering files across `lib/`.
- **Each screen owns its own state** (Riverpod providers in its own file, not dumped into `main.dart`).
- **Models live in `lib/core/models/`** — never generate model code inline in feature screens.
- **Theme lives in `lib/shared/theme/`** — one source of truth.

### 4. Riverpod Provider Pattern
- **Read-only providers** → `ref.watch()` in UI, `ref.read()` only in notifiers.
- **Mutation notifiers** → `StateNotifier` or `Notifier` with `freezed` state.
- **Never mix `setState` and Riverpod** in the same widget — pick one and stick to it.
- **Use `riverpod_annotation`** code generation (`build_runner`) to avoid manual `Provider` boilerplate.

### 5. Navigation & Routing
- **Declare routes in `main.dart`** `onGenerateRoute` switch (already done).
- **Each screen is a `ConsumerWidget`** (or `StatelessWidget` with `ref.watch`).
- **Pass data via route `arguments`** or `provider.read` — not both.
- **BottomNav destinations** map to indices in `_screens` list — keep them in sync.

### 6. Neon Rush Aesthetic Consistency
- **Colors** from `NeonRushTheme` — never hardcode hex colors in screen code.
- **Typography** from `NeonRushTheme.textTheme` — use `Theme.of(context).textTheme`.
- **BoxShadows/gradients** from `NeonRushTheme` — reuse the defined constants.
- **If adding a new color/token**, add it to `neon_rush_theme.dart` first.

### 7. Common Pitfalls & Fixes
| Symptom | Likely Cause | Fix |
|---------|-------------|-----|
| "Missing pages" / nav does nothing | Route name mismatch or `_screens` list index out of range | Verify `case '/name'` in `_generateRoute` matches `_destinations` order |
| Processes not starting | D-Bus/listener not registered or `dbus` package misconfigured | Check `main.dart` imports and `dbus` init; verify Linux permissions |
| UI looks wrong (wrong colors) | Hardcoded colors instead of theme | Search for `#FF...` or `Color(` in screen files — replace with `NeonRushTheme.xxx` |
| Build errors after adding file | `build_runner` not run or `.g.dart` stale | Run `flutter pub run build_runner build --delete-conflicting-outputs` |
| Test failures | Provider scope missing or wrong `ref.read` context | Ensure widget is inside `ProviderScope` or uses `ConsumerWidget` |

### 8. Verification Checklist (run after each step)
- [ ] `flutter pub get` resolves
- [ ] `flutter analyze` has zero errors (or only pre-existing)
- [ ] `flutter pub run build_runner build` completes
- [ ] App launches without crash (white screen OK if nav works)
- [ ] Nav taps switch screens correctly
- [ ] Quick actions (FAB, bottom sheet) launch target screens
- [ ] If Linux: `dbus` service starts without error (`flutter run` logs)

### 9. When Stuck
1. **Reset context** — start a new `opencode` session or `opencode run --session fresh`.
2. **Search first** — use `opencode run --agent explore` to find how similar features were implemented.
3. **Minimal reproduction** — strip the problem down to the smallest code snippet that exhibits the bug.
4. **Ask** — if it's a genuine blocker (not a context issue), describe the exact error and one file path.

## Quickstart for New Features

```bash
# 1. Create feature directory
mkdir -p lib/features/<feature_name>/screens lib/features/<feature_name>/providers

# 2. Add route + nav destination (main.dart)
# 3. Scaffold the screen (stateless widget + neon theme)
# 4. Add provider if needed (riverpod_annotation codegen)
# 5. Run verification checklist
```

## Emergency Reset
If the model goes off the rails:
```bash
# Reset OpenCode session
opencode session --reset

# Regenerate code gen artifacts
cd /home/eos/workspace/notification-hub
flutter pub run build_runner build --delete-conflicting-outputs
```
