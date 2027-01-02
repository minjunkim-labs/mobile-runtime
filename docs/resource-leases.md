# Shared resource leases

CLI, GUI, and separate processes use the Core `ResourceLeases`. Each command
inspects and selects first. It takes every resource it changes before the first
change.

| Key | Taken by |
|-----|----------|
| `folder:<volume>:<file>` — the real workspace folder | `setup`, `build`, `up`, `down` |
| `destination:<canonical path>` — a tool installation destination | `setup` (shared Bundle destination) |
| `device:<platform>:<identity>` — the selected or recorded execution device | `up`, `down` with a recorded device or, on iOS, an unfinished reservation |
| `app:<platform>:<device>:<app id>` — the app a run replaces | named in post-run conflicts |
| `port:8081` — the development server port | `up`, `down` |

## Rules

1. The operation locks its real project folder before reading teardown records.
   It then takes the remaining keys in a fixed order without waiting. Every
   required key is held before changes. A conflict releases only this operation's keys.
2. A conflict stops the operation before changes. The operation JSON carries
   `conflict` with the key, the owner (operation, command, project, pid), and the
   reason. Runstir does not switch devices, stop the other operation, or queue.
3. Each lock is a nonblocking `flock` in `~/Library/Caches/dev.runstir/leases`,
   opened close-on-exec. The kernel releases it when its process ends. A record
   left by a dead process does not block. Runstir never judges liveness by pid.
4. A held lock with a missing or unreadable record is an unknown owner. It
   blocks, and Runstir keeps the file.
5. Before `up` changes resources, it saves an unfinished device reservation.
   After the run, it records the app it may have left running. A failed final
   write leaves the unfinished reservation and reports the error. Another
   project cannot use a device with an unfinished reservation. An `up` that ends
   before it has a built app puts the earlier reservation back: nothing on the
   device changed. On iOS, `down` of the owning project releases an unfinished
   reservation after it observes that no app of that run can be running on the
   Simulator ([ADR-0013](adr/0013-android-owned-runtime-lifecycle.md)).
6. The lease ends with the command; the claim does not. The next `up` or `down`
   of another project on that device observes the app again (`simctl spawn …
   launchctl list` or `adb shell pidof`). Only an observed stop removes the
   claim. A running or unobservable app blocks the device. Android observation
   first confirms that the stored serial still names the claimed AVD. A different
   AVD or a lost connection is unknown, not proof that the claimed app stopped.

7. `mobile devices` and the GUI device list only read: `ResourceLeases.hold(on:)` probes
   the lock with a shared nonblocking `flock` and reads the claim file. It takes
   nothing, observes no app and removes no stale claim. A live lock, a left-behind
   app claim and an unconfirmed reservation all show the device as in use by the
   recorded project; an unreadable hold shows `unknown`, never free.

The Metro port after a finished run stays under `MetroVerdict`, which already
observes the occupant's project root.

## Evidence ([#216](https://github.com/minjunkim-labs/mobile-runtime/issues/216))

| Spec row | Automated | Real execution |
|----------|-----------|----------------|
| AC03 concurrent setup of one target | `PreparationExecutionTests` overlapping and shared Bundle destination | `scripts/verify-setup-input.py` runs two `mobile setup` processes with different `TMPDIR`; the second reports the first's operation and pid. Its installer is a controlled stub. Pending: real concurrent setup on one installation target |
| AC08 folder, device, destination, port, stale/unknown owner | `ResourceLeasesTests` (cross-process `flock` holder), `WorkflowExecutionTests` folder and live-app conflicts, Simulator/Android observation tests | `mobile down` against a folder held by another process reported the owner and exited 1; after that process exited it succeeded. Pending: concurrent CLI and GUI runs on real devices |
