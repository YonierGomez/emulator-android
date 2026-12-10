# Contributing

Thanks for helping. This project has two parts: `android-emulator.sh` (an Android emulator for Apple Silicon Macs)
and `watch-bridge/` (a Bluetooth bridge that sets up a Pixel Watch 5 from that emulator). Issues and pull requests
can be written in English or Spanish.

## Before you open an issue

- Search existing issues first.
- For `watch-bridge` problems, run `watch-bridge/tools/status.sh` and read the
  [troubleshooting table](.kiro/skills/pixel-watch-setup/references/troubleshooting.md). Most failures match a known
  log signature.
- **Redact before you paste.** Never attach `keys.json`, files from `captures/`, or unfiltered logs. They contain
  Bluetooth link keys, your watch's address and account identifiers. Replace your watch address with `AA:BB:CC:DD:EE:FF`.

## Setup

```bash
git clone https://github.com/YonierGomez/emulator-android.git
cd emulator-android
./android-emulator.sh install                     # emulator
cd watch-bridge && python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
```

See [`watch-bridge/README.md`](watch-bridge/README.md) for building the Swift helpers (needs Xcode Command Line Tools).
The full pairing flow needs a real Pixel Watch, so most contributions are verified in two steps: automated checks
(below) and a manual run that you describe in the pull request.

## Checks that must pass

```bash
for f in android-emulator.sh watch-bridge/tools/*.sh; do bash -n "$f"; done
shellcheck -S warning android-emulator.sh watch-bridge/tools/*.sh      # brew install shellcheck
python3 -m py_compile watch-bridge/*.py
python3 -m unittest discover -s watch-bridge/tests -v
swiftc -swift-version 5 -O -framework IOBluetooth watch-bridge/mac/WatchBridge.swift -o /tmp/watch-bridge
```

CI runs the same commands on every pull request.

## Pull requests

1. Branch from `main`: `feat/…`, `fix/…`, `docs/…`, `chore/…`, `refactor/…`.
2. One logical change per PR. No unrelated refactors.
3. Commit messages: `<type>: <short imperative description>` (for example `fix: reopen window after adb drop`).
4. Update `README.md`, `watch-bridge/README.md` and `watch-bridge/NOTES.md` when behavior, commands or
   configuration change.
5. Fill in the PR template: what you changed, how you tested it (macOS, Mac chip, emulator and Android image
   versions, watch model), and whether you ran the full pairing flow.

## Scripts must be idempotent

Running a script twice must be safe: check whether a resource exists before creating it, and never fail because it is
already in the expected state. `watch-bridge/tools/reset_state.sh` is the model to follow.

## Rules specific to this project

- Stop the bridge with SIGTERM, never `kill -9`. A killed `watch-bridge` leaves RFCOMM channels open in `bluetoothd`
  and macOS then refuses later connections to the watch.
- Do not open the real RFCOMM channel before the fake watch connects over TCP. The watch closes it after about half a
  second if nobody answers.
- In bash with `set -o pipefail`, do not write `cmd | grep -q pattern`: `grep` exits early, the producer gets SIGPIPE
  and the pipeline reports failure. Use `grep -q pattern <<<"$(cmd)"` or grep a file.
- Never commit Google credentials, the Pixel Watch APK, link keys, or captures. They are in `.gitignore`.
- Do not add Google software or assets to the repository.

## Reporting security problems

See [SECURITY.md](SECURITY.md). Do not open a public issue for them.

## License

By contributing you agree that your contribution is licensed under the [MIT License](LICENSE).
