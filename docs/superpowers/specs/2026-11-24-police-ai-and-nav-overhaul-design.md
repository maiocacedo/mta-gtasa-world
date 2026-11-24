# Police AI & Navigation Overhaul Design (Waves 1–3)

**Date:** 2026-11-24
**Status:** Approved design baseline (Q1–Q11 settled via `grill-with-docs`); awaiting final user go-ahead before code edits.
**References:**
- [AGENTS.md](file:///C:/Projetos/MTAresources/AGENTS.md)
- [GLOSSARY.md](file:///C:/Projetos/MTAresources/GLOSSARY.md)
- [2026-11-24-police-npc-ai-deep-research.md](file:///C:/Projetos/MTAresources/docs/superpowers/research/2026-11-24-police-npc-ai-deep-research.md)
- [ADR-0001](file:///C:/Projetos/MTAresources/docs/adr/0001-police-only-context-steering-and-syncer-lod.md), [ADR-0002](file:///C:/Projetos/MTAresources/docs/adr/0002-gta4-lkp-search-zone-and-full-cooldown-clearance.md), [ADR-0003](file:///C:/Projetos/MTAresources/docs/adr/0003-dx-radar-overlay-for-search-zone-and-vision-cones.md)

---

## 1. Goals & Non-Goals

### Goals
1. Eliminate wall-bumping / reverse-loop police driving via **Context Steering (7 rays, police-only)**, **Pure Pursuit**, and a **distance + clearance K-Turn Unstuck FSM**.
2. Fix long-range navigation via **Partial Path A\*** (`stepLimit = 200` + best-so-far fallback) and **Driveable LOS** (`PATH_FOLLOW ↔ DIRECT_PURSUIT`).
3. Replace unfair player-centered evasion spawns and 2-second search windows with **GTA IV-style per-player pursuit phases** (`ACTIVE_PURSUIT` → `SEARCH` anchored on LKP → zero-spawn `COOLDOWN` with full star clearance).
4. Add tactical minimap readability: flashing police vehicle blips (`<= 250 m`), circular **Search Zone**, and toggleable **FOV vision cones** (`police_radar_cones`, default `true`) on both native radar DX overlay and the `M` map.
5. Enforce **no intentional run-over of on-foot players** by normal cruisers (tactical stop-and-dismount), reserving direct on-foot ramming exclusively for **Rhino (`432`)**.
6. Add **Wave 3 tactical squad coordination** (`PURSUER` vs `INTERCEPTOR` vs `SEARCHER`), **Vehicle Swap Stealth**, and **hidden Cooldown acceleration (`1.75x`)**.
7. Fix critical/high review findings directly inside the affected waves (`DESPAWN_RADIUS` hysteresis, `POL-EXPL-1/2` explosion reporting, LKP update on new crime, `maxVehicles` curve `2/3/4/5/6/7`).

### Non-Goals
- Do **not** enable always-on Context Steering in `gtasa_traffic` (civilian traffic stays on lightweight 3-ray avoidance during normal cruise; an optional post-Wave 1 **on-demand recovery** extension is reserved strictly for stuck static blocks `> 2.0 s`, non-light stalled cars `> 4.5 s`, or `flee` crashes, capped at `2` concurrent civilians per Syncer — see [ADR-0001](file:///C:/Projetos/MTAresources/docs/adr/0001-police-only-context-steering-and-syncer-lod.md)).
- Do **not** implement `ROADBLOX.DAT` roadblocks in Waves 1–3 (deferred to optional future Wave 4).
- Do **not** replace the native GTA:SA radar or wanted stars.
- Preserve coop vehicle accomplices, authoritative server dismount/reboard, `3★+` drive-by, and `6★` Rhino.

---

## 2. Wave 1 — Smart Driving, Robust A\* & Driveable LOS

### 2.1. `gtasa_nav` — Partial Path A\* & Batch Node Return
- **`s_nav_logic.lua` (`findPath`):**
  - Default/police `INTERCEPT_MAX_STEPS`: `16 → 200` (clamped safely; still bounded to protect server tick time).
  - Track `bestPartialId` with minimum heuristic `h(node, goal)` among visited nodes (excluding `startId` when better nodes exist). If `expansions > stepLimit` or open set exhausts without reaching `goalId`, reconstruct and return the partial path to `bestPartialId` instead of `{}` (keep exact empty return only when `startId` has no reachable progress).
- **`s_main.lua` (`gtasa_nav`):**
  - Add export `findPathCoords(nodeType, startId, goalId, maxSteps, allowWrongWay)` returning `{ { id=..., x=..., y=..., z=... }, ... }` in a single cross-resource call (eliminates N per-waypoint `getNodeById` export calls).
- **`gtasa_police/server/s_main.lua`:**
  - Amortize A\* recalculations to at most `3` units per `500 ms` server tick (round-robin queue).
  - Preserve client waypoint progress on refresh unless target destination moved `> 20 m`, role/phase changed, or unit requested replan after repeated stuck attempts; emit sync only when waypoints/state materially changed.

### 2.2. Pure Steering & K-Turn FSM (`gtasa_police/shared/g_police_data.lua`)
All steering math stays pure Lua 5.1.5 and unit-tested:
- **Context Steering (`computeContextSteering`):**
  - 7-ray fan in `[-78°, +78°]` (`0°, ±18°, ±42°, ±78°`), adaptive ray length `clamp(8.0 + 0.16 * speedKmh, 8.0, 24.0)`.
  - `Interest[i] = max(0, dot(dir_i, goalDir))`; `Danger[i] = clamp(1 - (hitDist - startDist) / (rayLen - startDist), 0, 1)`.
  - Chassis-width **Danger Bleed** (`0.45 * Danger[i]` into neighbors `i-1, i+1`); zero rays with `Danger[i] > 0.75`; weighted average around best unblocked ray.
  - **Dynamic LOD:** drop to 3 rays (`0°, ±42°`) when unit is `> 100 m` from Syncer or `centerRay` was clear for 3 consecutive ticks; expand to 7 rays when `< 90 m` or obstructed.
  - **Allied separation:** other police vehicles remain in `Danger` (reduces rear-ending and naturally fans cruisers into boxing-in formations).
- **Pure Pursuit (`computePurePursuitLookahead`):**
  - Adaptive lookahead `Ld = clamp(8.0 + 0.22 * speedKmh, 8.0, 26.0)` projected onto waypoint polyline; curvature `kappa = 2 * xLocal / (Ld * Ld)`.
  - Predictive corner braking using upcoming 2 waypoint segments so cruisers decelerate *before* 90° turns.
- **Unstuck K-Turn FSM (`stepUnstuckFsm`):**
  - States: `DRIVE` → `STUCK_CHECK` (displacement `< 1.5 m` over `1.1 s` while accelerating, or all frontal rays `> 0.85`) → `REVERSE_COMMIT` → `PIVOT_EXIT` → `DRIVE`.
  - Progress anchor tracks real world displacement (catches spinning tires).
  - Reverses with inverted steering toward the lower-danger side; casts 1 **rear ray (`6.0 m`)** *only during `REVERSE_COMMIT`*, aborting reverse immediately if rear obstacle `< 2.5 m`.
  - Exits `REVERSE_COMMIT` when backed `>= 6.5 m`, frontal clearance `>= 7.5 m`, rear blocked `< 2.5 m`, or timeout `3.2 s`.
  - `PIVOT_EXIT` commits moderate throttle (`35–45 km/h`) toward escape heading for up to `1.4 s` (or `>= 4.5 m` progress / `<= 25°` alignment) before returning to `DRIVE`.
  - After `>= 2` failed unstuck attempts in `12 s`, signals server for A\* replan (or silent off-screen recycle if `> 120 m` from all players).
  - Full K-Turn FSM state preserved across `gtasa:policeSyncState` refreshes.

### 2.3. Driveable LOS & On-Foot Non-Ramming Rule
- **Driveable Corridor (`hasDriveableLOS` in `c_police_sync.lua`):**
  - Requires `|targetZ - vehZ| <= 4.5 m`, `dist <= 95 m` (during `ACTIVE_PURSUIT`), active vision (or `dist <= 22 m` recently seen `< 1.5 s`), and 2 parallel bumper rays (`±0.95 m` lateral, `z + 0.45 m`) ignoring ground slopes (`normalZ >= 0.75`).
  - **String Pulling:** in `PATH_FOLLOW`, skip ahead to `wp[idx+1]`/`wp[idx+2]` when clear.
- **On-Foot Target Protection (Cruisers vs Rhino):**
  - **Normal police vehicles (`model ~= 432`) when target is on foot:**
    - Disable `isRammingClose`.
    - **Include** the on-foot target ped in the Context Steering `Danger Map` so cruisers steer away instead of running the player over.
    - Begin braking earlier (`<= 35 m`), decelerating smoothly to halt in the tactical dismount band (`14–22 m`) where authoritative server dismount deploys officers on foot.
  - **Rhino (`model == 432`):**
    - Keep target ped **excluded** from `Danger Map` and retain direct `DIRECT_PURSUIT` / ramming against on-foot players (since Rhino never dismounts and has no synchronized cannon projectile).

---

## 3. Wave 2 — GTA IV Search Mode, Vision Cones, Fair Spawns & Tactical Minimap

### 3.1. Per-Player Pursuit State Machine (`s_police_logic.lua`)
Three explicit phases per wanted player (`ACTIVE_PURSUIT`, `SEARCH`, `COOLDOWN`), plus transient `ESCAPED` (`2.2 s` HUD toast):
- **Initial / Escalation Arrival Grace:** raising stars (from `0` or higher) sets `ACTIVE_PURSUIT` with a **`10 s` arrival grace** (`arrivalGraceUntilMs`) and updates `LKP` (`lkpX, lkpY, lkpZ, lkvX, lkvY`) to the player's current position (fixes R1-14 and R1-15).
- **`ACTIVE_PURSUIT → SEARCH`:** after `> 3.0 s` without confirmed detection (and past `arrivalGraceUntilMs`). Locks the player's circular **Search Zone** on their LKP with star-scaled radius:
  - `1★: 140 m`, `2★: 170 m`, `3★: 210 m`, `4★–6★: 260 m`.
  - Records `lkv` (last known velocity) to extrapolate an initial investigation point `LKP + clamp(LKV * 2.5s, max 45 m)` snapped to nearest road node for the 1–2 closest cruisers.
- **Distributed Node Sweeping in `SEARCH`:**
  - When a `SEARCHER` unit reaches `< 18 m` of its current search node, server assigns the least-recently-visited road node inside the Search Zone that is `> 40 m` from other searchers' targets.
- **`SEARCH → COOLDOWN`:** triggers when **either** (a) player exits the Search Zone (`dist2D(player, LKP) > searchRadius`) without LOS, **or** (b) Search sweep timeout expires unseen (`1★: 25 s`, `2★: 30 s`, `3★: 35 s`, `4★: 40 s`, `5★: 45 s`, `6★: 45 s`).
- **`COOLDOWN → ESCAPED`:** full clearance (`N★ → 0★`) when cooldown timer completes (`1★: 20 s`, `2★: 30 s`, `3★: 40 s`, `4★: 50 s`, `5★: 60 s`, `6★: 70 s`). Re-entering the old Search Zone unseen does **not** pause or reset `COOLDOWN`; only confirmed detection snaps back to `ACTIVE_PURSUIT`.
- **Coop Isolation:** each wanted player owns independent phase, LKP, Search Zone, and timers (while vehicle accomplice propagation remains intact when riding together).

### 3.2. Escalation Curve & Spawn/Despawn Hysteresis
- **Official `maxVehicles` curve (`1★–6★`):** `2 / 3 / 4 / 5 / 6 / 7` per cluster (including Rhino at `6★`).
- **Hysteresis rules (resolves critical R1-01 / R2-B1 bug):**
  - `ACTIVE_PURSUIT`: spawn ring `90–170 m` (preferring outside short frontal cone `< 140 m`), despawn `> 300 m` from all players.
  - `SEARCH`: spawn **only on the Search Zone rim** (`0.75 * R` to `1.15 * R` around **LKP**, always `>= 110 m` from every player), capped at `max(2, ceil(maxVehicles * 0.6))`; never despawn existing units inside `340 m`.
  - `COOLDOWN`: **zero new police spawns**; existing units keep patrolling until `> 340 m` from all players.

### 3.3. Cone Vision, Audio Proximity, Awareness Grace & Explosion Fix
- **Detection model (`computePolicePerception` pure helper + Syncer check):**
  - **Frontal Vision Cone:** `±60°` (`120°` total), range **`75 m`** normal; **`40 m`** when player is crouched on foot, stationary in vehicle with engine off, or under **Vehicle Swap Stealth**. Dot-product filter runs *before* `isLineOfSightClear` (saves raycasts).
  - **360° Proximity / Audio:** **`16 m`** quiet, **`35 m`** if player is accelerating rapidly, honking, or firing nearby.
  - **Awareness Grace:** at `> 25 m`, require **`0.5 s`** continuous LOS before escalating `SEARCH`/`COOLDOWN` back to `ACTIVE_PURSUIT` (instant at `<= 25 m`).
- **Server Explosion & LOS Hygiene (fixes R3 `POL-EXPL-1/2`):**
  - Client tracks `lastExplosiveFireMs` for explosive weapons (`16, 18, 35, 36, 39`), ignores vehicle explosion types (`4, 5, 6, 7`) unless recent explosive fire (`<= 3000 ms`), and uses separate client/server throttles for shots vs explosions.

### 3.4. Tactical Minimap, Radar Overlay & HUD Text
- **Live Config Key (`gtasa_core/shared/g_config_schema.lua` + `gtasa_freeroam` ModMenu):**
  - `police_radar_cones` (`boolean`, default `true`), toggleable via `/gtasa set police_radar_cones true|false` and ModMenu `Caos / Extras`.
- **Client Visuals (`gtasa_police/client/c_police_radar.lua` — new focused module):**
  - Police vehicle blips via client-side `createBlipAttachedTo` (up to `250 m`, alternating blue/red while local player has `>= 1★`, cleaned up on `0★` / wasted / stop).
  - Circular **Search Zone** (translucent blue/red pulsing circle on LKP during `SEARCH`) and optional **FOV vision cones** (when `police_radar_cones == true`) rendered via DX anchored to `getPlayerHudComponentProperty("radar", "position"/"size")` with circular clipping (plus `640×448` fallback).
  - Mirror Search Zone circle + police positions/cones onto the `M` map (`gtasa_freeroam/client/c_map_gps.lua`) via exported/shared client getter.
- **Evade Banner (`renderEvadeHud`, preserving B3 star-anchored geometry):**
  - `ACTIVE_PURSUIT` (red): `"PERSEGUICAO POLICIAL ATIVA: N ESTRELAS"`
  - `SEARCH` (yellow): `"POLICIA PROCURANDO NA AREA: XXs (SAIA DO CIRCULO)"`
  - `COOLDOWN` (green): `"DESPISTANDO A POLICIA: XXs"` (`" (ESCONDIDO)"` when Wave 3 boost active)
  - `ESCAPED` (green, `2.2 s`): `"VOCE DESPISTOU A POLICIA"`

---

## 4. Wave 3 — Tactical Squad Roles, Vehicle Swap Stealth & Hidden Cooldown Boost

- **Dynamic Squad Roles (`assignPoliceSquadRoles` in `s_police_logic.lua`):**
  - In `ACTIVE_PURSUIT`: closest `1–2` cruisers (and any Rhino) assigned **`PURSUER`** (direct chase / PIT / ramming or on-foot dismount); next `1–2` fast/ahead cruisers assigned **`INTERCEPTOR`** routing via A\* to projected road node `playerPos + velocity * 5s` to cut off intersections ahead; remaining units fill `PURSUER`/`INTERCEPTOR` balanced.
  - In `SEARCH` / `COOLDOWN`: all units take role **`SEARCHER`** (distributed Search Zone sweep).
- **Vehicle Swap Stealth (`s_police_logic.lua` + `s_main.lua`):**
  - On `onPlayerVehicleEnter` while wanted and `hasAnyLOS == false` (into a different vehicle element than last seen in), set `rec.vehicleSwapStealth = true` and notify player once (`"Veiculo trocado fora de visao — deteccao reduzida"`).
  - Halves frontal visual detection range (`75 m → 40 m`) until recognized at `<= 25 m` (or continuous grace completes) or player commits a new crime.
- **Hidden Cooldown Acceleration (`s_police_logic.lua`):**
  - During `COOLDOWN`, if player stays out of LOS, outside every unit's vision cone, and at low speed (`< 10 km/h`) for `> 4 s`, cooldown ticks at **`1.75x`** speed and banner shows `(ESCONDIDO)`.

---

## 5. Verification & Acceptance Criteria

1. **Unit & E2E Tests (TDD Red → Green):**
   - `gtasa_nav`: Partial Path A\* returns best-progress path when `stepLimit` reached; `findPathCoords` returns coords in 1 call.
   - `gtasa_police`: Context Steering (wall avoidance, danger bleed, target vehicle excluded for PIT, on-foot ped *included* for normal cruiser and *excluded* for Rhino); Pure Pursuit curvature & braking; K-Turn FSM transitions (`DRIVE → STUCK_CHECK → REVERSE_COMMIT → PIVOT_EXIT`, rear-ray abort); Driveable LOS (`ΔZ > 4.5 m` blocks direct pursuit); 3-phase FSM (`ACTIVE_PURSUIT → SEARCH → COOLDOWN → ESCAPED` full clearance, arrival grace, LKP refresh on new crime, Search timeout, coop isolation); spawn/despawn hysteresis (`90–170/300`, LKP rim, `COOLDOWN` zero spawns / `340 m` despawn, survival across 3+ ticks); Cone FOV + audio + 0.5 s grace + explosion syncer filter; Wave 3 roles, Vehicle Swap Stealth, and `1.75x` hidden boost.
2. **Mandatory Repository Gates (0 errors, 0 warnings):**
   - `python tools/validate_meta.py`
   - `python -m unittest discover -s tests/python`
   - `docker compose --profile test run --rm lua-test sh -c "find resources tests -name '*.lua' -print0 | xargs -0 -n1 luac5.1 -p && luacheck --std lua51 resources tests && lua5.1 tests/run_tests.lua"`
3. **Documentation:** update `docs/COMMANDS.md` and `docs/KEYBINDINGS.md` with new phases, `maxVehicles` curve, and `police_radar_cones`.
