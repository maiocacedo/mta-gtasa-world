# Sandbox ModMenu, Clothing Stores & AI/Pay 'n' Spray Fixes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix pedestrian walking jitter, traffic obstacle avoidance, and closed Pay 'n' Spray garage doors; add CJ clothing stores with SQLite persistence and extra Ammu-Nations; and build a full 5-tab Freeroam Sandbox ModMenu (`gtasa_freeroam`, `F1`) open to all players.

**Architecture:** Apply focused fixes to `gtasa_peds`, `gtasa_traffic`, `gtasa_police`, `gtasa_world`, and `gtasa_core` (backward-compatible SQLite `clothes_json` migration), then add a decoupled 7th resource `resources/[gtasa-world]/gtasa_freeroam/` communicating exclusively through exported functions and server-validated remote events.

**Tech Stack:** Lua 5.1.5 (`<oop>false</oop>`, `cache="false"`), MTA:SA 1.6.0 CEGUI + DX HUD, SQLite, Luacheck 1.2.0, custom Lua 5.1 unit test harness (`tests/run_tests.lua`), Docker `mtasa-docker`.

---

## File Structure

- **Modify:** `tests/harness/mta_mock.lua` — add mocks for `setPedCameraRotation`, `getPedCameraRotation`, `setGarageOpen`, `isGarageOpen`, `addPedClothes`, `removePedClothes`, `getPedClothes`, `getClothesByTypeIndex`, `givePedJetPack`, `removePedJetPack`, `doesPedHaveJetPack`, `addVehicleUpgrade`, `setGravity`, `getGravity`, `setGameSpeed`, `getGameSpeed`, `isVehicleDamageProof`, and `ALTER TABLE` SQLite mock support.
- **Modify:** `resources/[gtasa-world]/gtasa_peds/shared/g_peds_data.lua`, `resources/[gtasa-world]/gtasa_peds/client/c_peds_sync.lua`, `resources/[gtasa-world]/gtasa_traffic/shared/g_traffic_data.lua`, `resources/[gtasa-world]/gtasa_traffic/client/c_traffic_sync.lua`, `resources/[gtasa-world]/gtasa_police/shared/g_police_data.lua`, `resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua` — smooth ped locomotion (`setPedCameraRotation`) and 3-ray traffic obstacle avoidance + unstuck reverse maneuver.
- **Modify:** `resources/[gtasa-world]/gtasa_core/server/s_profile_logic.lua`, `resources/[gtasa-world]/gtasa_core/server/s_main.lua` — `clothes_json` SQLite column, safe migration, CJ clothes save/restore.
- **Modify:** `resources/[gtasa-world]/gtasa_world/shared/g_world_data.lua`, `resources/[gtasa-world]/gtasa_world/server/s_world_logic.lua`, `resources/[gtasa-world]/gtasa_world/server/s_main.lua`, `resources/[gtasa-world]/gtasa_world/client/c_world_ui.lua` — open Pay 'n' Spray garages (`setGarageOpen`), 15 Clothing Store locations (6 chains), CJ clothes validation & UI, 6 extra Ammu-Nations.
- **Create:** `resources/[gtasa-world]/gtasa_freeroam/meta.xml`, `shared/g_freeroam_data.lua`, `server/s_freeroam_logic.lua`, `server/s_main.lua`, `client/c_freeroam_ui.lua` — 5-tab Freeroam Sandbox ModMenu (`F1` / `/menu`).
- **Modify:** `config/mtaserver.conf`, `docs/COMMANDS.md`, `README.md`.
- **Create / Update Tests:** `tests/gtasa_peds/test_peds.lua`, `tests/gtasa_traffic/test_traffic.lua`, `tests/gtasa_core/test_core.lua`, `tests/gtasa_world/test_world.lua`, `tests/gtasa_freeroam/test_freeroam.lua`.

---

### Task 1: Extend MTA Mock Harness for New Native APIs

**Files:**
- Modify: `tests/harness/mta_mock.lua`
- Test: `tests/harness/test_harness_spec.lua`

