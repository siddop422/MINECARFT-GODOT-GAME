# VoxelCraft — Godot 4.8

A lightweight voxel sandbox with offline single-player survival/creative play, procedural chunks, villages, mobs, block editing, touch controls, and ENet LAN/IP multiplayer.

## Run the Windows build

Keep `VoxelCraft.exe` and `VoxelCraft.pck` in the same folder, then launch the EXE. The PCK is the small game-data file; the EXE contains the Godot engine runtime.

## Controls

- **WASD** move, mouse look, **Space** jump, **Shift** sprint.
- **Left click** breaks a block; **right click** places one.
- **1–0** selects hotbar slots; **Esc** opens settings.
- In creative mode, double-tap **Space** to toggle flight; **Ctrl** flies down.
- Android touch movement, look, jump, break, and place controls are enabled automatically.

## Performance and multiplayer changes in 1.0.2

- Default view radius reduced from 3 to 2 chunks; mobile uses 1.
- Only one new chunk is meshed per frame, and spawn builds only its center chunk synchronously.
- Realtime shadows disabled on voxel chunks/sun to reduce GPU cost.
- Mob cap reduced to 8 on desktop and 4 on mobile.
- Unloaded voxel arrays are released; only edited block overrides are retained.
- The host shares the world seed with new clients, so all peers generate the same terrain.
- Block edits go through the host; player positions are relayed by the host at 15 Hz and interpolated on clients.

## Multiplayer

The game starts in **offline single-player** without requiring a network connection. To play together, open Settings, host on one device, then join its LAN IP and port `25565` from the other device. For play across the internet, the host must be reachable through firewall/port-forwarding or a public server. The current multiplayer sync covers player movement and block edits; it is not a matchmaking service.

## File sizes

The source-only archive contains the GDScript/project files and is far below 1 MB. A standalone Godot Windows application cannot be 1 MB because the executable includes the engine runtime. The Windows runtime and tiny game-data PCK are separated so the PCK can be compressed independently. The combined ZIP uses maximum DEFLATE compression.

## Build

Godot 4.8 stable. Pushes to `main` build:
- `VoxelCraft.exe` + `VoxelCraft.pck` (Windows x86_64)
- `VoxelCraft.apk` (Android arm64, debug signed for sideload/testing)
- `VoxelCraft-Ports.zip` (both platform builds)
- `VoxelCraft-Source.zip` (source only, under 1 MB)

The APK is debug-signed for testing/sideloading, not Play Store submission. A Play Store release needs a private release keystore and AAB export.
