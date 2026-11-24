# Police AI & Navigation Overhaul — Implementation Plan (Waves 1–3)

> **For agentic workers:** REQUIRED WORKFLOW: Gauntlet Loop via Orca (`gauntlet-orca`). Strict TDD (Red → Green), explicit file ownership, Level 1 deterministic gates run once by Coordinator, isolated read-only Level 2 Critic (**Claude** only, max 2 rounds per task), selective commits per task.
> **Model allocation (`AGENTS.md` §5):** **Hydrogen** for focused/predictable tasks; **Neon** for complex cross-module/FSM/client-sync tasks; **Claude** strictly read-only Critic/Reviewer/Advisor.

**Spec:** [2026-11-24-police-ai-and-nav-overhaul-design.md](file:///C:/Projetos/MTAresources/docs/superpowers/specs/2026-11-24-police-ai-and-nav-overhaul-design.md)
**ADRs:** [0001](file:///C:/Projetos/MTAresources/docs/adr/0001-police-only-context-steering-and-syncer-lod.md), [0002](file:///C:/Projetos/MTAresources/docs/adr/0002-gta4-lkp-search-zone-and-full-cooldown-clearance.md), [0003](file:///C:/Projetos/MTAresources/docs/adr/0003-dx-radar-overlay-for-search-zone-and-vision-cones.md)
**Glossary:** [GLOSSARY.md](file:///C:/Projetos/MTAresources/GLOSSARY.md)

---

## Pre-Requisite (Step 0 — Before Wave 1)

- Finish Level 3 fixes & Level 2 Critic approval on B1 (Superman), B2 (First-Person), and B3 (Police HUD).
- Create clean baseline commits separating: (a) HEAD test fixes (`tests/gtasa_peds`, `tests/gtasa_traffic`, `tests/integration`), (b) B1+B2+B3 user fixes, (c) docs/ADRs/glossary/spec/plan.

---

## Wave 1 — Smart Driving, Partial Path A\* & Driveable LOS

### Task W1-1: Partial Path A\* + `findPathCoords` Export (`gtasa_nav`) — **Hydrogen**
- **Ownership:** `resources/[gtasa-world]/gtasa_nav/server/s_nav_logic.lua`, `resources/[gtasa-world]/gtasa_nav/server/s_main.lua`, `resources/[gtasa-world]/gtasa_nav/meta.xml`, `tests/gtasa_nav/test_nav.lua`.
- **Changes:**
  - Track `bestPartialId` (lowest `h(node, goal)`) in `GtasaNavLogic.findPath`; when `expansions > stepLimit` or search exhausts before reaching `goalId`, return partial path to `bestPartialId` (unless no progress from `startId`).
  - Export `findPathCoords(nodeType, startId, goalId, maxSteps, allowWrongWay)` returning `{ { id, x, y, z }, ... }` in one call.
- **Focused verification:** `lua5.1 tests/gtasa_nav/test_nav.lua` + `luacheck` + `validate_meta.py`.

### Task W1-2: Pure Context Steering, Pure Pursuit & K-Turn FSM (`gtasa_police/shared`) — **Neon**
- **Ownership:** `resources/[gtasa-world]/gtasa_police/shared/g_police_data.lua`, `tests/gtasa_police/test_police_steering.lua` (NEW).
- **Changes:**
  - Add constants (`INTERCEPT_MAX_STEPS = 200`, 7-ray angles, adaptive ray lengths, danger bleed `0.45`, K-Turn thresholds, on-foot braking/dismount distances).
  - Add pure functions: `computeContextSteering`, `computePurePursuitLookahead`, `computeCornerSpeedCap`, `stepUnstuckFsm`, `isOnFootRammingAllowed(vehModel)`.
- **Focused verification:** `lua5.1 tests/gtasa_police/test_police_steering.lua` + `luacheck`.

### Task W1-3: Client Syncer Integration (Context Steering + K-Turn + Driveable LOS + On-Foot Non-Ramming) & Server Amortized A\* — **Neon**
- **Ownership:** `resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua`, `resources/[gtasa-world]/gtasa_police/server/s_main.lua` (waypoint refresh/amortization only), `tests/gtasa_police/test_police.lua`.
- **Changes:**
  - Wire 7-ray Context Steering with Dynamic LOD (3 rays distant/clear straight, 7 rays `< 90 m` or obstructed), Pure Pursuit + string pulling, Driveable LOS (2 bumper rays + `ΔZ <= 4.5 m`), and K-Turn FSM (rear ray only in `REVERSE_COMMIT`, full state preserved across `policeSyncState`).
  - Enforce on-foot non-ramming for normal cruisers (`model ~= 432`: ped target in Danger Map, no `isRammingClose`, brake from `35 m` into `14–22 m` dismount stop); Rhino (`432`) retains direct ramming.
  - Use `exports.gtasa_nav:findPathCoords` with max `3` A\* refreshes per `500 ms` tick and replan signal on repeated unstuck failures; fix `unit.intercept or unit.stars < 3` tautology and remove dead `enter_exit` ped calls.
- **Focused verification:** `lua5.1 tests/gtasa_police/test_police.lua` + `luacheck`.

**Wave 1 Gate:** Full Level 1 (meta + Python + luac5.1 + luacheck + full Lua suite) + Level 2 **Claude** Critic + selective commit.

---

## Wave 2 — GTA IV Search Mode, Vision Cones, Fair Spawns & Tactical Minimap

### Task W2-1: Config Key `police_radar_cones` (`gtasa_core` + `gtasa_freeroam`) — **Hydrogen**
- **Ownership:** `resources/[gtasa-world]/gtasa_core/shared/g_config_schema.lua`, `resources/[gtasa-world]/gtasa_freeroam/shared/g_freeroam_data.lua`, `resources/[gtasa-world]/gtasa_freeroam/client/c_freeroam_ui.lua`, `tests/gtasa_core/test_core.lua`.
- **Changes:** Add boolean `police_radar_cones` (default `true`) to config schema, allowed freeroam config keys, and ModMenu `Caos / Extras` toggle.
- **Focused verification:** `lua5.1 tests/gtasa_core/test_core.lua` + `luacheck`.

### Task W2-2: Per-Player 3-Phase Pursuit FSM, LKP Extrapolation, Distributed Sweep & Spawn/Despawn Hysteresis — **Neon**
- **Ownership:** `resources/[gtasa-world]/gtasa_police/shared/g_police_data.lua`, `resources/[gtasa-world]/gtasa_police/server/s_police_logic.lua`, `resources/[gtasa-world]/gtasa_police/server/s_main.lua`, `tests/gtasa_police/test_police.lua`, `tests/integration/test_open_world_e2e.lua`.
- **Changes:**
  - Official `maxVehicles` curve `2/3/4/5/6/7`.
  - Pure 3-phase FSM (`ACTIVE_PURSUIT` / `SEARCH` / `COOLDOWN` / `ESCAPED`) with `10 s` initial/escalation arrival grace, LKP + LKV extrapolation (`max 45 m`), star-scaled Search Zone radii (`140/170/210/260 m`), Search timeout (`25–45 s`), full star clearance (`20–70 s`), and LKP refresh on new crime.
  - Distributed Search Zone node selection (`nodeLastSearchedAt`, `> 40 m` unit spacing).
  - Spawn/Despawn hysteresis: `ACTIVE_PURSUIT` `90–170 m` / despawn `300 m`; `SEARCH` rim of LKP (`>= 110 m` from players, cap `max(2, ceil(maxVehicles * 0.6))`); `COOLDOWN` zero spawns / despawn `340 m`.
  - Fix `requestEvadeStatus` read-only resync (R1-09) and explosion throttle/syncer validation (R3 `POL-EXPL-1/2`).
- **Focused verification:** `lua5.1 tests/gtasa_police/test_police.lua` + `lua5.1 tests/integration/test_open_world_e2e.lua`.

### Task W2-3: Vision Cones + Audio + Grace Timer (`c_police_sync.lua`) & Tactical Radar Module (`c_police_radar.lua` + `c_map_gps.lua`) — **Neon**
- **Ownership:** `resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua`, `resources/[gtasa-world]/gtasa_police/client/c_police_radar.lua` (NEW), `resources/[gtasa-world]/gtasa_police/meta.xml`, `resources/[gtasa-world]/gtasa_freeroam/client/c_map_gps.lua`, `tests/gtasa_police/test_police_radar.lua` (NEW), `tests/gtasa_police/test_police.lua`.
- **Changes:**
  - Cone vision (`±60°`, `75 m` normal / `40 m` stealth), 360° audio (`16 m` / `35 m`), `0.5 s` awareness grace (`> 25 m`), client explosion filter (`POL-EXPL-1/2`).
  - Client-side flashing police blips (`<= 250 m`) + DX circular Search Zone and toggleable FOV cones anchored on `getPlayerHudComponentProperty("radar", ...)` (with `640×448` fallback) and mirrored on `M` map (`c_map_gps.lua`).
  - Update `renderEvadeHud` banner labels for `ACTIVE_PURSUIT` / `SEARCH` / `COOLDOWN` / `ESCAPED` preserving B3 star-anchored geometry.
- **Focused verification:** `lua5.1 tests/gtasa_police/test_police_radar.lua` + `lua5.1 tests/gtasa_police/test_police.lua` + `validate_meta.py`.

**Wave 2 Gate:** Full Level 1 + Level 2 **Claude** Critic + selective commit.

---

## Wave 3 — Squad Coordination, Vehicle Swap Stealth & Hidden Cooldown Boost

### Task W3-1: Tactical Roles (`PURSUER` / `INTERCEPTOR` / `SEARCHER`), Vehicle Swap Stealth & Hidden Cooldown `1.75x` — **Neon**
- **Ownership:** `resources/[gtasa-world]/gtasa_police/shared/g_police_data.lua`, `resources/[gtasa-world]/gtasa_police/server/s_police_logic.lua`, `resources/[gtasa-world]/gtasa_police/server/s_main.lua`, `resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua`, `tests/gtasa_police/test_police.lua`.
- **Changes:**
  - `assignPoliceSquadRoles`: closest `1–2` cruisers + Rhino → `PURSUER`; next `1–2` → `INTERCEPTOR` (A\* to projected node `playerPos + vel * 5s`); `SEARCH`/`COOLDOWN` → `SEARCHER`.
  - Vehicle Swap Stealth on `onPlayerVehicleEnter` out of LOS (halves frontal cone `75 m → 40 m` until recognized `<= 25 m` or new crime; one-time player notice).
  - Hidden Cooldown Boost: `< 10 km/h` outside LOS and outside cones for `> 4 s` runs cooldown at `1.75x` and shows `(ESCONDIDO)` in banner.
- **Focused verification:** `lua5.1 tests/gtasa_police/test_police.lua`.

### Task W3-2: Documentation Sync & Final Multi-Lens Verification — **Hydrogen** (docs) + **Claude** (final Critic)
- **Ownership:** `docs/COMMANDS.md`, `docs/KEYBINDINGS.md`.
- **Changes:** Document 3-phase GTA IV pursuit, `maxVehicles` curve `2/3/4/5/6/7`, `police_radar_cones`, Vehicle Swap Stealth, hidden cooldown boost, and on-foot non-ramming rule.
- **Wave 3 Gate:** Full Level 1 + Level 2 **Claude** Critic + selective commit + live Docker `server.log` check (`7 loaded, 0 failed`).