- [ ] **Step 1: Add new API mocks to `tests/harness/mta_mock.lua`**
  - Add `ped.cameraRotation`, `ped.clothes = {}`, `ped.jetpack = false`, `veh.upgrades = {}`, `state.openGarages = {}`, `state.gravity = 0.008`, `state.gameSpeed = 1.0`.
  - Implement:
    - `setPedCameraRotation(ped, rot)` / `getPedCameraRotation(ped)`
    - `setGarageOpen(garageId, open)` / `isGarageOpen(garageId)`
    - `getClothesByTypeIndex(clothesType, index)` (deterministic mock returning `"tex_" .. clothesType .. "_" .. index`, `"mod_" .. clothesType .. "_" .. index` for valid ranges)
    - `addPedClothes(ped, tex, mod, clothesType)` / `removePedClothes(ped, clothesType)` / `getPedClothes(ped, clothesType)`
    - `givePedJetPack(ped)` / `removePedJetPack(ped)` / `doesPedHaveJetPack(ped)`
    - `addVehicleUpgrade(veh, upgradeId)` / `isVehicleDamageProof(veh)`
    - `setGravity(val)` / `getGravity()` / `setGameSpeed(val)` / `getGameSpeed()`
    - Support `ALTER TABLE ... ADD COLUMN ...` and `PRAGMA table_info(...)` in mock SQLite `dbExec`/`dbQuery`.
- [ ] **Step 2: Run existing harness tests to confirm green baseline**
  - Run: `docker compose --profile test run --rm lua-test sh -c "lua5.1 tests/run_tests.lua tests/harness/test_harness_spec.lua"`

---

### Task 2: Fix Ped Walking Spin (`setPedCameraRotation`) Across `gtasa_peds`, `gtasa_traffic`, `gtasa_police`

**Files:**
- Modify: `resources/[gtasa-world]/gtasa_peds/shared/g_peds_data.lua`
- Modify: `resources/[gtasa-world]/gtasa_peds/client/c_peds_sync.lua`
- Modify: `resources/[gtasa-world]/gtasa_traffic/shared/g_traffic_data.lua`
- Modify: `resources/[gtasa-world]/gtasa_traffic/client/c_traffic_sync.lua`
- Modify: `resources/[gtasa-world]/gtasa_police/shared/g_police_data.lua`
- Modify: `resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua`
- Test: `tests/gtasa_peds/test_peds.lua`

- [ ] **Step 1: Add `computePedCameraRotation(dx, dy)` to `g_peds_data.lua`, `g_traffic_data.lua`, `g_police_data.lua`**
  - Returns `(360 - computeHeadingMTA(dx, dy)) % 360` (so North=0, East=90, South=180, West=270).
- [ ] **Step 2: Update `c_peds_sync.lua`, `c_traffic_sync.lua`, `c_police_sync.lua`**
  - Add helper `steerPedHeading(ped, st, dx, dy, isMoving)`:
    - Computes `heading = computeHeadingMTA(dx, dy)` and `camRot = (360 - heading) % 360`.
    - When `isMoving` and `type(setPedCameraRotation) == "function"`: sets `setPedCameraRotation(ped, camRot)` and ONLY calls `setElementRotation(ped, 0, 0, heading)` on initial orientation (`not st.rotInitialized`).
    - When stationary (e.g. punching/aiming in place) or fallback: sets both `setPedCameraRotation` (if available) and `setElementRotation(ped, 0, 0, heading)`.
- [ ] **Step 3: Add unit tests in `tests/gtasa_peds/test_peds.lua` verifying `computePedCameraRotation` and smooth walking control**
- [ ] **Step 4: Run tests and commit**

---

### Task 3: Traffic Multi-Ray Obstacle Avoidance & Unstuck Reverse (`gtasa_traffic`)

**Files:**
- Modify: `resources/[gtasa-world]/gtasa_traffic/shared/g_traffic_data.lua`
- Modify: `resources/[gtasa-world]/gtasa_traffic/client/c_traffic_sync.lua`
- Test: `tests/gtasa_traffic/test_traffic.lua`

- [ ] **Step 1: Add pure `GtasaTrafficData.computeObstacleAvoidance(...)` in `g_traffic_data.lua`**
  - Handles: active reverse recovery, center-only swerve left/right, side-feeler gentle nudge, all-blocked brake + handbrake, and stuck threshold (`2200ms` blocked / `3000ms` low speed) triggering `1200ms` reverse-and-turn.
- [ ] **Step 2: Upgrade `detectObstacleAhead` in `c_traffic_sync.lua` to `detectObstacles3Ray`**
  - Casts center (`14m`), left (`+24°`, `12.5m`), and right (`-24°`, `12.5m`) rays using `processLineOfSight` with `checkBuildings=false, checkVehicles=true, checkPeds=true, checkObjects=true`.
  - Feeds results + stuck timer state into `GtasaTrafficData.computeObstacleAvoidance` and applies resulting steer, throttle, brake, and handbrake controls.
