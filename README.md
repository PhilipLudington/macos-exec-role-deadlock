# macOS 27.2.1: execve() deadlocks when a full-screen game takes over

A test program for a suspected macOS kernel deadlock that freezes the whole Mac until the
watchdog restarts it (`userspace watchdog timeout: no successful checkins from WindowServer`).

> **Warning:** the real test is meant to freeze your Mac and force a restart. Save everything and
> close every other app first, or use a spare Mac.

**Status: the freeze happened twice in normal use. This test program has not reproduced it yet.**
The launcher half has been run on its own. The full-screen half has only been compiled.

## What was seen

Mac mini (M5 Pro, 64 GB), macOS 27.2.1 (26B131), Darwin 27.2.0, xnu-13432.41.4~25, kernel UUID
`6569A121-C345-3BEC-9F67-AAF0F88B8DEB`. Two freezes on 2026-12-28, about an hour apart. Terminal was
running jobs that launch many short programs, and a full-screen game was being switched to and from.

| | Freeze 1 | Freeze 2 |
|---|---|---|
| `gamepolicyd`: full screen gaming session active | 14:19:46.264 | 15:01:07.127 |
| `runningboardd`: Terminal's role set to Background | 14:19:46.308 | not in the log |
| Stuck program, launched under Terminal | `grep`, about 14:19:46.31 (from neighbouring PIDs) | `git`, 15:01:07.229 |
| Watchdog panic | 14:22 | 15:26 |

In both panic reports:

- One process is caught mid-exec: it is listed twice, as `pid` and `-pid`, with the old and new task.
- The old task's thread is in an uninterruptible wait under `proc_find`.
- `ps`, `lsof`, `watchdogd` and `runningboardd` (`RBAssertionManagerCallOut`) wait on that same event.

The exec'ing thread's kernel frames are the same in both reports (offsets from the kernel text exec base):

```
819648 814404 6745128 6744584 6743720(proc_find+0x1c8) 6821888 971076 168516 167264 174152 6664264 6670980 6670340 8326756
```

`runningboardd`'s stack shares the frames from 819648 to 971076.

## Suspected cause

This is inferred from public source (xnu-12377.121.6, older than the affected kernel). Only `proc_find`
is confirmed by a symbol in the shipped kernel.

1. `execve()` marks the process `P_REF_IN_EXEC`. `proc_find()` on it now waits for the exec to finish.
2. Near the end of the exec, `proc_inherit_task_role(new_task, old_task)` copies the role to the new task.
3. If the role has just become Background, that is a policy change that includes sockets, so
   `task_policy_update_complete_unlocked()` calls `proc_apply_task_networkbg(task_pid(task))`.
4. That calls `proc_find(pid)` on the process doing the exec, which waits for itself.

After that, everything that looks the process up or walks the process list blocks too.

A full-screen game matters because macOS then sets the other apps' role to Background.
Simply hiding an app did not change its role to Background in a 10-second check.

## The test

- `ExecLauncher.app` runs `fork` + `execve("/usr/bin/true")` nonstop, standing in for a busy Terminal.
  It detects a stuck exec by a close-on-exec pipe that has not closed after 10 seconds.
- `FullScreenGame.app` declares itself a game and enters or leaves full screen every 3 seconds.

```
./build.sh              # needs Xcode or its command line tools
./run.sh --check        # 20 s, no launches of its own: does ExecLauncher's role become Background?
./run.sh --freeze-ok    # the real test, up to 10 minutes: CAN FREEZE THE MAC
```

If `--check` prints no `Background` line, macOS did not treat the window as a full-screen game, and the
real test cannot trigger the bug. A real full-screen game can then stand in for `FullScreenGame.app`.

Results go to `~/Library/Logs/ExecRoleDeadlock.log`, flushed to disk line by line. A line starting
`STUCK:` (after the time) means it reproduced. Restart the Mac then, even if it still seems to work.
The two apps can also be stopped early with `pkill ExecLauncher; pkill FullScreenGame`.

## License

MIT
