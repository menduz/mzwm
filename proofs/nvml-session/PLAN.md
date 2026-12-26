# NvmlSession: what is proven and what to fix

When the temperature widget of kwm reads NVML, and what it shows and logs after a reading (src/lib/widgets/nvml.zig: tick, read, done; FEATURES.md WG11): no reading without the option or while the NVIDIA GPUs sleep, one reading at a time, dlopen one time, nvmlShutdown after each nvmlInit so that kwm keeps no GPU awake, the GPUs only after a reading that succeeds, and each cause logged one time.

10 claims proven, 0 findings open, 1 repaired, 0 accepted.

## To fix (0 open)

## Proven

| Claim | Says | Theorem | Code |
| --- | --- | --- | --- |
| C01 | kwm closes NVML at the end of each reading: between two updates NVML is never open in kwm (WG11). | `Claims.closed` | `src/lib/widgets/nvml.zig:77`, `src/wm/widgets/nvml.zig:226` |
| C02 | The widget keeps no GPU awake: when no other program uses the GPU, the driver can put it in runtime D3 (WG11). | `Claims.sleeps` | `src/lib/widgets/nvml.zig:77`, `src/wm/widgets/nvml.zig:226` |
| C03 | Without the option, or while the GPUs sleep, an update asks for no reading and the widget shows no GPUs (WG11). | `Claims.no_reading_asleep` | `src/lib/widgets/nvml.zig:43`, `src/wm/widgets/nvml.zig:83` |
| C04 | At most one reading runs at a time (WG11). | `Claims.one_at_a_time_holds` | `src/lib/widgets/nvml.zig:43`, `src/lib/widgets/nvml.zig:54`, `src/wm/widgets/nvml.zig:83` |
| C05 | kwm loads the library one time (WG11). | `Claims.loads_once` | `src/lib/widgets/nvml.zig:77`, `src/wm/widgets/nvml.zig:226` |
| C06 | After a reading, the widget shows the GPUs only when the reading succeeded (WG11). | `Claims.shown_iff_ok` | `src/lib/widgets/nvml.zig:54` |
| C07 | An error gives no readings only until a reading succeeds: with the library and the driver, the next update shows the GPUs again, whatever failed before (WG11). | `Claims.recovers` | `src/lib/widgets/nvml.zig:43`, `src/lib/widgets/nvml.zig:54`, `src/lib/widgets/nvml.zig:77` |
| C08 | kwm logs a cause one time: the same cause again adds no line to the log (WG11). | `Claims.logs_once` | `src/lib/widgets/nvml.zig:54` |
| C09 | A cause that kwm did not log last gives a line in the log (WG11). | `Claims.logs_new` | `src/lib/widgets/nvml.zig:54` |
| C10 | A reading that succeeds clears the last cause, so the next error is logged again (WG11). | `Claims.ok_clears` | `src/lib/widgets/nvml.zig:54` |

## Repaired

| Finding | What was wrong | Test | Claim |
| --- | --- | --- | --- |
| F01 | An NVML that stays open while the GPU is awake keeps the GPU awake for ever | `The Zig test 'a reading closes NVML again' of src/lib/widgets/nvml.zig counts nvmlInit and nvmlShutdown of a fake driver.` | C02 |

## Not covered

- The names and the temperatures of the GPUs (nvmlDeviceGetName, nvmlDeviceGetTemperature) and their order in the tooltip: the Zig of src/wm/widgets/nvml.zig and the tests of thermal.zig.
- A GPU that goes to runtime D3 between the update that asks for a reading and the reading in the thread: the reading wakes it one time. The thread starts at once, so the window is short.
- Whether a reading at each update (2 s) keeps a GPU from runtime D3 because the driver waits for a longer idle time: the model lets the GPU sleep at any time between two readings.
- The thread itself (the pipes, a reading that never ends): the model makes a reading one step.
