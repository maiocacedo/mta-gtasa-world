# Police-Only Context Steering and Syncer LOD

Status: accepted

Because MTA:SA 1.6 does not expose native GTA:SA `CAutoPilot` driving tasks for server-created peds, all steering must be driven via `setPedAnalogControlState` by the client Syncer. We decided to run 7-ray Context Steering, Pure Pursuit path tracking, and the distance-based K-Turn unstuck FSM exclusively on `gtasa_police` vehicles inside the `100–120 ms` Syncer tick with dynamic LOD (dropping to 3 rays when distant or on a clear straight), leaving `gtasa_traffic` on its lightweight 3-ray avoidance and keeping zero raycasts in `onClientRender`.

## Considered Options

- **Shared 7-ray Context Steering across traffic and police:** rejected because multiplying raycasts across up to 35 civilian vehicles per cluster degrades client FPS during dense pursuits for little gameplay gain.
- **Per-frame steering in `onClientRender`:** rejected because running 7–9 `processLineOfSight` calls per vehicle at 60+ Hz violates client CPU budgets.

## Consequences

- `gtasa_traffic` keeps simple lane-following and braking during normal cruise, while police cruisers gain wall-free cornering, PIT/ramming accuracy, and reliable K-turn recovery.
- High-level navigation state (`mode`, `role`, `waypoints`, `searchTarget`) remains server-owned so Syncer handoffs (`onElementStartSync`) recover cleanly without sharing local K-Turn timers.
- **Planned post-Wave 1 extension (on-demand traffic recovery):** keep the pure Context Steering + K-Turn math clean enough to later reuse as an on-demand emergency recovery mode in `gtasa_traffic` strictly gated by: (1) never active when stopped at a red light or red-light queue, (2) triggered only on static obstacle block (`> 2.0 s`), non-light stopped vehicle (`> 4.5 s`), or `flee` panic crashes, and (3) hard cap of at most `2` concurrent recovering civilian vehicles per Syncer.
