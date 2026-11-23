# Police Pursuit Feel Implementation Plan

> **For agentic workers:** REQUIRED WORKFLOW: Use the repository Gauntlet Loop via Orca. Work task-by-task with explicit file ownership, TDD, and read-only independent review. Do not commit pre-existing local changes.

**Goal:** Make the police pursuit HUD, perception, evasion reinforcements, and Rhino cannon behave more clearly and reliably in MTA:SA.

**Architecture:** Keep police policy in shared/pure logic, server wiring and spawn decisions in `s_main.lua`, and visual/control behavior in the client Syncer. Add tests in the existing police Lua suite and update the command reference. Preserve native wanted stars and all unrelated local edits.

**Tech Stack:** Lua 5.1.5, MTA:SA 1.6, existing MTA mock harness, Python meta validator, Lua 5.1 parser, luacheck, Docker test profile.

---

## Baseline and ownership

The checkout already has user-owned uncommitted changes in `gtasa_police`, other resources, and tests. Before the worker starts, capture `git status --short` and the complete existing diff for the files below. The worker may edit only the owned files in the task spec. Do not reset files, stage broad paths, or commit the working tree while its baseline edits remain mixed with task edits. Review the final diff against the saved baseline.

## Task 1: Phase-aware police perception and reinforcements

**Files:**
- Modify: `resources/[gtasa-world]/gtasa_police/shared/g_police_data.lua`
- Modify: `resources/[gtasa-world]/gtasa_police/server/s_main.lua`
- Modify: `resources/[gtasa-world]/gtasa_police/server/s_police_logic.lua` only if a pure policy helper is needed
- Test: `tests/gtasa_police/test_police.lua`
- Modify: `docs/COMMANDS.md`

- [x] **Step 1: Add focused failing tests**

Cover a dedicated 70 m police perception radius without changing `MAX_LOS_DISTANCE`; the transition from search to evading only after more than 2 seconds without fresh LOS; normal 80–160 m spawn selection and the full star-profile vehicle cap while searching/visible; evasion spawns using the 180–300 m ring and at least 180 m from every player; the evasion spawn ceiling `max(1, floor(profile.maxVehicles / 2))` on total active units, with no despawn when an existing cluster is already above that ceiling; and a visible target retaining normal reinforcements when another target in the cluster is evading.

- [x] **Step 2: Run the police suite and confirm the new cases fail**

Run: `lua5.1 tests/gtasa_police/test_police.lua`
Expected: the new tests fail for missing perception/evasion policy while existing tests continue to load.

- [x] **Step 3: Implement the smallest policy and server wiring**

Add constants for perception and evasion spawn range. Keep `MAX_LOS_DISTANCE` at 120 m for unrelated validation. Apply the perception radius in server police LOS acceptance and fresh-LOS checks. Resolve the target's validated chase/search/evading state before selecting spawn radius and unit budget. For evasion-only clusters, pass 180 m as the player-distance minimum, use the 180–300 m candidate ring, and cap future spawning at half the star-profile maximum rounded down with a floor of one total active unit; if existing units already exceed that ceiling, leave them in place and spawn none. Preserve normal handling for visible targets. Update `docs/COMMANDS.md` to describe the two-second transition and phase-aware reinforcement behavior. Leave the client-side LOS clamp to Task 2 because it shares `c_police_sync.lua` with the HUD and Rhino changes.

- [x] **Step 4: Re-run the focused police suite**

Run: `lua5.1 tests/gtasa_police/test_police.lua`
Expected: all police tests pass, including the new boundary, cluster, and preservation cases.

## Task 2: HUD anchoring and Rhino shot reliability

**Files:**
- Modify: `resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua`
- Modify: `resources/[gtasa-world]/gtasa_police/server/s_main.lua` only if the verified fallback needs server-side projectile/impact validation
- Test: `tests/gtasa_police/test_police.lua`
- Modify: `tests/harness/mta_mock.lua` only if a new MTA API mock is needed

