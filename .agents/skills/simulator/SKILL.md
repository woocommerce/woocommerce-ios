---
name: simulator
description: Discover and boot an iOS simulator. Use before any command that needs a simulator UDID.
user-invocable: true
allowed-tools: "Bash"
argument-hint: "[iphone|ipad]"
---

# Discover and Boot iOS Simulator

```bash
UDID=$(Scripts/find-simulator.sh iphone)   # or: ipad
```

The script returns a booted device of that type, or boots an available one. It prints the UDID on stdout and
status on stderr. Report the simulator name and UDID to the caller. Installed simulator names change with Xcode
versions, so discover devices instead of assuming a name such as `iPhone 16`.

The Watch app cannot be verified on an iOS simulator: it needs a separate watchOS simulator destination.