- [ ] **Step 3: Add unit tests in `tests/gtasa_traffic/test_traffic.lua`**
  - Test swerve left when right+center blocked, swerve right when left+center blocked, brake when all 3 blocked, unstuck reverse maneuver activation after 2200ms stuck, and normal resume after maneuver completes.
- [ ] **Step 4: Run tests and commit**

---

### Task 4: CJ Clothes SQLite Persistence in `gtasa_core`

**Files:**
- Modify: `resources/[gtasa-world]/gtasa_core/server/s_profile_logic.lua`
- Modify: `resources/[gtasa-world]/gtasa_core/server/s_main.lua`
- Test: `tests/gtasa_core/test_core.lua`

- [ ] **Step 1: Update `s_profile_logic.lua`**
  - Add `clothes_json` column to `COLUMNS`, `CREATE_TABLE_SQL`, `UPSERT_PLAYER_SQL` (18 columns), `DEFAULT_PROFILE` (`clothes = {}, clothes_json = "{}"`).
  - Add pure `encodeClothesJson(clothesMap)` and `decodeClothesJson(jsonStr)` (safe strict Lua 5.1 JSON handling for `{ "0": { "tex": "...", "mod": "..." } }`).
  - Update `buildSaveParams` (18 params) and `rowToProfile`.
- [ ] **Step 2: Update `s_main.lua`**
  - In `initDatabase()`: run safe migration checking `PRAGMA table_info(players)` and executing `ALTER TABLE players ADD COLUMN clothes_json TEXT DEFAULT '{}'` if missing.
  - Add `collectPlayerClothes(player)` (reads slots `0..17` via `getPedClothes` when skin == 0) and `applyProfileClothes(player, profile)` (applies saved slots via `addPedClothes` when skin == 0).
  - Preserve `profile.clothes` when player switches to a non-CJ skin so switching back to skin 0 retains saved outfit.
  - Update `unpack(params, 1, 18)` in `savePlayerProfile`.
- [ ] **Step 3: Add unit tests in `tests/gtasa_core/test_core.lua` and run suite**

---

### Task 5: Open Pay 'n' Spray Garages, Add Clothing Stores (CJ Only) & Extra Ammu-Nations (`gtasa_world`)

**Files:**
- Modify: `resources/[gtasa-world]/gtasa_world/shared/g_world_data.lua`
- Modify: `resources/[gtasa-world]/gtasa_world/server/s_world_logic.lua`
- Modify: `resources/[gtasa-world]/gtasa_world/server/s_main.lua`
- Modify: `resources/[gtasa-world]/gtasa_world/client/c_world_ui.lua`
- Test: `tests/gtasa_world/test_world.lua`

- [ ] **Step 1: Update `g_world_data.lua`**
  - Add `garageId` to all `PAY_N_SPRAYS` entries (8, 11, 12, 19, 36, 40, 41) + El Quebrados location.
  - Add 6 extra Ammu-Nations (Willowfield LS, Blueberry, Palomino Creek, Fort Carson, Angel Pine, Old Venturas Strip LV).
  - Add 15 Clothing Store entries across LS/SF/LV (`category = "clothes"`, shared `dimension = 0`): Binco (int 15), Sub Urban (int 1), ProLaps (int 3), ZIP (int 18), Victim (int 5), Didier Sachs (int 14).
  - Add `CJ_CLOTHES_CATALOG` (curated GTA:SA items across slots `0, 1, 2, 3, 13, 14, 15, 16, 17` + remove-slot options + "Trocar para CJ (Skin 0)" helper action).