- [x] **Step 1: Add focused failing tests**

Extend the current evade HUD test to record draw rectangle/text coordinates and assert the banner's right edge aligns to the configured wanted-star anchor, the scaled vertical gap is 6 px at 1280×720, and the layout scales at another resolution without hiding/replacing native stars. Add client and server cases proving targets beyond 70 m are not current LOS. Keep Rhino tests explicit about eligibility/control acceptance; do not assert visible projectile output unless an API-supported, synchronized path is implemented.

- [x] **Step 2: Run the focused police suite and confirm new cases fail**

Run: `lua5.1 tests/gtasa_police/test_police.lua`
Expected: the new HUD-coordinate and Rhino-shot outcome assertions fail before implementation.

- [x] **Step 3: Implement HUD placement, LOS clamp, and Rhino diagnosis**

Draw only the existing status banner beneath the configured native wanted-star anchor using a 1280×720 reference scale and 6 px vertical gap. Preserve existing text, colors, state, and expiration. Apply the shared 70 m perception radius to the client Syncer's raycast result before using it as current sight. Instrument the Rhino gates and `vehicle_fire` result. If no supported synchronized NPC projectile path can be confirmed, leave projectile/damage unimplemented and record that criterion as pending; do not fake a hit or claim the accepted control call emitted a shell.

- [x] **Step 4: Re-run the focused police suite**

Run: `lua5.1 tests/gtasa_police/test_police.lua`
Expected: all police tests pass, including the HUD geometry and Rhino firing cases.

## Coordinator verification (one full gate after both tasks)

- [x] Inspect `git status --short`, compare the task diff against the pre-dispatch baseline, and confirm no unrelated modified files were changed by the workers.
- [x] Run `git diff --check`; expected: no whitespace errors.
- [x] Run `python tools/validate_meta.py`; expected: 0 errors and 0 warnings.
- [x] Run `python -m unittest discover -s tests/python`; expected: all tests pass.
- [x] Run `docker compose --profile test run --rm lua-test sh -c "find resources tests -name '*.lua' -print0 | xargs -0 -n1 luac5.1 -p && luacheck --std lua51 resources tests && lua5.1 tests/run_tests.lua"`; expected: syntax, lint, and Lua suite all pass with zero warnings.
- [x] Have an independent read-only Critic review the spec, actual task diff, and real gate output. Correct its timing finding through a new test/fix round and repeat focused/full validation.
- [x] Do not commit mixed pre-existing and task code changes; keep the implementation in the worktree and stage documentation only when recording plan/spec updates.

## Execution record (2026-11-23)

- Task 1 completed: 70 m server perception, 180–300 m evasion ring, 180 m minimum from every player, and half-cap evasion spawning. Focused police tests passed.
- Task 2 HUD and client LOS work completed: the existing banner is placed at the 6 px reference gap and scales with height; local Syncer LOS is clamped to 70 m. Focused police suite passed (51 tests).
- Independent review found that a cached positive LOS report could postpone evasion to nearly 4 seconds if reports stopped abruptly. Added a regression test, preserved the report's actual timestamp, and fixed the transition to occur only after more than 2 seconds from the last positive report.
- Rhino remains an open acceptance item. Diagnostics identify the gate and whether `vehicle_fire` was accepted, but no synchronized NPC shell or target effect was proven. See the spec execution record; do not report the Rhino criterion as complete.
- Final gates after the timing fix: `validate_meta.py` passed (0 errors), Python passed (33 tests), `luac5.1` passed, luacheck passed (0 warnings / 0 errors across 49 files), and the Lua suite passed (270 / 270). `git diff --check` was clean.
- Changes were implemented by two verified local Codex workers after Orca startup timed out before dispatch; a separate read-only worker review completed and its timing finding was fixed. Existing unrelated and baseline edits remain in the worktree.
