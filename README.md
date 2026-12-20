# VoxelCraft (Godot)

An infinite voxel sandbox with procedural terrain and chunk meshing, survival/creative modes, mobs, villages, block placement/breaking, touch controls, settings, and ENet multiplayer.

## Requirements

- Godot **4.8 stable**.
- The project uses the GL Compatibility renderer for broad desktop and Android support.

## Run in Godot

1. Open this folder in Godot 4.8.
2. Open `main.tscn` or press **F5** to run the project.
3. Desktop: WASD to move, mouse to look, Space to jump, Shift to sprint, left click to break blocks, right click to place, number keys to select a hotbar slot, Esc for settings.
4. Android: touch movement/look and on-screen action controls are enabled automatically.

## Build

Each push to `main` runs the GitHub Actions export pipeline and attaches these files to the GitHub release:
- `VoxelCraft.exe` — Windows x86_64.
- `VoxelCraft.apk` — Android arm64 debug-signed APK.
- `VoxelCraft-Ports.zip` — both binaries and this README.

The Android APK is debug-signed for sideloading/testing, not Play Store publication. A Play Store release needs a separately managed private release keystore and an AAB export.

## Multiplayer note

The supplied game code provides ENet host/join controls and player/block synchronization. For internet play across networks, a reachable public host or port forwarding is required; this project does not include matchmaking.
