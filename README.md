# macOS 27.2.1: execve() deadlocks when a full-screen game takes over

A test program for a suspected macOS kernel deadlock that freezes the whole Mac until the
watchdog restarts it (`userspace watchdog timeout: no successful checkins from WindowServer`).

> **Warning:** the real test is meant to freeze your Mac and force a restart. Save everything and
> close every other app first, or use a spare Mac.

**Status: reproduced on 2026-12-28 with this test**, on the Mac described below. The first full run of this
version got a stuck launch about 10 seconds in, at the second switch to Background. The Mac froze and the
watchdog restarted it 10 minutes later, with the same panic and the same 14 kernel frames as the two freezes
seen in normal use. That is one full run, so how often it reproduces is not known.

| Time | Event |
|---|---|
| 23:53:31 | Test started (8 workers, 300 idle processes) |
| 23:53:35.155 | Terminal's role set to Background, first time |
| 23:53:41.085 | Terminal's role set to Background, second time |
| 23:53:51 | Test reports a `fork` worker with no progress for 10 seconds |
| 00:03:22 | Watchdog panic. `spinner`, just forked by that worker, is caught mid-exec |

An earlier version (339,696 launches, 100 switches to Background, 16 workers, few other processes) ran for 10
minutes without a stuck launch. This version launches programs several times faster and adds the idle processes.

Reported to Apple on 2026-12-29 as **FB26163625**.

## What was seen in normal use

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

## Cause

The affected kernel ships without most symbols. The chain below was found by matching the return
addresses above, and the calls just before them, in `kernel.release.t6050` against public source
(xnu-12377.121.6, which is older). `proc_find` is confirmed by its symbol. The other names are inferred.

| Frame | Function |
|---|---|
| 6664264 | `execve` code, calling `ipc_importance_exec_switch_task(old_task, new_task)` |
| 174152 | `ipc_importance_exec_switch_task`, with `ipc_importance_inherit_from_task` inlined |
| 167264 | importance hold and propagation |
| 168516 | `ipc_importance_task_process_updates` |
| 971076 | `task_policy_update_complete_unlocked` |
| 6821888 | `proc_apply_task_networkbg` |
| 6743720 | `proc_find`, waiting for the exec to finish |

1. `execve()` marks the process as in exec, so `proc_find()` on it waits until the exec finishes.
2. During the exec, the old task passes its importance to the new task, which triggers a policy update.
3. If the app's role became Background since the new task was created, that update also changes the
   background state of sockets, so it calls `proc_apply_task_networkbg()` with the task's own pid.
4. That calls `proc_find()` on the process doing the exec. It waits for itself, forever.

`runningboardd` reaches the same function (return address 347628, in the coalition code) while changing
the role of the app's processes, and then blocks on the stuck one. So does everything that looks the
process up or walks the process list.

The old task has to still be passing on importance while the role change is already under way, so the
window is short. It is probably longer when the app has many processes, which is why the test adds idle ones.

A full-screen game matters because macOS then sets the other apps' role to Background.
Hiding an app did not do that in a 10-second check.

An earlier version of this page blamed `proc_inherit_task_role()`. That was wrong.

## The test

- `spinner` runs under Terminal. Half its workers replace themselves with `execve()` again and again, half
  `fork` and exec `/usr/bin/true`. A worker that makes no progress for 10 seconds is reported as stuck.
- `FullScreenGame.app` declares itself a game and enters or leaves full screen every 3 seconds.

```
./build.sh              # needs Xcode or its command line tools
./run.sh --check        # about 25 s, no launcher: does Terminal's role become Background?
./run.sh --freeze-ok    # the real test, 10 minutes: CAN FREEZE THE MAC
```

Results go to `~/Library/Logs/ExecRoleDeadlock.log`, flushed to disk line by line. A `STUCK:` line means it
reproduced. Restart the Mac then, even if it still seems to work.
To stop early: press Control-C in Terminal, then run `pkill FullScreenGame`.

## License

MIT
