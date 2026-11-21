# GTA:SA Open World Coop — Playtest v2 Waves Implementation Plan (v2 — Hardened pela Revisão em 3 Lentes)

> **For agentic workers:** Execute task-by-task via **`gauntlet-orca`** (Builder Worker Antigravity com TDD focado → Portão Nível 1 no Coordenador → Crítico isolado somente leitura em Claude Code, **limitado a no máximo 2 rodadas por tarefa** → Commit seletivo). Ao final de todas as waves, encerrar com **revisão final em várias lentes** + restart live no Docker (`mta-gtasa-world`).

**Goal:** Implementar todas as correções, melhorias de IA, expansões do ModMenu Sandbox, QoL e 3 estruturas de Stunt/Megarampa em `.map` nativo levantadas no [handoff do Playtest v2](file:///C:/Projetos/MTAresources/docs/superpowers/handoff/2026-11-21-playtest-v2-handoff.md) e no pedido de estruturas `.map`, mantendo a proposta central de **"um mundo aberto de GTA:SA coop para dar uma zoada"**.

**Architecture:** Evolução incremental nos 7 resources existentes (`gtasa_core`, `gtasa_nav`, `gtasa_world`, `gtasa_traffic`, `gtasa_peds`, `gtasa_police`, `gtasa_freeroam`) e em `tools/` (`extract_nodes.py`, `validate_meta.py`), mantendo separação estrita (`g_*_data.lua` / `s_*_logic.lua` / `s_main.lua` / módulos `c_*.lua` focados). Em `gtasa_freeroam`, o cliente é modularizado em 6 arquivos (`c_freeroam_ui`, `c_map_gps`, `c_qol_hud`, `c_superman`, `c_firstperson`, `c_driveby`) coordenados por `GtasaFreeroamClient` (com árbitro único de câmera e locks ref-contados de `toggleControl`). As 3 estruturas de stunt (`<= 80` objetos totais) vivem em `gtasa_world/maps/` (imunes a `restart gtasa_freeroam`).

**Tech Stack:** MTA:SA `>= 1.6.0-9.22279.0`, Strict Lua 5.1.5 (`<oop>false</oop>`, `cache="false"` em `client`/`shared`), SQLite (`dbExec`/`dbQuery`), Python 3 (`tools/extract_nodes.py`, `tools/validate_meta.py`), Docker (`mta-gtasa-world` + profile `test` `lua-test`).

**Deep Research Base (5 relatórios + Revisão Pré-Implementação em 3 Lentes Claude Code):**
- [Bloco A — Polícia Agressiva, Rhino 6★, Drive-By & Sem Busted](file:///C:/Projetos/MTAresources/docs/superpowers/research/2026-11-21-block-a-police-ai.md)
- [Bloco B — Tráfego, `CNaviNode`, Mão Única, Faixas & Semáforos](file:///C:/Projetos/MTAresources/docs/superpowers/research/2026-11-21-block-b-traffic-pathfinding.md)
- [Blocos C & D — Pedestres Agressivos/Atropelamento/Armados & Assalto SFX](file:///C:/Projetos/MTAresources/docs/superpowers/research/2026-11-21-blocks-cd-peds-world.md)
- [Blocos E & F — ModMenu, Mapa+GPS, Tunagem, Skins, Stats, Superman & QoL](file:///C:/Projetos/MTAresources/docs/superpowers/research/2026-11-21-blocks-ef-freeroam-qol.md)
- [Bloco G — Estruturas `.map` de Stunts & Megarampas + Teleporte](file:///C:/Projetos/MTAresources/docs/superpowers/research/2026-11-21-block-g-stunt-maps.md)

---

## DAG Seguro de Execução (Verificado pela Lente 2 — Zero Conflito de Ownership)

```mermaid
flowchart LR
    T1["Wave 1: T1<br/>Mocks + gtasa_core + validate_meta"] --> T2["Wave 1: T2<br/>gtasa_world (D, G, POIs)"]
    T1 --> T3["Wave 1: T3<br/>gtasa_freeroam (E1, E2, E7, G-TP)"]
    T2 --> T4["Wave 2: T4<br/>extract_nodes + gtasa_nav"]
    T3 --> T4
    T2 --> T6["Wave 2: T6<br/>gtasa_police + E2E #4"]
    T3 --> T6
    T4 --> T5["Wave 2: T5<br/>gtasa_traffic"]
    T6 --> T7["Wave 2: T7<br/>gtasa_peds + E2E #3/#7"]
    T5 --> T8["Wave 3: T8<br/>ModMenu Oficina/Skins/Stats"]
    T7 --> T8
    T8 --> T9["Wave 3: T9<br/>Superman + QoL (HUD/FP/DriveBy)"]
    T9 --> T10["Wave 4: T10<br/>Docs + Revisao 3 Lentes + Live Docker"]
```

**Ordem linear/paralela segura:** `T1` → `(T2 ∥ T3)` → `(T4 → T5) ∥ (T6 → T7)` → `T8` → `T9` → `T10`.

| Wave | Task | Escopo (Blocos) | Ownership Principal de Arquivos | Modelo Builder |
| :---: | :---: | :--- | :--- | :--- |
| **Wave 1** | **T1** | Fundação: Mocks MTA 1.6 completos (`mta_mock.lua`), `gtasa_core` (`armed_ped_chance` + `stats_json` SQLite idempotente) & `validate_meta.py` (validador XML `.map`) | `tests/harness/mta_mock.lua`, `resources/[gtasa-world]/gtasa_core/*`, `tests/gtasa_core/test_core.lua`, `tools/validate_meta.py`, `tests/python/test_validate_meta.py` | `gemini-4-argon-high` |
| **Wave 1** | **T2** | Mundo + Estruturas `.map` (Blocos D, G + Export `getWorldMapPOIs` 52 POIs) com geometria corrigida pelas Lentes 1 & 3 | `resources/[gtasa-world]/gtasa_world/meta.xml`, `maps/*.map` (3 arquivos), `shared/g_world_data.lua`, `server/s_main.lua`, `client/c_world_ui.lua`, `tests/gtasa_world/test_world.lua` | `gemini-4-hydrogen-high` |
| **Wave 1** | **T3** | Freeroam Base: Teleporte com congelamento anti-queda `.map` + `rotZ` + 3 Stunts + round-robin pads, Gravidade (`setPedGravity`), `armed_ped_chance` no painel & Mapa de Localização 52 POIs + GPS Waypoint (Blocos E1, E2, E7, G-TP) | `resources/[gtasa-world]/gtasa_freeroam/meta.xml`, `shared/g_freeroam_data.lua`, `server/s_main.lua`, `client/c_freeroam_ui.lua`, `client/c_map_gps.lua` (novo), `tests/gtasa_freeroam/test_freeroam.lua` | `gemini-4-argon-high` |
| **Wave 2** | **T4** | Pathfinding Real `CNaviNode` + Mão Única + SCC/Contramão x3 para Polícia + Re-extração `nav_graph.dat` (Bloco B Parte 1) | `tools/extract_nodes.py`, `tests/python/test_extract_nodes.py`, `resources/[gtasa-world]/gtasa_nav/server/s_nav_logic.lua`, `tests/gtasa_nav/test_nav.lua`, `nav_graph.dat` (gitignored) | `gemini-4-argon-high` |
| **Wave 2** | **T5** | IA de Tráfego: Faixa Direita, Semáforos (tabela MTA 0..9 verificada), Raycast 3D baixo `+0.35*Up` (`checkBuildings=true`, `normalZ>=0.75` só em `hitElem==nil`), Fila Anti-Calçada, Contorno de Carro Abandonado & `reportStuck` seguro (Bloco B Parte 2) | `resources/[gtasa-world]/gtasa_traffic/shared/g_traffic_data.lua`, `server/s_traffic_logic.lua`, `server/s_main.lua`, `client/c_traffic_sync.lua`, `tests/gtasa_traffic/test_traffic.lua` | `gemini-4-argon-high` |
| **Wave 2** | **T6** | IA de Polícia Agressiva & Balanceada: Sem Busted, Desembarque Server-Side (com normalização `0..360` p/ capotamento e roubo), Ramming/PIT, Drive-By 3★+, Canhão Rhino 6★ (5.5s cooldown + normalização pitch), Spread/Teto de Atiradores, Obstáculos 3D, Fix `reportLOS`/`onElementStopSync` + E2E #4 (Bloco A) | `resources/[gtasa-world]/gtasa_police/*`, `tests/gtasa_police/test_police.lua`, `tests/integration/test_open_world_e2e.lua` (Teste #4) | `gemini-4-argon-high` |
| **Wave 2** | **T7** | IA de Pedestres: `onClientPedDamage` no `resourceRoot` (Soco 80%, Atropelamento `>=20 km/h` + Pânico 25m + `ped_assault`), Subtipo `"armed"` balanceado (`fight_gun` com spread + teto 2 atiradores + legítima defesa sem `kill_civilian`) + E2E #3/#7 (Bloco C) | `resources/[gtasa-world]/gtasa_peds/*`, `tests/gtasa_peds/test_peds.lua`, `tests/integration/test_open_world_e2e.lua` (Testes #3 e #7) | `gemini-4-argon-high` |
| **Wave 3** | **T8** | Expansão ModMenu: Oficina (sub-abas Cores / Peças / Utilidades + `getDriverVehicle` seguro + `getVehicleCompatibleUpgrades`), 311 Skins Categorizadas & 20 Stats + 4 Presets (`stat 24` clamp `[569, 1000]`) + Abas Pad Oficina/Stats (Blocos E3, E4, E5) | `resources/[gtasa-world]/gtasa_freeroam/shared/g_freeroam_data.lua`, `server/s_freeroam_logic.lua`, `server/s_main.lua`, `client/c_freeroam_ui.lua`, `tests/gtasa_freeroam/test_freeroam.lua` | `gemini-4-argon-high` |
| **Wave 3** | **T9** | Voo "Superman" (hover por velocidade sem `setGravity(0)`, `onVehicleStartEnter` cancel, duplo-pulo seguro OFF por padrão) + Árbitro de Câmera + `lockControl` ref-contado + Velocímetro + 1ª Pessoa (`F3`, `special_control_*`, pitch normalizado) + Drive-By Jogador (Blocos E6, F1, F2, F3) | `resources/[gtasa-world]/gtasa_freeroam/meta.xml`, `shared/g_freeroam_data.lua`, `server/s_main.lua`, `client/c_superman.lua`, `client/c_qol_hud.lua`, `client/c_firstperson.lua`, `client/c_driveby.lua`, `client/c_freeroam_ui.lua`, `tests/gtasa_freeroam/test_freeroam.lua` | `gemini-4-argon-high` |
| **Wave 4** | **T10** | Documentação (`docs/COMMANDS.md`), Revisão Final em Várias Lentes, Portões Completos & Restart Live no Docker (`mta-gtasa-world`) | `docs/COMMANDS.md` + validação live `7 loaded, 0 failed`, `0 warnings`, `0 errors` | Coordenador + Críticos |

---

## Portão Nível 1 Padrão (Coordenador — 1x após cada Task)

```powershell
git status --short
git diff --check
python tools/validate_meta.py
python -m unittest discover -s tests/python
docker compose --profile test run --rm lua-test sh -c "find resources tests -name '*.lua' -print0 | xargs -0 -n1 luac5.1 -p && luacheck --std lua51 resources tests && lua5.1 tests/run_tests.lua"
```
**Critério obrigatório:** código de saída `0`, **0 warnings** no `luacheck`, **0 erros** em `luac5.1`, Python e Lua.

---

## Detalhamento das Tasks (Com Todas as Correções das 3 Lentes Incorporadas)

### Wave 1 — Fundação, Quick Wins & Estruturas `.map`

#### Task T1: Fundação — Mocks MTA 1.6 (`mta_mock.lua`), `gtasa_core` (`armed_ped_chance` + `stats_json`) & Validador `.map`
**Arquivos sob Ownership:**
- Modify: `tests/harness/mta_mock.lua`
- Modify: `resources/[gtasa-world]/gtasa_core/shared/g_config_schema.lua`
- Modify: `resources/[gtasa-world]/gtasa_core/meta.xml`
- Modify: `resources/[gtasa-world]/gtasa_core/server/s_profile_logic.lua`
- Modify: `resources/[gtasa-world]/gtasa_core/server/s_main.lua`
- Modify: `tests/gtasa_core/test_core.lua`
- Modify: `tools/validate_meta.py`
- Modify: `tests/python/test_validate_meta.py`

**Especificação Técnica:**
1. **`tests/harness/mta_mock.lua`:**
   - Estender `setPedAnimation(ped, block, anim, time, loop, updatePosition, interruptable, freezeLastFrame)` para gravar todos os flags em `ped.animation`.
   - Adicionar todos os mocks exigidos pelas Waves 1–3 (incluindo os apontados pela Lente 2 [B4]):
     - **Física/Elementos:** `setElementAngularVelocity`, `getElementAngularVelocity`, `setElementFrozen`, `isElementFrozen`, `isVehicleBlown`, `setElementCollisionsEnabled`, `getElementMatrix`, `getPedBonePosition`.
     - **Polícia/Tráfego/IA:** `setVehicleTurretPosition`, `getVehicleTurretPosition`, `setPedDoingGangDriveby`, `isPedDoingGangDriveby`, `isElementSyncer`, `setPedControlState`, `getPedControlState`, `setPedAnalogControlState`, `getPedAnalogControlState`, `setPedAimTarget`, `getVehicleMaxPassengers`, `isLineOfSightClear`, `processLineOfSight` (com hooks `setLineOfSightHandler` / `setProcessLineOfSightHandler`), `getTrafficLightState` / `setTrafficLightState`.
     - **Áudio/LOD/Câmera:** `playSFX3D`, `setSoundMaxDistance`, `setSoundVolume`, `engineSetModelLODDistance`, `setCameraInterior`, `getCameraInterior`.
     - **Freeroam/Veículos/Stats/Gravidade:** `setPedGravity`, `getPedGravity`, `setPedStat`, `getPedStat` (padrão `569` para stat `24`, `0` para os demais), `removeVehicleUpgrade`, `getVehicleUpgrades`, `getVehicleCompatibleUpgrades`, `getVehicleUpgradeSlotName`, `setVehicleHeadLightColor`, `getVehicleHeadLightColor`, `setVehiclePaintjob`, `getVehiclePaintjob`, `setVehiclePlateText`, `getVehiclePlateText`, `setVehicleOverrideLights`, `getVehicleOverrideLights`, `setVehicleEngineState`, `getVehicleEngineState`, `setVehicleLocked`, `isVehicleLocked`.
2. **`gtasa_core` (10ª chave `armed_ped_chance` + 19ª coluna `stats_json`):**
   - `g_config_schema.lua` + `meta.xml`: adicionar `"armed_ped_chance"` (`number`, `0.0..1.0`, `default = 0.12`).
   - `s_profile_logic.lua`: adicionar `stats_json` **sempre em 19º** (depois de `clothes_json`) em `COLUMNS`, `CREATE_TABLE_SQL`, `UPSERT_PLAYER_SQL` e `buildSaveParams`; implementar `encodeStatsJson`/`decodeStatsJson` aceitando apenas a whitelist dos 20 stat IDs (`21,22,23,24,225,69..79,160,223,229,230`, valor `0..1000`, sendo `{}` no-op para não zerar stats de novatos!).
   - `s_main.lua`: generalizar `migratePlayersTableSchema()` para iterar sobre `{ { name = "clothes_json", ddl = "TEXT DEFAULT '{}'" }, { name = "stats_json", ddl = "TEXT DEFAULT '{}'" } }` via `PRAGMA table_info(players)` (e chamar também dentro de `ensureDbTable()`, re-verificando `PRAGMA` e logando erro explícito se `ALTER` falhar); atualizar `unpack(params, 1, 19)`; ler stats em `syncProfileFromElement`; em `applyProfileToPlayer`, aplicar `setPedStat` **antes** de `setElementHealth` para preservar `200 HP` quando `stat 24 = 1000`.
   - `tests/gtasa_core/test_core.lua`: atualizar para 10 parâmetros, `assert_eq(#params, 19)` (linhas 501/512/545), testar migração idempotente (rodando init 2x) e round-trip de `stats_json`.
3. **`tools/validate_meta.py`:**
   - Adicionar `_validate_map_xml(map_path, res_name, src, errors)` para `<map src="..." />`: valida XML bem-formado, raiz `<map>`, cada `<object>` com `model` inteiro `> 0`, `posX/Y/Z` e `rotX/Y/Z` (se presentes) floats finitos, e rejeita `scale != 1` quando `collisions != "false"`.
   - Adicionar 3 testes TDD em `tests/python/test_validate_meta.py`.

---

#### Task T2: Mundo — Assalto Animação & Grito (Bloco D) + 3 Estruturas `.map` Corrigidas (Bloco G) + Export `getWorldMapPOIs` (52 POIs)
**Arquivos sob Ownership:**
- Create: `resources/[gtasa-world]/gtasa_world/maps/verdant_megaramp.map`
- Create: `resources/[gtasa-world]/gtasa_world/maps/santa_maria_stunt.map`
- Create: `resources/[gtasa-world]/gtasa_world/maps/chiliad_skyramp.map`
- Modify: `resources/[gtasa-world]/gtasa_world/meta.xml`
- Modify: `resources/[gtasa-world]/gtasa_world/shared/g_world_data.lua`
- Modify: `resources/[gtasa-world]/gtasa_world/server/s_main.lua`
- Modify: `resources/[gtasa-world]/gtasa_world/client/c_world_ui.lua`
- Modify: `tests/gtasa_world/test_world.lua`

**Especificação Técnica (com correções geométricas das Lentes 1 & 3):**
1. **Bloco D (Assalto a Lojas):**
   - `gtasa_world/server/s_main.lua:907`: `setPedAnimation(clerkPed, "ROB_BANK", "SHP_HandsUp_Scr", -1, false, false, false, true)`.
   - `handlePedWasted` (`s_main.lua:1081`): chamar `setPedAnimation(ped, false)` antes de finalizar.
   - Emitir `gtasa:world:clerkScream` para todos os jogadores em `getPlayersInStoreInterior(store)` (filtrando **interior E dimension**, incluindo o assaltante).
   - `c_world_ui.lua`: handler `gtasa:world:clerkScream` tocando `playSFX3D("pain_a", bankId, soundId, cx, cy, cz, false)` (`bank 1` `88..130` skin `205`; `bank 2` `69..100` skins masculinas) com `setElementInterior(snd, int)`, `setElementDimension(snd, dim)`, `setSoundMaxDistance(snd, 30)` + texto flutuante 3D (`"SOCORRO! LEVA TUDO!"` por `2.8s` via `getScreenFromWorldPosition`).
2. **Bloco G (3 Estruturas `.map` — Correções Aplicadas das Lentes 1 & 3):**
   - **`verdant_megaramp.map` (`~22` objetos):**
     - Remover `vm_top_guard_n/s/e` (`3458`/`8838` eram toldos invadindo o pad de spawn — Lente 1 [I7]); elevar pads `3095` `+0.02m` (`posZ = 76.710`) contra z-fighting (Lente 1 [S2]).
     - **Fix [B2] Lente 1:** baixar `vm_pillar_launch` para `posZ = 16.200` (abaixo da pista — não atravessa mais a rampa a 1.2m da crista!).
     - **Fix Balístico [B2] Lente 3:** `vm_air_ring` (`13592`) em `posX = -88.000, posZ = 42.500` com **`collisions="false"`** (arco visual monumental livre de colisão no corredor de voo!).
     - **Fix [I5] & [I8] Lente 1:** `vm_ground_loop1` (`13592`) em `posZ = 25.260` (`15.48 + 9.78`), `vm_ground_loop2` (`13666`) em `posZ = 20.460` (`15.48 + 4.98`), `vm_ground_ramp_e1` com `rotZ = 90.000` e `vm_ground_ramp_w1` em `posX = 235.000, rotZ = 270.000` (não lançam mais na traseira dos loops!).
     - **Fix Pouso [16] Lente 3:** substituir os 2 decks de pouso planos `8661` por uma rampa de pouso suave descendente (`18450` a `rotY = -12.0°` em `X = -140`) + deck plano de saída (`8661` em `X = -195, Z = 15.570`) para amortecer a aterrissagem de 22m de altura!
   - **`santa_maria_stunt.map` (`34` objetos):**
     - **Fix [B1] Lente 1:** inverter `sm_table_up` (`13593`) para **`rotZ = 180.000, posZ = 7.290`** e `sm_table_dn` (`13645`) para **`rotZ = 0.000, posZ = 7.290`** (faces de subida viradas para fora e alinhadas ao pad `13646`!).
     - **Fix [I5] Lente 1:** `sm_loop_big_w/e` (`13592`) em `posZ = 16.610` (`6.83 + 9.78`) e `sm_loop_wee_c` (`13666`) em `posZ = 11.810` (`6.83 + 4.98`); pads `3095` em `posZ = 6.290` (`+0.02m` anti z-fighting).
   - **`chiliad_skyramp.map` (`~19` objetos):**
     - Remover `mc_guard_n/s/w` (`3458`/`8838` que cruzavam os kickers — Lente 1 [I7]); pads `3095` em `posZ = 482.160` (`+0.02m`).
     - **Fix [I5] & [I6] Lente 1:** `mc_booster_loop` (`13666`) em `posY = -1630.400, posZ = 468.330` (`463.35 + 4.98`, sem invadir calçada!).
     - **Fix Balístico [B2] Lente 3:** `mc_sky_ring1` (`posZ = 490.000`) e `mc_sky_ring2` (`posZ = 482.000`) com **`collisions="false"`**!
   - Declarar os 3 `<map src="maps/..." dimension="0" />` em `gtasa_world/meta.xml`.
   - `g_world_data.lua`: `M.STUNT_SITES`, `M.STUNT_LOD_MODELS`, e export shared `getWorldMapPOIs()` (com `-- luacheck: globals getWorldMapPOIs`) retornando os **52 POIs** (8 categorias, incluindo `"stunt"`). Criar blips `icon = 53` (alcance `450m`) em `s_main.lua` e aplicar `engineSetModelLODDistance(modelId, 300)` em `c_world_ui.lua` (apenas para os modelos específicos de stunt `18450, 13592, 13666, 13637, 13638, 13639, 13641, 1655, 1632, 1634` — sem elevar LOD global dos prédios de Las Venturas `8661/3458/8558/8838` para proteger FPS na Strip, conforme Lente 3 [24]!).
3. **Testes TDD (`tests/gtasa_world/test_world.lua`):**
   - Animação hands-up (`loop == false, freezeLastFrame == true`), reset ao matar/cancelar, broadcast `clerkScream` por interior+dimension, `getWorldMapPOIs()` com 52 POIs e `STUNT_SITES` / `STUNT_LOD_MODELS`.

---

#### Task T3: Freeroam Base — Teleporte Anti-Queda `.map` + `rotZ` + 3 Stunts, Gravidade (`setPedGravity`), `armed_ped_chance` & Mapa 52 POIs + GPS Waypoint (Blocos E1, E2, E7, G-TP)
**Arquivos sob Ownership:**
- Create: `resources/[gtasa-world]/gtasa_freeroam/client/c_map_gps.lua`
- Modify: `resources/[gtasa-world]/gtasa_freeroam/meta.xml`
- Modify: `resources/[gtasa-world]/gtasa_freeroam/shared/g_freeroam_data.lua`
- Modify: `resources/[gtasa-world]/gtasa_freeroam/server/s_main.lua`
- Modify: `resources/[gtasa-world]/gtasa_freeroam/client/c_freeroam_ui.lua`
- Modify: `tests/gtasa_freeroam/test_freeroam.lua`

**Especificação Técnica (com correções das Lentes 2 & 3):**
1. **Bloco E1 + G-TP (Teleporte + Anti-Queda `.map` [B5] Lente 2 + Round-Robin Pads [17b] Lente 3):**
   - Adicionar os 3 presets de Stunt em `GtasaFreeroamData.TELEPORTS` (`stunt_verdant_megaramp` `rot=90` com 3 pads `y=2504 / 2511.5 / 2496.5`, `stunt_santa_maria_park` `rot=180` com 3 pads `x=369.5 / 360.5 / 378.5`, `stunt_chiliad_skyramp` `rot=270` [recomendado NRG/Infernus] com 3 pads `y=-1632.5 / -1625 / -1640`) — teleporte alterna entre os 3 pads (round-robin) para amigos nunca spawnarem um dentro do outro!
   - Corrigir `teleportPlayerSafely(player, x, y, z, interior, dimension, rotZ)` em `gtasa_freeroam/server/s_main.lua`:
     - Chamar `setElementInterior`, `setElementDimension` e **`setElementPosition`** explicitamente.
     - Motorista (`seat == 0`) em `targetInt == 0`: leva veículo + zera `setElementVelocity` e `setElementAngularVelocity` + `setElementRotation(veh, 0, 0, rotZ or rz)` + atualiza ocupantes (`interior`, `dimension`, `setCameraInterior`).
     - Interior (`targetInt > 0`) ou passageiro: desembarca via `removePedFromVehicle(player)` antes de posicionar, aplica `rotZ` se fornecido, chama `setCameraInterior`/`setCameraTarget`.
   - **Protocolo Anti-Queda em Streaming `.map` (Lente 2 [B5]):**
     - Para qualquer teleporte no mundo aberto (`targetInt == 0`) com distância `> 250m` (ou para qualquer destino com flag `awaitGround = true`, incluindo `teleportPlayer` para amigo em cima da rampa):
       1. Servidor congela o elemento (`setElementFrozen(veh ou player, true)`), gera `token` numérico único em `pendingTeleportFreeze[player]`, envia `triggerClientEvent(player, "gtasa:fr:awaitGround", resourceRoot, token, x, y, deckZ)` e agenda timer de segurança de **`5000ms`** no servidor que SEMPRE descongela (limpando em `onPlayerQuit`/`onPlayerWasted`).
       2. Cliente faz polling `setTimer` (`50ms`, máx `4000ms`) com `processLineOfSight(x, y, deckZ + 3, x, y, deckZ - 3, true, false, false, true)` até `hit` com `|hitZ - deckZ| <= 1.2` (ou timeout `4000ms`) e responde `triggerServerEvent("gtasa:fr:groundReady", resourceRoot, token)`.
       3. Servidor valida `client`, `pendingTeleportFreeze[client].token == token`, cancela timer e executa `setElementFrozen(el, false)`.
   - Filtrar auto-seleção (`localPlayer`) na grade `"Jogadores Online"` em `c_freeroam_ui.lua`.
2. **Bloco E7 (Gravidade) + `armed_ped_chance` no Painel Ao Vivo (Lente 2 [I7] & [S4]):**
   - Adicionar `armed_ped_chance = true` em `GtasaFreeroamData.ALLOWED_CONFIG_KEYS` + botão/toggle na aba Mundo & Polícia (`F1` e `LB+RB`).
   - Em `gtasa_freeroam/server/s_main.lua`: `applyWorldGravity(g)` chama `setGravity(g)`, `setElementData(resourceRoot, "gtasa:gravity", g)`, `setPedGravity(p, g)` em todos os jogadores e envia `gtasa:fr:syncGravity(g)` (no cliente, apenas atualiza `GtasaFreeroamClient.worldGravity = g`, sem `setGravity` redundante). Reaplicar `setPedGravity` em `onPlayerSpawn` (e enviar `syncGravity` em `onPlayerJoin`).
   - Guarda `onElementDataChange` no servidor bloqueando alterações vindas de `client ~= nil` em chaves `gtasa:*` (Lente 2 [S1]).
3. **Bloco E2 (Mapa de Localização 52 POIs + GPS Waypoint em `c_map_gps.lua` — com correções das Lentes 2 & 3):**
   - Criar `client/c_map_gps.lua` (declarado com `cache="false"` logo após `c_freeroam_ui.lua` em `meta.xml`).
   - **Remover teleporte do clique no mapa.**
   - Carregar os 52 POIs sob demanda na primeira abertura via `pcall` em `exports.gtasa_world:getWorldMapPOIs()` + fallback mínimo (Lente 2 [S2]).
   - Ícones `10px` com sigla por categoria (8 categorias incluindo `[T] Stunts`), caixa de legenda lateral com toggles de filtro, hover/mira com tooltip de rodapé (2 linhas para caber em `720p`) e jogadores online com nomes (empilhados se próximos).
   - **Waypoint GPS (`blip 41`):** Clique esquerdo / `A` (`joy1`) marca (snap `< 14px` para POI); Botão direito / `X` (`joy3`) / `Delete` (**somente com o mapa aberto**, **NÃO** usar tecla `C` que é crouch! — Lente 3 [8]) limpa; auto-remove `< 20m` com notificação; HUD de distância ativo sob demanda (`onClientRender` só quando waypoint ativo ou mapa aberto!).
   - **Fix Dirigindo com Mapa Aberto (Lente 3 [10]):** quando dentro de veículo, mover mira do controle apenas com D-Pad / analógico direito (`special_control_*`) e NÃO travar `handbrake`/`brake_reverse`!
   - Introduzir em `GtasaFreeroamClient` o **gerenciador ref-contado `lockControl(owner, ctrl, locked)`** (Lente 3 [11]) e o **árbitro de câmera** (para T9).
4. **Testes TDD (`tests/gtasa_freeroam/test_freeroam.lua`):**
   - Teleporte no mesmo interior `0`, rotação `rotZ` nos 3 stunts, round-robin dos pads, freeze anti-queda (`awaitGround` → `groundReady` + token inválido rejeitado + timeout `5000ms`), desembarque ao ir para interior; gravidade (`setGravity` + `setPedGravity` + `onPlayerSpawn`); `armed_ped_chance` aceito em `gtasa:fr:setConfig`; bloqueio `onElementDataChange` de cliente.

---

### Wave 2 — IA Viva (Pathfinding `CNaviNode`, Tráfego, Polícia Agressiva & Pedestres Armados)

#### Task T4: Pathfinding Real `CNaviNode` — Mão Única, Faixas, Semáforos & Contramão Penalizada para Polícia (`extract_nodes.py` + `gtasa_nav`)
**Arquivos sob Ownership:**
- Modify: `tools/extract_nodes.py`
- Modify: `tests/python/test_extract_nodes.py`
- Modify: `resources/[gtasa-world]/gtasa_nav/server/s_nav_logic.lua`
- Modify: `tests/gtasa_nav/test_nav.lua`
- Regenerate (gitignored): `resources/[gtasa-world]/gtasa_nav/assets/nav_graph.dat`

**Especificação Técnica (com melhoria [I9] da Lente 1):**
1. **`tools/extract_nodes.py`:**
   - Decodificar `CNaviNode[]` (`<2h2H2bI`) e `NaviLinks[]` (`<H` após `768` bytes de padding), mantendo fallback bidirecional para blobs sintéticos legados sem `NaviLinks`.
   - Emitir arestas direcionadas de veículos no formato `targetId:edgeLanes:oneWay:tlPhase` (`lanes_AB = bits 8..10` para `O -> T`, `bits 11..13` para `T -> O`; `tlPhase` quando `tlBehavior > 0` e `tlDir` coincide com o sentido; `oneWay = 1` se `lanes_BA == 0`).
   - Pós-processamento anti-sumidouro em becos (`link_count == 1`) + log de diagnóstico de componentes fortemente conexas (SCCs) ao final da extração.
   - Re-executar `python tools/extract_nodes.py` para regenerar `nav_graph.dat`.
2. **`gtasa_nav/server/s_nav_logic.lua`:**
   - `parseNeighborsList` aceita `id` e `id:lanes:oneWay:tl`, mantendo `node.neighbors` (array de IDs) + `node.edgeMeta[targetId] = { lanes, oneWay, tl }` + construindo índice `node.reverseNeighbors` (arestas reversas de vias de mão única).
   - `getNextNode` anexa `edgeLanes`, `oneWay`, `tl` no nó retornado.
   - **Fix [I9] Lente 1 (`findPath` para Polícia):** adicionar parâmetro opcional `allowWrongWay` em `findPath(graph, nodeType, startId, goalId, maxSteps, allowWrongWay)` — quando `allowWrongWay == true` (usado pela polícia em perseguição), `findPath` pode usar `reverseNeighbors` com penalidade de custo `3.0x`, garantindo que viaturas policiais nunca fiquem sem rota A* se o jogador fugir na contramão de uma rodovia!
3. **Testes TDD:** Python (`test_extract_nodes.py`) + Lua (`test_nav.lua` incluindo `findPath` normal respeitando mão única vs `allowWrongWay = true` com custo 3x).

---

#### Task T5: IA de Tráfego — Faixa Direita, Semáforos (Tabela 0..9 Verificada), Raycast 3D Baixo, Fila Anti-Calçada & `reportStuck` Seguro (Bloco B Parte 2)
**Arquivos sob Ownership:**
- Modify: `resources/[gtasa-world]/gtasa_traffic/shared/g_traffic_data.lua`
- Modify: `resources/[gtasa-world]/gtasa_traffic/server/s_traffic_logic.lua`
- Modify: `resources/[gtasa-world]/gtasa_traffic/server/s_main.lua`
- Modify: `resources/[gtasa-world]/gtasa_traffic/client/c_traffic_sync.lua`
- Modify: `tests/gtasa_traffic/test_traffic.lua`

**Especificação Técnica (com correções [B6] Lente 2, [I2/I3/I4] Lente 1 e [15/23] Lente 3):**
1. **`g_traffic_data.lua`:**
   - `computeLaneOffsetMeters(edgeLanes, isOneWay)` (`0.0m`, `+2.0m`, `+2.25m`, `+2.75m`) e `computeRightLanePoint(ax, ay, bx, by, edgeLanes, isOneWay)`.
   - **Tabela Verificada de Semáforos (`shouldStopForTrafficLight`, Lente 1 [I4]):**
     - Zona `[6.0m, 18.0m]`, continua se `< 6.0m` ou `waitMs >= 15000`.
     - `tlPhase == 1` (N-S): **PARA** em `{1, 2, 3, 4, 6, 7}`; **SIGA** em `{0, 5, 8, 9}`.
     - `tlPhase == 2` (E-W): **PARA** em `{0, 1, 2, 4, 6, 8}`; **SIGA** em `{3, 5, 7, 9}`.
   - `computeObstacleAvoidance` com `centerKind` (`"traffic"` vs `"building"`/`"object"`):
     - Veículo à frente em movimento/com motorista (`"traffic"`): **fila (`mode = "brake"`)**; ultrapassa só se parado `> 2500ms`, `not leftHit` e `edgeLanes >= 2`.
     - **Fix [15a] Lente 3:** veículo parado sem motorista (carro abandonado/destruído na rua) ou bloqueado `> 3000ms` é classificado como `"object"` (permite contorno moderado mesmo em rua de 1 faixa!).
     - Laterais (`leftHit`/`rightHit`) **nunca freiam** — apenas aplicam correção suave de volante (`±0.35`), com alcance proporcional à velocidade (Lente 3 [15c]).
     - Unstuck ré `1800ms` após `1400ms` travado, alternando direção de esterço + avançando waypoint.
2. **`s_traffic_logic.lua` + `s_main.lua`:**
   - Spawn e `buildWaypointSlice` aplicam `computeRightLanePoint` e propagam `tl`, `lanes`, `oneWay`.
   - **Fix [B6] Lente 2 (`gtasa:traffic:reportStuck` seguro):** validar `trafficPeds[ped]`, `unit.mode == "cruise"`, `trafficVehicles[unit.vehicle] == unit`, **ZERO ocupantes `type == "player"` em qualquer assento**, syncer `ped` ou `veh`, distância `<= 120m`, rate-limit `1/2s`, e **corroboração server-side** (1º report grava `unit.stuckProbe = {x, y, t}` da posição no servidor; só chama `despawnUnit(unit)` num report `>= 10s` depois com `dist < 4m`).
   - Export `isTrafficVehicle(veh)` em `gtasa_traffic/meta.xml` + `s_main.lua` (para validação de segurança em T8 [I4] Lente 2!).
3. **`c_traffic_sync.lua`:**
   - **Fix [I2/I3] Lente 1 (Raycast 3D Baixo):** origem em **`base + 0.35 * Up`** (SEM bias `+0.06` para cima!), alcance `10.5m` centro / `7.5–9.0m` laterais escalado por velocidade, `checkBuildings = true`, e filtro **`normalZ >= 0.75` aplicado EXCLUSIVAMENTE quando `hitElem == nil`** (ignora ladeiras de SF, mas SEMPRE detecta sedans, muretas e paredes!).
   - Round-robin de 1/3 das unidades por tick para suavizar picos de CPU (Lente 3 [23]), e só enviar `reportStuck` quando `not isElementOnScreen(veh)` ou `distToLocal > 45m` para carros não sumirem na frente do jogador (Lente 3 [15b]).
4. **Testes TDD (`tests/gtasa_traffic/test_traffic.lua`):** cobrir offsets, tabela exata `0..9` de semáforos, raycast `+0.35*Up` + `normalZ >= 0.75` só em `hitElem == nil`, carro abandonado tratado como `"object"`, e `reportStuck` rejeitando carro com jogador passageiro + exigindo corroboração `10s`.

---

#### Task T6: IA de Polícia Agressiva & Balanceada + Remoção de Busted + E2E #4 (Bloco A)
**Arquivos sob Ownership:**
- Modify: `resources/[gtasa-world]/gtasa_police/meta.xml`
- Modify: `resources/[gtasa-world]/gtasa_police/shared/g_police_data.lua`
- Modify: `resources/[gtasa-world]/gtasa_police/server/s_police_logic.lua`
- Modify: `resources/[gtasa-world]/gtasa_police/server/s_main.lua`
- Modify: `resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua`
- Modify: `tests/gtasa_police/test_police.lua`
- Modify: `tests/integration/test_open_world_e2e.lua` (exclusivamente Teste #4 — Lente 2 [B1])

**Especificação Técnica (com correções [B1/B7/I1/I2/I3] Lente 2, [I1/I2/I3/I9] Lente 1 e [1/14] Lente 3):**
1. **Remoção Completa de `Busted` + Reescrita dos Testes:**
   - Remover `BUSTED_*` / `BAIL_PER_STAR` (`g_police_data.lua`), `bustedProgressMs` / `updateBustedProgress` (`s_police_logic.lua`), e bloco `Busted` em `policeTick()` (`s_main.lua`).
   - Em `test_police.lua`: remover os 2 testes exclusivos de `Busted` e **reescrever** o teste `[B2]` (`1093`) mantendo cobertura de cúmplice/LOS/decay/desembarque (Lente 2 [B1]).
   - Em `test_open_world_e2e.lua`: atualizar Teste #4 (`550–603`) para validar desembarque policial (`getPedOccupiedVehicle(cop) == false`) + clamp de taxa hospitalar `Wasted` nunca negativa (`$50 < $100 -> $0`).
2. **Desembarque/Re-embarque Server-Side, Capotamento Normalizado & Roubo de Viatura:**
   - **Fix [B7] Lente 2 / [I1] Lente 1:** helper `normalizeAngle180(deg) = ((deg + 180) % 360) - 180` usado em `isVehicleFlipped(rx, ry)` (`math.abs(normRx) > 110 or math.abs(normRy) > 110` — `rx = 355°` retorna `-5°`, NÃO capotado!).
   - **Fix [I2] Lente 2:** no roubo de viatura (`handlePlayerVehicleEnter` seat `0`), desembarcar imediatamente todos os `unit.peds` ainda dentro com `removePedFromVehicle` + `computeDismountTransform` e reenviar sync! Em `handleReportLOS`, aceitar `getElementSyncer(occVeh) == sender` **SOMENTE** se `policeVehicles[occVeh] == unit`!
   - **Fix [I3] Lente 2:** em `reboardUnitPeds`, revalidar `isElement(veh)`, `policeVehicles[veh] == unit`, `not isVehicleBlown(veh)`, `health > 250`, `not isVehicleFlipped`, assento livre (`not isElement(getVehicleOccupant(veh, seat))`), e respeitar `unit.enterLockUntil` setado por `onVehicleStartEnter` (`+3000ms`).
   - Registrar `onElementStopSync` para `policePeds` e `policeVehicles` enviando `{ ped = elem, mode = "release" }` ao antigo syncer (além do cleanup local no `c_police_sync.lua`).
   - Export `isPoliceVehicle(veh)` em `gtasa_police/meta.xml` + `s_main.lua` (para validação de segurança em T8 [I4] Lente 2!).
3. **Partição Limpa de `onClientPedDamage` (Lente 2 [I1]):**
   - Em `c_police_sync.lua`, escutar `onClientPedDamage` em **`resourceRoot`** (cobre apenas peds policiais criados por `gtasa_police` — zero duplicação com `gtasa_peds`!) enviando `gtasa:police:reportPedAssault(ped, weapon)`.
   - No servidor (`s_main.lua`): handler `gtasa:police:reportPedAssault` valida `policePeds[ped]`, registra `vehicleLastAttacker` e chama `addCrime(client, "police_assault")` (`2★`); estreitar/limpar o handler `onPedDamage` de `root`.
4. **Combate Agressivo E Divertido (Calibrado pela Lente 3 [1] & [14]):**
   - `spawnPoliceUnit`: `isPrimary = (wIdx == #weapons)`; `ESCALATION[6].weapons = { 29, 31 }`; `findPath` com `allowWrongWay = true` (de T4).
   - **Calibração Anti-"Pelotão de Fuzilamento" (Lente 3 [1]):**
     - Spread escalado por distância/velocidade (`0.8 + 0.04 * dist`, `×1.5` se alvo em veículo), atraso do 1º tiro de **`800ms`** após adquirir LOS, rajadas controladas (`480ms` ON / `950ms` OFF), e teto de atiradores simultâneos por alvo no cliente (máx `2` em `1★`, `+1` por estrela, teto `6` — os demais flanqueiam/avançam!).
     - Em `1★`: se o jogador estiver desarmado a pé (ex.: soco num civil) e não tiver atirado/agredido policial, policiais a pé perseguem com cacetete/porrada; se o jogador sacar arma de fogo ou em `2★+`, atiram com pistola/shotgun/MP5/M4!
   - **Drive-By `3★+`:** `setPedWeaponSlot` + `setPedDoingGangDriveby(ped, true)` + `setPedAimTarget` (com spread) + `"vehicle_fire"` em rajadas.
   - **Rhino `6★` (Calibrado pela Lente 1 [I1] & Lente 3 [14]):**
     - `computeRhinoTurretAngles`: normalizar `rx_v` e `ry_v` para `[-180, 180]`, compensar `pitch -= math.rad(normRx * math.cos(yaw) + normRy * math.sin(yaw))`, constante configurável `RHINO_TURRET_YAW_SIGN = 1`.
     - Cooldown **`5200ms`** (em vez de `3200ms`), no máximo 1 Rhino disparando simultaneamente por alvo, distância `[14m, 68m]`, erro `<= 12°`, spread leve extra contra alvo em movimento.
   - **Raycasts 3D de Obstáculos:** origem `+0.35*Up`, `checkBuildings = true`, filtro `normalZ >= 0.75` só para `hitElem == nil`, **excluindo `target`/`targetVeh`** para jamais cancelar PIT/Ramming!

---

#### Task T7: IA de Pedestres — `onClientPedDamage` no `resourceRoot`, Atropelamento Calibrado & Subtipo `"armed"` Balanceado + E2E #3/#7 (Bloco C)
**Arquivos sob Ownership:**
- Modify: `resources/[gtasa-world]/gtasa_peds/shared/g_peds_data.lua`
- Modify: `resources/[gtasa-world]/gtasa_peds/server/s_peds_logic.lua`
- Modify: `resources/[gtasa-world]/gtasa_peds/server/s_main.lua`
- Modify: `resources/[gtasa-world]/gtasa_peds/client/c_peds_sync.lua`
- Modify: `tests/gtasa_peds/test_peds.lua`
- Modify: `tests/integration/test_open_world_e2e.lua` (Testes #3 e #7)

**Especificação Técnica (com correções [I1] Lente 2 e [12/13] Lente 3):**
1. **Partição `resourceRoot` e Limiar de Atropelamento (Lente 2 [I1] + Lente 3 [13]):**
   - Em `c_peds_sync.lua`, registrar `onClientPedDamage` em **`resourceRoot`** (apenas civis de `gtasa_peds`!).
   - Filtrar `attacker == localPlayer` (`melee` `0..15`, senão `gunfire`/`explosion`) OU motorista de `vehicle` (`runover`).
   - Em `runover`: exigir velocidade do carro `>= 20 km/h` OU `loss >= 10` para evitar crime/pânico em esbarrão de `5 km/h` (Lente 3 [13]).
2. **Subtipo `"armed"` Balanceado & Legítima Defesa (Lente 3 [12]):**
   - Pesos em `pickArmedWeapon`: **Melee (`4` Faca / `5` Taco) `45%`**, **Colt 45 (`22`) `30%`**, **Uzi/Tec-9 (`28`/`32`) `20%`**, **Shotgun (`25`) `5%`**.
   - Arma oculta no slot `0` no spawn (`giveWeapon(ped, wId, 999, false)`), puxada ao ser provocado com **saque telegrafado (`900ms` antes do 1º tiro)** + **spread de mira escalado (`0.9m + 0.04*dist`)** + **teto de `2` peds simultâneos em `fight_gun` por jogador** (os excedentes entram em `flee` ou `fight_melee`).
   - **Legítima defesa:** quando um ped morre estando em `fight_melee`/`fight_gun` contra o próprio `killer`, marcar `setElementData(ped, "gtasa:hostileTarget", killer)` (ou checar no `gtasa_police:onPedWasted`) para evitar `kill_civilian` injusto ao se defender de um NPC que puxou arma contra você!
   - `melee` em civil comum: `80%` revide `fight_melee`; `runover`: pânico em `25m` + reação do sobrevivente + `exports.gtasa_police:addCrime(client, "ped_assault")` (com rate-limit/reincidência).
3. **Testes TDD (`test_peds.lua` + `test_open_world_e2e.lua`):**
   - Fixar `armed_ped_chance = 0.0` nos testes legados de `fight_melee` (incluindo E2E Teste #3).
   - Cobrir `reportPedDamage` (melee 80%, runover >= 20 km/h + pânico 25m + `ped_assault`, anti-spoof, filtro anti-duplicação client), subtipo `"armed"` com pesos/teto `2`/saque `900ms`/spread, e E2E Teste #7.

---

### Wave 3 — Expansão ModMenu Sandbox, Superman & QoL

#### Task T8: Expansão ModMenu — Oficina (Sub-abas Cores/Peças/Utilidades), 311 Skins Categorizadas & 20 Stats + Presets (Blocos E3, E4, E5)
**Arquivos sob Ownership:**
- Modify: `resources/[gtasa-world]/gtasa_freeroam/shared/g_freeroam_data.lua`
- Modify: `resources/[gtasa-world]/gtasa_freeroam/server/s_freeroam_logic.lua`
- Modify: `resources/[gtasa-world]/gtasa_freeroam/server/s_main.lua`
- Modify: `resources/[gtasa-world]/gtasa_freeroam/client/c_freeroam_ui.lua`
- Modify: `tests/gtasa_freeroam/test_freeroam.lua`

**Especificação Técnica (com correções [I4] Lente 2, [I12] Lente 1 e [20] Lente 3):**
1. **`g_freeroam_data.lua` (respeitando `max_line_length <= 120` para `luacheck`!):**
   - `INVALID_SKINS = { [74] = true, [208] = true }`, `SKIN_CATEGORIES` (7 categorias) e catálogo de **311 skins válidas** (`freeroam.zip/data/skins.xml`).
   - `VEHICLE_COLORS` (12 cores prontas), `UNIVERSAL_WHEELS` (17 rodas), `NITRO_UPGRADES` (`1009/1008/1010`), `UTILITY_UPGRADES` (`1087/1086`), `PLAYER_STATS` (20 stats) e `STAT_PRESETS` (`cj_muscular`, `cj_fat`, `cj_skinny`, `all_hitman`).
2. **`s_freeroam_logic.lua` + `s_main.lua`:**
   - **Fix [I12] Lente 1:** em `validatePedStat(statId, value)`, fazer clamp de `stat 24 (MAX_HEALTH)` em **`[569, 1000]`** (nunca deixar max HP cair abaixo de 100!); `computeMaxHealthForStat(stat24)` aplica `math.floor(100 + ((val - 569) / 431) * 100 + 0.5)`.
   - **Fix [I4] Lente 2 (`getDriverVehicle`):** exigir `getPedOccupiedVehicleSeat(player) == 0` para TODA ação mutável em `handleVehicleAction` (exceto `destroy_mine`), rejeitar `exports.gtasa_police:isPoliceVehicle(veh)` e `exports.gtasa_traffic:isTrafficVehicle(veh)`, validar `add_upgrade` server-side contra `getVehicleCompatibleUpgrades(veh)` (ou lista de rodas universais em carros), validar placa (`^[A-Z0-9 %-]+$`, `1..8`).
   - Implementar `paint_rgb`, `headlight_rgb`, `add_upgrade`, `remove_upgrade`, `clear_upgrades`, `paintjob` (`0..3`), `plate`, `toggle_lights`, `toggle_engine`, `toggle_lock`, `gtasa:fr:setStat` e `gtasa:fr:applyStatPreset`.
3. **`c_freeroam_ui.lua` (Layout Ergonômico [20] Lente 3):**
   - Aba `Veículos`: sub-abas limpas `"Spawnar"` | `"Cores"` | `"Pecas"` | `"Utilidades"` (cabe sem texto cortado nos `660x330px`, com placeholder `"Entre como motorista de um veiculo"` quando a pé!).
   - Aba `Jogador`: filtro de categoria nas 311 skins + sub-aba `"Stats & Presets"` com GridList (`Stat | Valor`), EditBox + `"Aplicar"` e os 4 botões de preset.
   - Menu de Controle (`LB+RB`): adicionar abas dedicadas `"Oficina"` e `"Stats"` (em vez de inflar a aba Veículos para 40 itens — Lente 3 [20]).
4. **Testes TDD (`tests/gtasa_freeroam/test_freeroam.lua`):** validadores puros (incluindo clamp `[569, 1000]` do stat 24), rejeição de passageiro / viatura policial / tráfego em `handleVehicleAction`, todas as ações de tuning/cores/placa e presets de stats.

---

#### Task T9: Voo "Superman" + Árbitro de Câmera + Velocímetro + 1ª Pessoa (`F3`) & Drive-By Jogador (Blocos E6, F1, F2, F3)
**Arquivos sob Ownership:**
- Create: `resources/[gtasa-world]/gtasa_freeroam/client/c_qol_hud.lua`
- Create: `resources/[gtasa-world]/gtasa_freeroam/client/c_superman.lua`
- Create: `resources/[gtasa-world]/gtasa_freeroam/client/c_firstperson.lua`
- Create: `resources/[gtasa-world]/gtasa_freeroam/client/c_driveby.lua`
- Modify: `resources/[gtasa-world]/gtasa_freeroam/meta.xml`
- Modify: `resources/[gtasa-world]/gtasa_freeroam/shared/g_freeroam_data.lua`
- Modify: `resources/[gtasa-world]/gtasa_freeroam/server/s_main.lua`
- Modify: `resources/[gtasa-world]/gtasa_freeroam/client/c_freeroam_ui.lua`
- Modify: `tests/gtasa_freeroam/test_freeroam.lua`

**Especificação Técnica (com correções [B3/I1/I11/S8] Lente 1, [I5/I8] Lente 2 e [3/4/5/6/7/9/11/18/19/23] Lente 3):**
1. **Ordem no `meta.xml` e `luacheck` (Lente 2 [I8]):**
   - Ordem exata: `c_freeroam_ui.lua` → `c_map_gps.lua` → `c_qol_hud.lua` → `c_superman.lua` → `c_firstperson.lua` → `c_driveby.lua` (todos `cache="false"`, cada arquivo com `-- luacheck: globals` completo e registros de binds/pad dentro de `onClientResourceStart`).
2. **Árbitro de Câmera & `lockControl` (Lente 3 [3] & [11]):**
   - Prioridade de câmera: `Mapa > Superman > Drive-By > Mira a pé (aim_weapon / sniper / RPG) > Primeira Pessoa (F3)`.
   - Sempre que Drive-By ou `aim_weapon` estiver ativo (ou em veículos com torreta `432, 601, 407, 425, 520, 447, 476`), a 1ª pessoa suspende temporariamente e devolve `setCameraTarget(localPlayer)`, retomando ao soltar!
3. **Bloco E6 — Voar "Superman" (`c_superman.lua` + `s_main.lua`):**
   - **Fix [B4] Lente 3 / [I5] Lente 2 / [I11] Lente 1:** **NUNCA chamar `setGravity(0)` no cliente!** Para pairar no ar, manter a velocidade zerada por frame (`setElementVelocity(localPlayer, vx * 0.82, vy * 0.82, 0.0)`) sem tocar na gravidade global do mundo (zero carros NPC flutuando no coop!).
   - Usar nomes de controle (`"jump"`, `"crouch"`, `"sprint"`, `"forwards"`, `"backwards"`, `"left"`, `"right"` — **não** hardcodar `"space"`, pois no GTA `space` é sprint! Lente 3 [6]).
   - **Duplo-pulo seguro (Lente 3 [7]):** só arma quando toggle Superman do menu estiver LIGADO (**padrão OFF**), exigindo `TASK_SIMPLE_IN_AIR`, `vz < 0`, `> 350ms` no ar, e excluindo arma `46` (paraquedas), Jetpack e nado.
   - Cancelar apenas dano de queda (`weapon == 54`) em `onClientPlayerDamage` durante voo e janela de `1500ms` pós-pouso (tiros da polícia/Rhino continuam derrubando o Superman — Lente 3 [26]!).
   - Manter set de jogadores voando via `onClientElementDataChange` (sem `getElementsByType` por frame!) e registrar `onClientRender` sob demanda só quando houver alguém voando (Lente 3 [23]).
   - **Fix [I5] Lente 2 (Server):** guarda primária em `onVehicleStartEnter` com `cancelEvent()` se `gtasa:superman == true` + fallback `removePedFromVehicle` em `onPlayerVehicleEnter`; desligar Superman automaticamente antes de `handleSpawnVehicle` ou teleporte de veículo; cancelar `onPlayerStealthKill` e limpar em `onPlayerWasted`.
4. **Bloco F1 — Velocímetro Minimalista (`c_qol_hud.lua`):**
   - Registrar `onClientRender` sob demanda ao entrar em veículo (`onClientPlayerVehicleEnter`/`Exit`) e ocultar o texto nativo redundante `setPlayerHudComponentVisible("vehicle_name", false)` enquanto exibido (Lente 3 [19]), restaurando em `onClientResourceStop`.
   - `KM/H`, nome do veículo e barra de integridade (`250..1000`, azul `[INDESTRUTIVEL]` se `isVehicleDamageProof`).
5. **Bloco F2 — Câmera em Primeira Pessoa (`c_firstperson.lua`):**
   - Toggle `F3` / `/fp` / aba Caos.
   - **Fix [B3] Lente 1:** usar **`getAnalogControlState("special_control_left/right/up/down")`** (não `look_up/down` que não existem no MTA!).
   - **Fix [I1] Lente 1 / [18] Lente 3:** normalizar `vrx` de `getElementRotation(veh)` para `[-180, 180]` antes de somar `worldPitch = clamp(fpPitch + normVrx, -55, 65)`; a pé, aplicar `setPedCameraRotation(localPlayer, (360 - fpYaw) % 360)`.
   - Usar `onClientPreRender` (com compensação de velocidade ou `onClientPedsProcessed` quando disponível) e restaurar `setCameraTarget(localPlayer)` ao desligar/suspender/morrer/parar resource.
6. **Bloco F3 — Drive-By Jogador (`c_driveby.lua` + `g_freeroam_data.lua`):**
   - Armas permitidas (`DRIVEBY_DRIVER_WEAPONS = {22,23,24,28,29,32}`, `DRIVEBY_PASSENGER_WEAPONS = {22,23,24,25,26,28,29,30,31,32,33}` — excluindo `27` como no `realdriveby.zip`, Lente 1 [S8]), `DRIVEBY_BLOCKED_VEHICLES` (com typo `570, 472` corrigido).
   - **Fix [5] Lente 3:** durante Drive-By, desabilitar também `"radio_next"` e `"radio_previous"` via `GtasaFreeroamClient.lockControl("driveby", ...)` para o scroll trocar arma sem mudar a rádio!
   - **Fix [9] Lente 3:** `GtasaFreeroamClient.lbComboUsed` marcado por QUALQUER ordem de `LB+RB` ou `LB+Back`, e `joy5` `"up"` ignora se `joy6`/`joy7` ainda estiverem pressionados.
   - Limpeza em `onClientVehicleStartExit` (evita instant-eject), `onClientPlayerVehicleExit`, `onClientPlayerWasted` e `onClientResourceStop`.
7. **Testes TDD (`tests/gtasa_freeroam/test_freeroam.lua`):** Superman server (`setSuperman`, remove jetpack, `onVehicleStartEnter` cancel, `onPlayerStealthKill`, `onPlayerWasted`, desliga no `spawnVehicle`), funções puras de Drive-By, velocímetro e normalização de pitch.

---

### Wave 4 — Documentação, Revisão Final em Várias Lentes & Validação Live Docker

#### Task T10: Fechamento, Revisão em Várias Lentes & Restart Live (`mta-gtasa-world`)
1. Atualizar [docs/COMMANDS.md](file:///C:/Projetos/MTAresources/docs/COMMANDS.md):
   - 10º parâmetro `/gtasa set armed_ped_chance`.
   - Novos atalhos reais (respeitando `coreconfig.xml` — diferenciar tecla `X` Drive-By de botão `X`/`joy3` limpar GPS; `F3`/`/fp` 1ª pessoa; `M` Mapa + GPS Waypoint sem teleporte; Superman; 3 Parques de Stunt `.map` com aviso sobre pista de Verdant Meadows).
   - Remoção de `Busted`.
2. Executar **Revisão Final em Várias Lentes** (3 críticos somente leitura em Claude Code via Orca revisando o diff completo das Waves 1–3).
3. Executar os 3 portões obrigatórios (0 erros, 0 warnings) + restart live no Docker:
   ```powershell
   docker compose restart mta-server
   docker exec mta-gtasa-world tail -n 40 /src/server/mods/deathmatch/logs/server.log
   ```
   Critério final: **`7 loaded, 0 failed`**, zero erros Lua e zero deprecation warnings.
