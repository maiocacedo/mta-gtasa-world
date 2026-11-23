# Police Pursuit Feel Design

**Status:** approved for implementation by the user on 2026-11-23.

## Goal

Make police pursuit transitions feel closer to GTA: San Andreas while keeping the cooperative MTA implementation readable, fair, and reliable. Preserve the native wanted-star HUD and the current pursuit status banner, reduce instant detection after a vehicle spawn, make reinforcement behavior respond to evasion, and ensure a Rhino shot produces a visible and meaningful result.

## Current behavior

- Police spawn candidates use an 80–160 m ring, and spawn separation is checked against players.
- `MAX_LOS_DISTANCE` is 120 m and currently serves police sight confirmation as well as other police validations. Changing it globally would affect more than perception.
- A target enters the `evading` status after more than 2 seconds without fresh police line of sight; the brief `search` period precedes it.
- Cluster reinforcement currently uses the star profile's vehicle maximum and a cluster-centered road-node ring.
- The evade banner uses a fixed screen coordinate at `screenW - 310, y = 138`. It does not use the wanted-star position as its anchor.
- The Rhino controller turns the turret and pulses the driver's `vehicle_fire` control. It does not instantiate a projectile itself. The existing code also gates firing on `canShoot`, fresh LOS, 14–68 m range, aim error, and a 5.2 s cooldown.

## Approved behavior

### HUD

Keep GTA's native wanted stars untouched. Move only the existing status banner to the upper-right HUD area directly below the native stars. Align its right edge with the wanted-star group and leave a 6 px vertical gap at the 1280×720 reference scale; scale positions and dimensions with resolution. Keep the existing status text, colors, short clear-message lifetime, and escape-state data flow.

### Detection and evasion reinforcements

- Add a dedicated police perception radius of 70 m. Apply it to both the client Syncer's local LOS decision and server LOS acceptance/fresh-LOS validation. Keep `MAX_LOS_DISTANCE` for unrelated server-side validations, including police-assault reporting.
- Keep normal spawns and normal reinforcement caps through the existing search phase. Enter the evasion spawn policy only when a target has had no fresh validated police LOS for more than 2 seconds and the state is `evading`.
- For evading targets, select road nodes in a 180–300 m candidate ring and enforce the 180 m minimum distance against all players when choosing the node. The exact candidate list may be cluster-centered, but the final player-distance filter must prevent a cluster-center offset from producing a nearby spawn.
- For evasion-only clusters, cap future spawning at `max(1, floor(profile.maxVehicles / 2))` total active units. This is only a spawn ceiling: if the cluster already has more active units, keep them and add none; do not despawn police units already pursuing the player.
- Evaluate LOS/evasion per wanted target. A visible wanted player sharing a cluster with an evading player retains normal response. Do not let one evading player lower the response to a different player who is still visible.
- When police reacquire LOS, return that target to normal spawn policy.

### GTA:SA pursuit feel

Preserve existing star escalation, last-known-position navigation, PIT/drive-by behavior, and gradual star decay. This change focuses on arrival distance, pressure while evading, and perception. Do not introduce a new dispatch simulation, new weapons, a new wanted system, or broad AI refactors.

### Rhino cannon

The Rhino must produce a visible shot that can affect its intended target while preserving the existing one-shot-per-target rule, LOS/range/aim gates, and cooldown. Before choosing the firing mechanism, make the firing gates observable and confirm the client syncer and the vehicle-control result. Prefer the native Rhino cannon when it works for the server-side NPC driver. If MTA does not create/synchronize the native NPC shot in this setup, use a client-syncer-owned visual/projectile path only if it is supported by the MTA API and pair it with server-validated impact/damage; do not assume an unsynchronized client projectile is a valid fix. Keep projectile attribution and coop damage bounded to the intended target.

## Acceptance criteria

1. The status banner draws directly below the native wanted-star anchor with a 6 px reference-scale gap and scales with screen resolution. Native wanted stars are neither hidden nor redrawn.
2. A 120 m sight-validation/assault limit remains unchanged for unrelated behaviors; only police perception uses the new shorter radius.
3. During initial search, spawn ring and full profile cap remain unchanged.
4. After more than 2 s without fresh LOS, new police vehicles use the 180–300 m ring, remain at least 180 m from any player, and do not exceed half the profile cap rounded down (minimum one).
5. Existing units are not removed by the evasion policy; visible players sharing a cluster continue to receive normal reinforcements.
6. A Rhino produces an observable visible shot and target effect at valid range/LOS, while respecting one shot per target, aiming, and cooldown.
7. Targeted tests and the repository's three mandatory gates pass with zero errors and warnings. Update `docs/COMMANDS.md` to describe the revised pursuit behavior accurately.

## Validation notes

The repository already contains uncommitted local edits in the police resource and tests. Preserve those edits; review changes against the recorded pre-dispatch baseline. Use MTA 1.6 official behavior for turret radians, vehicle controls, and projectile synchronization rather than assuming GTA single-player NPC behavior transfers unchanged.

### Execution record (2026-11-23)

- Implemented and tested: native wanted stars remain untouched; the existing status banner uses a 6 px gap below the configured 1280×720 anchor; client and server police perception use the dedicated 70 m radius; evasion-only spawns use the farther ring and reduced ceiling after more than 2 seconds from the last positive LOS report. The anchor was asserted in coordinate tests but has not been compared to native stars in a live game screenshot.
- Review caught and fixed a stale-report timing bug: an expiring cached LOS report no longer refreshes the sighting clock. A regression test covers a positive report followed by an abrupt report stop.
- Rhino output remains unresolved. The local controller records the eligibility gate and `vehicle_fire` return, but an accepted control call does not prove a shell was emitted. The consulted MTA APIs do not establish a safe, synchronized NPC projectile path here: [setPedControlState](https://wiki.multitheftauto.com/wiki/SetPedControlState), [onVehicleWeaponFire](https://wiki.multitheftauto.com/wiki/OnVehicleWeaponFire), [createProjectile](https://wiki.multitheftauto.com/wiki/CreateProjectile). Do not treat acceptance criterion 6 as complete until a real runtime confirms a visible, target-bounded shot or a validated alternative is implemented.
- Full repository gates pass: metadata validation, 33 Python tests, Lua syntax/lint, and 270 Lua tests. No live-game projectile validation was available.
