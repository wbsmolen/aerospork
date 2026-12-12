---
name: Bug report
about: Something behaves differently from how it is documented
labels: bug
---

**This issue is public.** Share only the relevant excerpts. Remove secrets, environment values,
private commands, document titles, personal paths, display UUIDs and serial numbers. Review every
attachment, including logs and screenshots. For a security problem, use
[private reporting](https://github.com/wbsmolen/aerospork/security/advisories/new).

**What happened and what you expected**

**Steps to reproduce**

1.

**Versions and config**

Include your macOS version, the output of `aerospork --version` and the smallest config snippet
that reproduces the problem. Check `aerospork config --config-path` locally. A path inside the app
means the default config is active. Run `aerospork reload-config --dry-run` to check for errors.

**Log**

Note the time of the problem. Within an hour, save the log locally and share the relevant lines.

```sh
log show --last 1h --predicate 'subsystem == "com.wbs.aerospork"' --style compact > aerospork.log
```

**For layout or focus problems**

1. Start the stream before enabling tracing.
   ```sh
   log stream --debug --predicate 'subsystem == "com.wbs.aerospork"' > aerospork-trace.log
   ```
2. In another terminal, turn tracing on. No restart is needed.
   ```sh
   aerospork debug-log on
   ```
3. Reproduce the problem once. Note the exact shortcut or command.
4. Turn tracing off, then stop the stream with Control-C.
   ```sh
   aerospork debug-log off
   ```

If fullscreen is involved, identify the fullscreen app and the window you wanted to move.
Does the move work after leaving fullscreen? Is “Displays have separate Spaces” on?

**For display problems**

```sh
aerospork list-monitors --format '%{monitor-id} %{monitor-width}x%{monitor-height}'
```

See [Troubleshooting and bug reports](https://aerospork.app/docs/guide.html#troubleshooting)
for additional diagnostics.
