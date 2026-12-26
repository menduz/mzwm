# When the temperature widget reads NVML, in Rocq

A model of the rules of `src/lib/widgets/nvml.zig` (FEATURES.md WG11): at
each update the main thread asks for a reading only with the option
`nvidia_smi`, only while an NVIDIA GPU is awake and only when no reading
runs (`tick`); the thread of `src/wm/widgets/nvml.zig` loads the library one
time, opens NVML, reads the GPUs and closes NVML (`read`); the main thread
then shows the GPUs or logs the cause, each cause one time (`done`).
`bind.py` reads the five decisions of the code (`Shipped.v`). F01 is the
first text of WG11: an NVML that stays open while the GPU is awake keeps
the GPU awake, because the driver puts a GPU in runtime D3 only when no
program uses it. `PLAN.md` has the findings and the claims.

    ./gate check                 # the gate: anchors, build, claims, findings
    ./gate mutants               # source mutants: each must be rejected
    ./gate mutants --auto --module Model
    ./gate report --write        # PLAN.md

| File | What |
|---|---|
| `Model.v` | the state (the main thread, the thread, NVML, the GPU), the events tick, reading, wake, sleep |
| `Claims.v` | what holds with the wanted policy: NVML closed between updates, the GPU can sleep, no reading while it sleeps, one reading at a time, dlopen one time, the GPUs only after a success, each cause logged one time |
| `Shipped.v` | generated: the policy of the code |
| `Findings.v` | F01 and the traces of the conditional claims |
