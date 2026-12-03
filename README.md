# SuperMoveRBLX: Dynamic Movement (R6)

A client-side parkour and movement system for Roblox R6 characters.

> This repository is a **code snapshot** exported from Roblox Studio. It is not set up for Rojo syncing.
> The folder layout mirrors the Studio Explorer tree, so the structure is easy to follow.
> `.server.luau` files are Scripts, `.client.luau` files are LocalScripts, and plain `.luau` files are ModuleScripts.

Design principles:
- Be lenient when judging what the player meant, and make the result look flashy.
- Every action keeps the player's momentum, and adds to it where possible.

## Structure

```
src/
├─ ReplicatedStorage/DynamicMovement/      (Folder)
│  ├─ MovementController.luau   Core: input, state machine, ground/air/slide physics,
│  │                            collide & slide, step-up, narrow-path assist, replication
│  ├─ Parkour.luau              Vault / mantle / wall run / wall jump, chained traversal
│  ├─ Collision.luau            Ground probe, capsule sweep, obstacle/wall/gap/narrow-path scans
│  ├─ PoseController.luau       R6 procedural animation (drives Motor6D.C0) + IK + animation-ID slots
│  ├─ CameraFX.luau             FOV, tilt, shake, landing dip, shoulder camera
│  ├─ Effects.luau              Sounds, wind, particles, remote grapple rope
│  ├─ HUD.luau                  Crosshair, speedometer, module cooldown, toasts
│  ├─ Input.luau                Key bindings (keyboard / gamepad / mobile)
│  ├─ Config.luau               Default values (studs / seconds / degrees)
│  ├─ TuningSync.luau           Overrides Config with Tuning attributes, applied live
│  ├─ Util.luau                 Math helpers, Signal
│  ├─ DebugDraw.luau            Visualizes hit checks (F2)
│  ├─ DebugPanel.luau           Speed / action log panel (F3)
│  ├─ Mobility/                 (Folder) Mobility modules; one equipped at a time
│  │  ├─ MobilityBase.luau
│  │  ├─ Thruster.luau          Thruster (burst boost)
│  │  └─ Grapple.luau           Grapple (auto lock-on, swing, ledge assist)
│  ├─ Remote                    (RemoteEvent, not in this repo)
│  └─ Tuning                    (Configuration, not in this repo; see below)
├─ ServerScriptService/
│  └─ DynamicMovementServer.server.luau   Module assignment, state relay, collision group setup
└─ StarterPlayer/StarterPlayerScripts/
   └─ DynamicMovementClient.client.luau   Starts the controller
docs/
├─ animation-plan.md            Procedural animation / IK design notes
└─ movement-ux-research.md      Movement UX research notes
```

Instances that are not scripts (`Remote`, `Tuning`) are not included in this repo. If you rebuild this in Studio:
- Create a `RemoteEvent` named `Remote` and a `Configuration` named `Tuning` under `DynamicMovement`.
- Under `Tuning`, add one child `Configuration` per section (Move, Air, Vault, …).

## Tuning

- Default values live in the `Config.luau` tables.
- In Studio, you tune by editing attributes on `ReplicatedStorage.DynamicMovement.Tuning/<Section>`.
  The attribute name is the key, for example `Tuning/Move` → `RunSpeed`.
- If you change a client-side Tuning attribute during play, the change applies immediately (`TuningSync`).
- The attributes are split into per-section child Configurations because, in the play copy, a single instance keeps only a limited number of attributes.

## Controls (defaults)

| Input | Action |
|---|---|
| Move | Run (no sprint key; default speed is high) |
| Space | Context-aware action: vault / mantle / wall run / wall jump / jump. Hold to repeat. |
| Ctrl / C | Manual slide (also triggers automatically on downhill slopes and under low gaps) |
| Q | Mobility module (Thruster / Grapple) |
| T | Switch module (test only) |
| Alt | Free the cursor while held |
| F2 / F3 | Hit-check visualization / speed panel |

Automatic actions: auto vault, mantle and wall run, step-up, corner nudge, narrow-path balance assist, and a landing roll after a high drop.

## Implementation notes

- **Collision.** The character body is moved into the `DM_Ghost` collision group. Collision is handled by a capsule made of two spheres welded to the HRP.
- **Velocity.** Velocity is computed once per render frame and written directly. `Humanoid` is used only as a servo for state and ground snapping.
- **Animation.** In the current engine, `Motor6D.Transform` values written from scripts are ignored. Poses are therefore applied by multiplying into `C0`. The local character's default `Animate` script is turned off; it is turned back on for ladders, swimming and sitting.
- **Animation slots.** If you put an animation ID in a `Config.Animation.Id_*` slot, that action plays as an AnimationTrack instead. The IK and lean layers keep running on top.
- **Grapple targets.** Parts or Attachments with the `GrapplePoint` tag get priority as grapple lock-on targets. Set the attribute `NoGrapple=true` on a part to exclude it from grappling.
