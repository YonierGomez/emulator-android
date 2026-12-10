# Security policy

## Supported versions

Only the latest commit on `main` is supported.

## Reporting a vulnerability

Do not open a public issue. Use GitHub's private reporting instead:
**Security tab → Report a vulnerability** on this repository. You should get a first answer within a week.

Useful details: what you found, which file or command, how to reproduce it, and what an attacker gains.

## What is in scope

- `watch-bridge` opens a TCP relay on `127.0.0.1` only (ports 7700 to 7702, never on other interfaces). Anything that
  exposes it beyond localhost, or lets another local user read or inject relayed Bluetooth traffic, is in scope.
- Scripts that run commands built from untrusted input (device names, addresses, log content).
- Anything that leaks credentials, link keys or account identifiers into logs, the repository or CI.

## What is not in scope

- Weaknesses in the Bluetooth protocol, Wear OS, the Pixel Watch app, Android or macOS. Report those to their vendors.
- Problems that need an attacker who already controls your Mac.

## Handling sensitive files

These files stay on your machine and are in `.gitignore`. Treat them as secrets, and do not attach them to issues:

- `watch-bridge/keys.json` and `keys.json.bak.*`: Bluetooth link keys between the emulator and the fake watch.
- `watch-bridge/captures/`: raw bytes exchanged with the watch (device ids, account hints).
- `/tmp/fake_watch.log` (verbose mode): contains the same traffic in hex.
- `watch-bridge/apk/`: Google's app, which you may not redistribute.

The tools never ask for your Google password. You type it in the emulator window yourself.