- [ ] **Step 2: Update `s_world_logic.lua` and `s_main.lua`**
  - Add `validateClothesPurchase(itemId, playerSkin, playerInt, px, py, pz, store)` enforcing `playerSkin == 0`.
  - In `initWorld()`: call `setGarageOpen(pns.garageId, true)` for every Pay 'n' Spray (plus Michelle's `24`); increase Pay 'n' Spray marker size to `4.0`; use blip icon `45` (T-shirt) for `category == "clothes"`.
  - Add remote events `gtasa:world:buyClothes` and `gtasa:world:switchToCJ` with strict `client` validation, applying `getClothesByTypeIndex` + `addPedClothes` / `removePedClothes` and calling `coreSaveProfile(player)`.
- [ ] **Step 3: Update `c_world_ui.lua`**
  - Support `category == "clothes"` in the store menu (including quick action to switch to CJ skin `0` if not CJ, scrollable/paged list with arrows + Enter + Backspace).
- [ ] **Step 4: Add unit tests in `tests/gtasa_world/test_world.lua` and run suite**

---

### Task 6: Build New Resource `gtasa_freeroam` — 5-Tab Sandbox ModMenu (`F1`)

**Files:**
- Create: `resources/[gtasa-world]/gtasa_freeroam/meta.xml`
- Create: `resources/[gtasa-world]/gtasa_freeroam/shared/g_freeroam_data.lua`
- Create: `resources/[gtasa-world]/gtasa_freeroam/server/s_freeroam_logic.lua`
- Create: `resources/[gtasa-world]/gtasa_freeroam/server/s_main.lua`
- Create: `resources/[gtasa-world]/gtasa_freeroam/client/c_freeroam_ui.lua`
- Modify: `config/mtaserver.conf`
- Create: `tests/gtasa_freeroam/test_freeroam.lua`

- [ ] **Step 1: Create `meta.xml` and `shared/g_freeroam_data.lua`**
  - Strict Lua 5.1.5, `<oop>false</oop>`, `cache="false"` on shared/client scripts.
  - Curated Vehicles (~95 across 9 categories), Skins (~50 iconic + full valid range), Weapons + Full Pack, CJ Clothes catalog, Teleport presets (~22 locations), Weather/Time/Chaos presets.
- [ ] **Step 2: Create `server/s_freeroam_logic.lua`**
  - Pure validators (`validateVehicleModel`, `validateSkinId`, `validateWeaponId`, `validateWantedStars`, `validateWeatherId`, `validateTime`, `validateGravity`, `validateGameSpeed`, `validateTeleport`, `validateMoneyDelta`, `validateClothesAction`, `validateConfigChange`) and per-player FIFO spawned-vehicle queue (`MAX_VEHICLES_PER_PLAYER = 3`).
- [ ] **Step 3: Create `server/s_main.lua`**
  - All remote events open to every connected player (friends coop sandbox), protected by `validateRemoteClient()` + `250ms` rate-limit + FIFO vehicle cap + cleanup on `onPlayerQuit`/`onResourceStop`.
  - Full handlers for all 5 tabs: Vehicles, Player (incl. CJ clothes & Jetpack), Teleport (preset, map click, warp to friend), World & Police (`gtasa_police:setWantedLevel`, `gtasa_core:setConfig`, live status snapshot), Chaos (gravity, game speed, godmode, indestructible car).
- [ ] **Step 4: Create `client/c_freeroam_ui.lua` and copy `img/map.png`**
  - `F1` and `/menu` toggle CEGUI window with 5 clean tabs, live search filters, CJ clothes picker, online player list refresh, server status panel.
  - **`M` key** (and button in Teleport tab) toggles the Interactive San Andreas Map overlay using `img/map.png` (`<file src="img/map.png" />` in `meta.xml`), showing live player positions, POIs, and click-to-teleport (resolving ground Z cleanly via `getGroundPosition` and carrying the player's vehicle). Also ensures native `F11` radar control is enabled on start and shows a small HUD hint `[F1] Menu  |  [M] Mapa`.
  - Enforces client-side godmode (`onClientPlayerDamage` cancel when `getElementData(localPlayer, "gtasa:godmode") == true`).
- [ ] **Step 5: Register `gtasa_freeroam` in `config/mtaserver.conf` and write `tests/gtasa_freeroam/test_freeroam.lua`**
- [ ] **Step 6: Run full test suite & commit**

---

### Task 7: Documentation, Full Verification Gate & Live Docker Server Restart

**Files:**
- Modify: `docs/COMMANDS.md`
- Modify: `README.md`

- [ ] **Step 1: Update `docs/COMMANDS.md` and `README.md`**
  - Document `F1` / `/menu` ModMenu Sandbox, Clothing Stores (CJ skin 0), extra Ammu-Nations, and Pay 'n' Spray fixes.
- [ ] **Step 2: Run ALL verification gates**
  - `python tools/validate_meta.py`
  - `python -m unittest discover -s tests/python`
  - `docker compose --profile test run --rm lua-test sh -c "find resources tests -name '*.lua' -print0 | xargs -0 -n1 luac5.1 -p && luacheck --std lua51 resources tests && lua5.1 tests/run_tests.lua"`
- [ ] **Step 3: Restart `mta-gtasa-world` Docker container and verify `Resources: 7 loaded, 0 failed` with zero warnings/errors in `server.log`**
- [ ] **Step 4: Commit final docs and verify clean `git status`**
