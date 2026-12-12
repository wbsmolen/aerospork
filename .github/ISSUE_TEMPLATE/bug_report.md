---
name: Bug report
about: Something behaves differently from how it is documented
labels: bug
---

<!--
The guide explains each step below:
https://aerospork.app/docs/guide.html#troubleshooting
-->

**What happened, and what you expected instead**

**Steps to reproduce**

1.

**Version and config**

```
$ aerospork --version

$ aerospork config --config-path

```

Attach the config file too. A config path inside the `.app` bundle means that AeroSpork runs the
default config: you have no config, or yours failed to load. `aerospork reload-config --dry-run`
says why.

**Log**

Run this within an hour of the problem, and attach `aerospork.log`:

```
log show --last 1h --predicate 'subsystem == "com.wbs.aerospork"' --style compact > aerospork.log
```

If AeroSpork showed an internal error, attach its report from `~/Library/Logs/com.wbs.aerospork/`.

**Verbose trace**, for a layout or focus problem:

1. Start the stream. Do not add a `category` filter, because the trace is under category `Debug`:
   ```
   log stream --debug --predicate 'subsystem == "com.wbs.aerospork"' > aerospork-trace.log
   ```
2. In another terminal, turn tracing on. It starts at once, with no restart:
   ```
   aerospork debug-log on
   ```
3. Reproduce the problem.
4. Turn tracing off, then stop the stream with Control-C. Attach `aerospork-trace.log`.
   ```
   aerospork debug-log off
   ```

**Monitors**, if the problem involves monitors or docking:

```
$ aerospork list-monitors --format '%{monitor-id} %{monitor-name} %{monitor-fingerprint}'

```

Remove the UUIDs if you do not want to publish them. They identify specific hardware.
