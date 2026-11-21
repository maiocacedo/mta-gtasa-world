# GTA:SA Open World para MTA:SA 1.6.0 — Implementation Plan

> **For agentic workers:** Executar usando a skill **`gauntlet-orca`** (Builder Workers via `--agent antigravity` em ondas paralelas com ownership disjunto + Crítico & Advisor via `--agent claude` / Claude Opus em revisão adversarial somente leitura). Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Construir um monorepo modular de 6 resources MTA:SA 1.6.0 em Lua 5.1.5 procedural que recria o mundo aberto vivo do GTA:SA (tráfego, pedestres com temperamento bravo, polícia 1–6 estrelas com cúmplices, lojas assaltáveis, interiores, Pay 'n' Spray, Wasted/Busted, persistência SQLite, extrator de `nodes*.dat` do GTA:SA e glossário de comandos) pronto para coop privado via Radmin VPN.

**Architecture:** Seis resources isolados em `resources/[gtasa-world]/` (`gtasa_core`, `gtasa_nav`, `gtasa_world`, `gtasa_traffic`, `gtasa_peds`, `gtasa_police`), cada um separando módulos de lógica pura Lua 5.1.5 (`*_logic.lua`) dos adaptadores MTA (`s_main.lua`, `c_*.lua`). O `gtasa_core` centraliza orçamento de pools (teto seguro 47 veículos / 94 peds por cluster contra os limites 110/140 da engine), clustering espacial, SQLite e configurações runtime (`/gtasa`). O servidor é autoritativo sobre ciclo de vida e objetivos; clientes Syncer executam direção/caminhada/combate local sem spam de `setElementData`.

**Tech Stack:** MTA:SA `1.6.0` (Lua `5.1.5` procedural, `<oop>false</oop>`), Docker (`mtasa-docker:latest` + container Alpine `lua5.1`/`luac5.1`/`luacheck`), Python 3 (`extract_nodes.py` + `validate_meta.py` + `unittest`), SQLite nativo do MTA.

**Referência fixa (Spec aprovada):** [2026-11-21-gtasa-open-world-design.md](file:///C:/Projetos/MTAresources/docs/superpowers/specs/2026-11-21-gtasa-open-world-design.md)
**Instalação local GTA:SA (somente leitura para extração na Onda 3):** `D:\JogosSTEAM\steamapps\common\Grand Theft Auto San Andreas`

---

## Mapa de Ondas e Ownership (Zero Conflito para Paralelismo no `gauntlet-orca`)

| Onda | Task | Escopo | Modelo Worker | Paralelo com |
| --- | --- | --- | --- | --- |
| 0 | Task 1 | Infra Docker (`mta-server` + `lua-test`), `config/`, `.gitignore`, `tools/validate_meta.py` | `gemini-4-hydrogen-high` | Sequencial |
| 0 | Task 2 | Harness TDD Lua 5.1.5 (`tests/harness/`) + `tests/run_tests.lua` | `gemini-4-hydrogen-high` | Sequencial (após Task 1) |
| 1 | Task 3 | `gtasa_core` (pools, clusters, SQLite, economia, `/gtasa` runtime config) | `gemini-4-argon-high` | Task 4 |
| 1 | Task 4 | `gtasa_nav` + `tools/extract_nodes.py` (IMG v2, `nodes*.dat`, grid 24×24, A*, fallback LS) | `gemini-4-argon-high` | Task 3 |
| 2 | Task 5 | `gtasa_world` (clima/hora, interiores, lojas, assaltos, Pay 'n' Spray, Wasted/Busted, estacionados) | `gemini-4-argon-high` | Task 6, Task 7 |
| 2 | Task 6 | `gtasa_traffic` (tráfego Syncer-aware, carjacking + motoristas bravos, evicção) | `gemini-4-argon-high` | Task 5, Task 7 |
| 2 | Task 7 | `gtasa_peds` (pedestres Syncer-aware, temperamento bravo `fight_melee`, pânico, evicção) | `gemini-4-hydrogen-high` | Task 5, Task 6 |
| 3 | Task 8 | `gtasa_police` (crimes, 1–6★, cúmplices, escalada, perseguição, Busted, decaimento) | `gemini-4-argon-high` | Sequencial |
| 3 | Task 9 | Testes de integração E2E, `README.md`, `docs/COMMANDS.md`, extração real `D:` e smoke test Docker | `gemini-4-hydrogen-high` | Sequencial (após Task 8) |

---

## Comandos do Portão Nível 1 (Coordenador)

Comandos padrão executados no Windows PowerShell 5.1 (sempre usar `;` ou `; if ($?) { ... }`, nunca `&&`):

```powershell
# 1. Ownership e integridade de diff
git status --short; git diff --check

# 2. Syntax check Lua 5.1.5 em todos os .lua do projeto
docker compose --profile test run --rm lua-test sh -c "find resources tests -name '*.lua' -print0 | xargs -0 -r -n1 luac5.1 -p"

# 3. Validação de meta.xml e convenções MTA:SA
python tools/validate_meta.py

# 4. Testes Python (validate_meta + extract_nodes)
python -m unittest discover -s tests/python -v

# 5. Suíte completa Lua 5.1.5
docker compose --profile test run --rm lua-test lua5.1 tests/run_tests.lua
```

---

## Onda 0 — Infraestrutura, Validador e Harness TDD

### Task 1: Infraestrutura Docker, Configurações MTA/Radmin e Validador `tools/validate_meta.py`

**Modelo Worker:** `gemini-4-hydrogen-high`
**Ownership (únicos arquivos permitidos):**
- Create: `.gitignore`
- Create: `docker-compose.yml`
- Create: `config/mtaserver.conf`
- Create: `config/acl.xml`
- Create: `tests/Dockerfile`
- Create: `tools/validate_meta.py`
- Create: `tests/python/test_validate_meta.py`

- [ ] **Step 1: Criar `.gitignore`, `tests/Dockerfile`, `docker-compose.yml`, `config/mtaserver.conf` e `config/acl.xml`**

`.gitignore`:
```gitignore
databases/
http-cache/
modules/
__pycache__/
*.pyc
.pytest_cache/
resources/[gtasa-world]/gtasa_nav/assets/nav_graph.dat
```

`tests/Dockerfile` (Lua 5.1.5 oficial em Alpine):
```dockerfile
FROM alpine:3.20
RUN apk add --no-cache lua5.1 lua5.1-dev findutils
WORKDIR /workspace
CMD ["lua5.1", "tests/run_tests.lua"]
```

`docker-compose.yml`:
```yaml
services:
  mta-server:
    image: ghcr.io/luminaire1337/mtasa-docker:latest
    container_name: mta-gtasa-world
    restart: unless-stopped
    tty: true
    stdin_open: true
    ports:
      - "0.0.0.0:22003:22003/udp"
      - "0.0.0.0:22005:22005/tcp"
      - "0.0.0.0:22126:22126/udp"
    volumes:
      - ./config:/src/shared-config
      - ./resources:/src/shared-resources
      - ./http-cache:/src/shared-http-cache
      - ./databases:/src/shared-databases

  lua-test:
    build:
      context: .
      dockerfile: tests/Dockerfile
    profiles: ["test"]
    working_dir: /workspace
    volumes:
      - .:/workspace
```

`config/mtaserver.conf`:
- `<servername>GTA:SA Open World Coop (Radmin)</servername>`
- `<serverip></serverip>` (bind em todas as interfaces incluindo Radmin VPN)
- `<serverport>22003</serverport>`
- `<maxplayers>16</maxplayers>`
- `<httpserver>1</httpserver>`, `<httpport>22005</httpport>`
- `<ase>0</ase>` (servidor privado — conexão direta por IP do Radmin)
- `<minclientversion>1.6.0-9.22279.0</minclientversion>`
- `<fpslimit>60</fpslimit>`
- Autostart ordenado: `gtasa_core`, `gtasa_nav`, `gtasa_world`, `gtasa_traffic`, `gtasa_peds`, `gtasa_police` (mais `performancebrowser` e `ajax` comentados ou prontos para `start performancebrowser`).

`config/acl.xml`:
- Estrutura padrão MTA com grupos `Everyone`, `Moderator`, `SuperModerator`, `Admin`, `Console`, `RPC` e permissões `resource.gtasa_core` no grupo apropriado (ex.: `function.set` se necessário) sem liberar `general.ModifyOtherObjects` desnecessariamente.

- [ ] **Step 2: Escrever testes que falham em `tests/python/test_validate_meta.py` (TDD Red)**

Testes obrigatórios usando `unittest` + `tempfile.TemporaryDirectory`:
1. `test_valid_resource_passes`: resource com nome `gtasa_core`, `<oop>false</oop>`, `<min_mta_version both="1.6.0-9.22279.0" />`, scripts `shared`/`client` com `cache="false"`, `server` existente, `<export>` cuja função existe no `.lua` → retorna lista vazia de erros.
2. `test_rejects_dot_in_resource_name`: pasta `gtasa.core` → erro reportado.
3. `test_rejects_oop_true_or_missing`: `<oop>true</oop>` ou ausente → erro reportado.
4. `test_rejects_mixed_client_cache`: um script `client` com `cache="false"` e outro `shared` com `cache="true"` (ou sem `cache="false"`) → erro reportado.
5. `test_rejects_missing_script_file`: `<script src="server/missing.lua" type="server" />` → erro reportado.
6. `test_rejects_runtime_db_in_meta`: `<file src="databases/gtasa_world.db" />` → erro reportado.
7. `test_rejects_missing_export_function`: `<export function="nonExistentFn" type="server" />` sem `function nonExistentFn(` em nenhum script server/shared do resource → erro reportado.

- [ ] **Step 3: Rodar teste Python e confirmar falha esperada**

Run: `python -m unittest tests/python/test_validate_meta.py -v`
Expected: FAIL (`ModuleNotFoundError` / `ImportError` porque `tools/validate_meta.py` ainda não existe).

- [ ] **Step 4: Implementar `tools/validate_meta.py` (TDD Green)**

Implementar módulo + CLI (`validate_resources_dir(base_dir)` → `list[str]` de erros):
- Varre `resources/[gtasa-world]/*/` (qualquer diretório que contenha `meta.xml` ou subpastas dentro de `[...]`).
- Valida:
  - Nome da pasta não contém `.`.
  - XML bem-formado (`xml.etree.ElementTree`).
  - `<oop>` presente e igual a `false`.
  - `<min_mta_version>` presente com atributo `both` iniciando em `1.6.0`.
  - Todos os `<script type="client|shared">` possuem `cache="false"` consistente.
  - Todos os `src` de `<script>` e `<file>` existem em disco e não terminam em `.db`, `.sqlite`, `.sqlite3`, `.log`.
  - Todos os `<export function="X" type="server|client|shared">` têm `function X(` (ou `X = function(`) declarado em algum arquivo Lua do lado correspondente dentro do resource.
- Exit code `0` se zero erros (mesmo quando ainda não existem resources na Onda 0), `1` se houver qualquer violação.

- [ ] **Step 5: Verificar testes Python e build do container `lua-test`**

Run: `python -m unittest tests/python/test_validate_meta.py -v; if ($?) { python tools/validate_meta.py }; if ($?) { docker compose --profile test build lua-test }; if ($?) { docker compose --profile test run --rm lua-test lua5.1 -v }`
Expected: todos os 7 testes passando, `validate_meta.py` OK, imagem `lua-test` construída imprimindo `Lua 5.1.5`.

- [ ] **Step 6: Portão Nível 1 → Crítico Claude Opus → Commit seletivo**

Commit: `chore: add Docker MTA/Lua5.1 infra, Radmin server config, and meta.xml validator`

---

### Task 2: Harness TDD em Lua 5.1.5 e Mocks da API MTA (`tests/harness/`)

**Modelo Worker:** `gemini-4-hydrogen-high`
**Ownership (únicos arquivos permitidos):**
- Create: `tests/harness/test_runner.lua`
- Create: `tests/harness/mta_mock.lua`
- Create: `tests/harness/test_harness_spec.lua`
- Create: `tests/run_tests.lua`

- [ ] **Step 1: Escrever testes do próprio harness em `tests/harness/test_harness_spec.lua` (TDD Red)**

Testar:
1. `test_runner`: `describe`/`it`, `assert_eq`, `assert_true`, `assert_false`, `assert_near`, `assert_nil`, `assert_not_nil`, `assert_match`, captura de falhas sem abortar demais testes.
2. `mta_mock`:
   - `reset()` limpa elementos, eventos, timers, comandos, banco e exports.
   - `createPlayer`, `createPed`, `createVehicle`, `createMarker`, `destroyElement`, `isElement`, `getElementsByType`.
   - `warpPedIntoVehicle`, `getPedOccupiedVehicle`, `getPedOccupiedVehicleSeat`, `getVehicleOccupants`, `removePedFromVehicle`.
   - `setElementPosition`/`getElementPosition`, `setElementInterior`/`getElementInterior`, `setElementData`/`getElementData`, `setPlayerMoney`/`getPlayerMoney`/`givePlayerMoney`/`takePlayerMoney`, `setPlayerWantedLevel`/`getPlayerWantedLevel`.
   - `addEvent`/`addEventHandler`/`triggerEvent`/`triggerClientEvent` (grava log `getClientEvents()` para inspeção em testes).
   - `setTimer`/`killTimer`/`isTimer` + `advanceTime(ms)` dispara timers determinísticos no tempo simulado (`getTickCount()`).
   - `dbConnect`/`dbExec`/`dbQuery`/`dbPoll` com suporte em memória à tabela `players` (`CREATE TABLE IF NOT EXISTS`, `INSERT OR REPLACE`, `SELECT ... WHERE account_key = ?`) usando parâmetros posicionais `?`.
   - `addCommandHandler` + `executeCommand(player, cmd, ...)` e ACL mock (`setPlayerACLGroup(player, "Admin")`, `isObjectInACLGroup`, `hasObjectPermissionTo`).
   - `exports` registry (`registerExport(resourceName, fnName, fn)` acessível via `exports[resourceName][fnName](...)` e `exports.gtasa_core:fn(...)`).

- [ ] **Step 2: Rodar `tests/run_tests.lua` (ou spec direto) e confirmar falha esperada**

Run: `docker compose --profile test run --rm lua-test lua5.1 tests/harness/test_harness_spec.lua`
Expected: FAIL (`module 'tests.harness.test_runner' not found`).

- [ ] **Step 3: Implementar `tests/harness/test_runner.lua`, `tests/harness/mta_mock.lua` e `tests/run_tests.lua` (TDD Green)**

Requisitos estritos:
- 100% Lua 5.1.5 (`unpack`, sem `table.unpack`, sem `goto`).
- `tests/run_tests.lua` aceita caminho opcional via `arg[1]` para rodar um único arquivo de teste focado (ex.: `lua5.1 tests/run_tests.lua tests/gtasa_core/test_core.lua`), ou sem argumentos descobre e executa todos os `tests/**/test_*.lua` (exceto o runner) retornando exit code `0` se 100% passarem e `1` caso contrário.
- `mta_mock.installGlobals()` injeta todas as funções MTA no ambiente global `_G` e retorna o objeto `mock` com helpers de teste (`reset`, `createPlayer`, `advanceTime`, `getClientEvents`, `getChatLog`, `setPlayerACLGroup`, `registerExport`, `setElementSyncer`, `setSetting`).

- [ ] **Step 4: Rodar testes no container Lua 5.1.5 e validar sintaxe com `luac5.1 -p`**

Run: `docker compose --profile test run --rm lua-test sh -c "luac5.1 -p tests/harness/test_runner.lua && luac5.1 -p tests/harness/mta_mock.lua && luac5.1 -p tests/run_tests.lua && lua5.1 tests/run_tests.lua tests/harness/test_harness_spec.lua"`
Expected: 0 erros de sintaxe e todos os testes do harness PASS.

- [ ] **Step 5: Portão Nível 1 → Crítico Claude Opus → Commit seletivo**

Commit: `test: add Lua 5.1.5 TDD runner and MTA 1.6.0 API mock harness`

---

## Onda 1 — Fundação (PARALELA: Task 3 ‖ Task 4)

### Task 3: `gtasa_core` — Pools, Clusters, Regiões, SQLite, Economia e Comandos `/gtasa`

**Modelo Worker:** `gemini-4-argon-high`
**Ownership (únicos arquivos permitidos):**
- Create: `resources/[gtasa-world]/gtasa_core/meta.xml`
- Create: `resources/[gtasa-world]/gtasa_core/shared/g_math.lua`
- Create: `resources/[gtasa-world]/gtasa_core/shared/g_config_schema.lua`
- Create: `resources/[gtasa-world]/gtasa_core/server/s_pool_logic.lua`
- Create: `resources/[gtasa-world]/gtasa_core/server/s_profile_logic.lua`
- Create: `resources/[gtasa-world]/gtasa_core/server/s_commands_logic.lua`
- Create: `resources/[gtasa-world]/gtasa_core/server/s_main.lua`
- Create: `tests/gtasa_core/test_core.lua`

- [ ] **Step 1: Escrever testes que falham em `tests/gtasa_core/test_core.lua` (TDD Red)**

Cobrir obrigatoriamente:
1. `g_math`: `dist2D`, `dist3D`, `clamp`, `normalizeAngleDeg`, `angleDiffDeg`, `getRegionAt` retornando `"LS"` para Grove Street `(2495, -1688, 13)`, `"SF"` para `(-2000, 200, 30)`, `"LV"` para `(2000, 1500, 10)` e `"COUNTRYSIDE"` para `(-500, -1000, 25)`.
2. `g_config_schema`: validação de tipo e faixa para todos os 9 parâmetros (`traffic_density`, `ped_density`, `angry_ped_chance`, `angry_driver_chance`, `keep_weapons_on_wasted`, `friendly_fire`, `enable_army_rhino`, `minute_duration_ms`, `robbery_cooldown_sec`); rejeita chaves desconhecidas, strings inválidas e valores fora da faixa.
3. `s_pool_logic`:
   - `getSpatialClusters`: 2 jogadores a 50m ficam no mesmo cluster; 1 jogador a 500m fica em cluster separado.
   - `reserveSlot`: respeita tetos por categoria (`traffic`: 35 veh / 35 ped; `peds`: 35 ped; `police`: 12 veh / 24 ped; teto total local 70 veh / 100 ped).
   - **Evicção por prioridade:** quando o teto total está cheio com `traffic`/`peds` (prioridade 1) e `police` (prioridade 10) solicita slot, `reserveSlot` concede o slot e retorna `evictedList` contendo reservas de menor prioridade (mais distantes ou mais antigas), liberando o slot sem estourar o teto.
   - `releaseSlot` reduz contagem e é idempotente se chamado duas vezes.
4. `s_profile_logic`:
   - Criação de perfil padrão em Grove Street `(2495.3, -1688.2, 13.5)`, `$500`, skin `0`, vida `100`, colete `0`.
   - `adjustPlayerMoney`: soma positiva funciona; débito acima do saldo retorna `false` sem alterar saldo; `chargeFee` debita até zerar (`>= 0`, nunca negativo).
   - Serialização/desserialização determinística de `weapons_json` (lista `{ { id=24, ammo=50 } }` em Lua 5.1.5 puro sem libs externas).
   - Save e load via `dbExec`/`dbQuery` parametrizado (`?`) e fallback em memória não-fatal se `dbQuery` retornar `false`.
5. `s_commands_logic`:
   - `/gtasa set traffic_density 0.5` por Admin altera config e emite `gtasa:onConfigChanged`; por não-Admin é negado.
   - `/gtasa get traffic_density` retorna valor atual; `/gtasa status` formata resumo dos pools.
   - `/gtasa set chave_invalida 1` retorna erro amigável sem quebrar estado.

- [ ] **Step 2: Rodar teste focado e confirmar falha esperada**

Run: `docker compose --profile test run --rm lua-test lua5.1 tests/run_tests.lua tests/gtasa_core/test_core.lua`
Expected: FAIL (arquivos do `gtasa_core` ainda não existem).

- [ ] **Step 3: Implementar `gtasa_core` (`meta.xml` + módulos puros + `s_main.lua`) (TDD Green)**

Regras obrigatórias:
- `meta.xml`: `<oop>false</oop>`, `<min_mta_version both="1.6.0-9.22279.0" />`, `<download_priority_group>30</download_priority_group>`, `cache="false"` em todos os `shared`, `<settings>` declarando os 9 parâmetros com defaults da spec, e `<export>` para: `getConfig`, `setConfig`, `getAllConfig`, `getSpatialClusters`, `reserveSlot`, `releaseSlot`, `getPoolUsage`, `getPlayerProfile`, `savePlayerProfile`, `adjustPlayerMoney`, `chargeFee`, `getRegionAt`.
- Banco SQLite persistido no volume global via `dbConnect("sqlite", ":/gtasa_world.db")` (gravado em `databases/global/gtasa_world.db` fora da pasta do resource e nunca listado em `meta.xml`).
- Registrar comandos `/gtasa`, `/ajuda` (e encaminhar `/gtasa wanted`, `/gtasa weather`, `/gtasa time`, `/gtasa givemoney`, `/gtasa saveall` com validação ACL Admin e chamada segura via `exports` se os resources dependentes estiverem carregados).
- Timer de autosave a cada `120000ms` e salvamento em `onPlayerQuit`.

- [ ] **Step 4: Rodar testes focados + `luac5.1 -p` + `validate_meta.py`**

Run: `docker compose --profile test run --rm lua-test sh -c "find resources/[gtasa-world]/gtasa_core tests/gtasa_core -name '*.lua' -print0 | xargs -0 -n1 luac5.1 -p && lua5.1 tests/run_tests.lua tests/gtasa_core/test_core.lua"; if ($?) { python tools/validate_meta.py }`
Expected: 100% PASS, 0 erros de sintaxe e `validate_meta.py` OK.

- [ ] **Step 5: Portão Nível 1 → Crítico Claude Opus → Commit seletivo**

Commit: `feat(gtasa_core): add pool budget manager, SQLite persistence, and runtime /gtasa commands`

---

### Task 4: `gtasa_nav` + `tools/extract_nodes.py` — Extrator IMG v2/`nodes*.dat`, Grid 24×24 e A*

**Modelo Worker:** `gemini-4-argon-high`
**Ownership (únicos arquivos permitidos):**
- Create: `tools/extract_nodes.py`
- Create: `tests/python/test_extract_nodes.py`
- Create: `resources/[gtasa-world]/gtasa_nav/meta.xml`
- Create: `resources/[gtasa-world]/gtasa_nav/server/s_fallback_graph.lua`
- Create: `resources/[gtasa-world]/gtasa_nav/server/s_nav_logic.lua`
- Create: `resources/[gtasa-world]/gtasa_nav/server/s_main.lua`
- Create: `tests/gtasa_nav/test_nav.lua`

- [ ] **Step 1: Escrever testes que falham em `tests/python/test_extract_nodes.py` e `tests/gtasa_nav/test_nav.lua` (TDD Red)**

Testes Python (`test_extract_nodes.py`):
1. Monta em memória um `gta3.img` sintético válido no formato **IMG v2 (`VER2`)** contendo `nodes0.dat` com header de 20 bytes (`num_nodes`, `num_veh_nodes`, `num_ped_nodes`, `num_navi_nodes`, `num_links`), path nodes de 28 bytes (posições fixas `int16 * 1/8`, `area_id`, `node_id`, `link_id`, `flags` com `link_count`, `lanes`, `speed_limit`), navi nodes de 14 bytes e links de 4 bytes (`area_id`, `node_id`).
2. Verifica que `extract_from_img(img_path, out_path)` gera arquivo `nav_graph.dat` com header `GTASANAV 1`, linhas `V,...` e `P,...` corretas, links bidirecionais resolvidos para IDs globais `(area_id << 16) | node_id`, ignorando links apontando para nós inexistentes.
3. Verifica erro claro quando `gta3.img` não existe ou magic não é `VER2`.

Testes Lua (`test_nav.lua`):
1. Carregamento de string `GTASANAV 1` válida popula grid 24×24 e retorna `isLoaded() == true`, `source == "file"`, contagens corretas em `getStats()`.
2. Header inválido ou texto vazio dispara fallback automático para `s_fallback_graph.lua` (`source == "fallback"`, nós de veículo e pedestre > 0 cobrindo Grove Street / Downtown Los Santos).
3. `findNearestNode("vehicle", x, y, z, maxRadius)` retorna nó mais próximo dentro do raio e `nil` se fora do raio.
4. `getNodesInRing("vehicle", x, y, z, 80, 160, 10)` retorna apenas nós cuja distância 2D está em `[80, 160]`, limitado por `limit`.
5. `getNextNode` evita retornar imediatamente a `prevNodeId` quando há outro vizinho disponível (e usa `prevNodeId` apenas em beco sem saída).
6. `findPath` encontra caminho mínimo entre dois nós conectados e respeita `maxSteps` retornando melhor prefixo ou `{}` sem loop infinito em grafos desconexos.

- [ ] **Step 2: Rodar testes focados e confirmar falhas esperadas**

Run: `python -m unittest tests/python/test_extract_nodes.py -v; docker compose --profile test run --rm lua-test lua5.1 tests/run_tests.lua tests/gtasa_nav/test_nav.lua`
Expected: FAIL em ambos.

- [ ] **Step 3: Implementar `tools/extract_nodes.py` e `resources/[gtasa-world]/gtasa_nav/` (TDD Green)**

Detalhes técnicos obrigatórios do formato binário GTA:SA `nodes*.dat`:
- `gta3.img` (IMG v2): 4 bytes magic `b"VER2"`, `uint32` `entry_count`, seguido de `entry_count` entradas de 32 bytes (`uint32 offset_sectors`, `uint16 streaming_size`, `uint16 size_in_archive`, `char[24] name` null-terminated). Cada setor tem `2048` bytes.
- `nodes0.dat`..`nodes63.dat`:
  - Header (20 bytes, little-endian `<5I`): `total_nodes`, `veh_nodes`, `ped_nodes`, `navi_nodes`, `links_count`.
  - `total_nodes` registros de Path Node (28 bytes cada, `<2I3hH3H2B1I` ou offsets exatos: `+8: int16 x, +10: int16 y, +12: int16 z` divididos por `8.0`; `+14: uint16 link_id`; `+16: uint16 area_id`; `+18: uint16 node_id`; `+20: uint8 path_width`; `+21: uint8 node_type`; `+22: uint32 flags`, onde `link_count = flags & 0x0F`, `is_emergency = (flags >> 7) & 1`, `speed_limit = (flags >> 14) & 0x03`, `is_boat = (flags >> 7)` / filtrar apenas nós terrestres de carro/ped, pulando barcos se `node_type == 1` ou mantendo flags claras).
  - Pula `navi_nodes * 14` bytes.
  - `links_count` registros de Link (4 bytes cada, `<2H`): `area_id`, `node_id`.
- `s_fallback_graph.lua`: malha conectada real de ~40+ nós de veículos e ~30+ nós de pedestres ao redor de Grove Street, Idlewood, Pershing Square, Hospital All Saints e Santa Maria Beach (com coordenadas Z reais de Los Santos para funcionar imediatamente no servidor).
- `meta.xml` de `gtasa_nav`: `<oop>false</oop>`, `<min_mta_version both="1.6.0-9.22279.0" />`, `<download_priority_group>20</download_priority_group>`, `<include resource="gtasa_core" />`, exports server: `isLoaded`, `getStats`, `getNodeById`, `findNearestNode`, `getNodesInRing`, `getNextNode`, `findPath`. (Nota: `assets/nav_graph.dat` NÃO vai em `<file>` pois é lido apenas no server via `fileExists`/`fileOpen` — 0 MB baixados pelo cliente!).

- [ ] **Step 4: Rodar testes Python + Lua 5.1.5 + `luac5.1 -p` + `validate_meta.py`**

Run: `python -m unittest tests/python/test_extract_nodes.py -v; if ($?) { docker compose --profile test run --rm lua-test sh -c "find resources/[gtasa-world]/gtasa_nav tests/gtasa_nav -name '*.lua' -print0 | xargs -0 -n1 luac5.1 -p && lua5.1 tests/run_tests.lua tests/gtasa_nav/test_nav.lua" }; if ($?) { python tools/validate_meta.py }`
Expected: 100% PASS.

- [ ] **Step 5: Portão Nível 1 → Crítico Claude Opus → Commit seletivo**

Commit: `feat(gtasa_nav): add GTA:SA IMG/nodes extractor, 24x24 spatial graph, A* pathfinder, and LS fallback`

---

## Onda 2 — Mundo Vivo Modular (PARALELA: Task 5 ‖ Task 6 ‖ Task 7)

### Task 5: `gtasa_world` — Clima/Hora, Interiores, Lojas, Assaltos, Pay 'n' Spray, Wasted/Busted e Carros Estacionados

**Modelo Worker:** `gemini-4-argon-high`
**Ownership (únicos arquivos permitidos):**
- Create: `resources/[gtasa-world]/gtasa_world/meta.xml`
- Create: `resources/[gtasa-world]/gtasa_world/shared/g_world_data.lua`
- Create: `resources/[gtasa-world]/gtasa_world/server/s_world_logic.lua`
- Create: `resources/[gtasa-world]/gtasa_world/server/s_robbery_logic.lua`
- Create: `resources/[gtasa-world]/gtasa_world/server/s_main.lua`
- Create: `resources/[gtasa-world]/gtasa_world/client/c_world_ui.lua`
- Create: `tests/gtasa_world/test_world.lua`

- [ ] **Step 1: Escrever testes que falham em `tests/gtasa_world/test_world.lua` (TDD Red)**

Cobrir obrigatoriamente:
1. `getNearestHospital(x, y, z)` e `getNearestPoliceStation(x, y, z)` selecionam corretamente LS (All Saints / Pershing Square), SF e LV conforme coordenadas.
2. `isEmergencyVehicle(modelId)` retorna `true` para viaturas LSPD/SFPD/LVPD/Ranger/Enforcer/FBI/Rhino/Ambulance/Firetruck e `false` para carros civis.
3. **Compras (Ammu-Nation e Fast-Food):**
   - Validação de `itemId` na whitelist fixa do servidor (rejeita item inexistente ou preço manipulado).
   - Validação de proximidade/interior (rejeita se jogador estiver longe da loja).
   - Validação de saldo via `gtasa_core:adjustPlayerMoney`; compra válida entrega arma/colete ou restaura vida até `100`.
4. **Pay 'n' Spray:**
   - Rejeita se jogador não está em veículo ou se `isEmergencyVehicle` for `true`.
   - Cobra `$100`, repara veículo para `1000`, troca cor e dispara `gtasa:onPayNSprayUsed(vehicle, driver, occupants)` passando **todos os ocupantes** (motorista + passageiros).
5. **Assalto a Lojas (`s_robbery_logic`):**
   - **Restaurante:** apontar arma ao atendente inicia assalto, emite `gtasa:onStoreRobberyStarted(player, storeId, "restaurant", x, y, z)`, completa em `6000ms` creditando `$250`–`$800` e ativa cooldown (`robbery_cooldown_sec`).
   - Sair da loja antes de `6000ms` cancela pagamento; matar atendente antes do fim libera saque reduzido (`$100`–`$250`).
   - Tentar assaltar novamente durante cooldown é rejeitado.
   - **Ammu-Nation:** iniciar assalto coloca atendente em estado `"combat"` (armado) e emite `gtasa:onStoreRobberyStarted(player, storeId, "ammu_nation", x, y, z)`; após neutralizar atendente e saquear caixa em até `20s`, credita `$600`–`$1500` e entra em cooldown.
   - Rejeita assalto se jogador não tiver arma equipada ou estiver fora do interior/alcance.
6. **Wasted & Busted:**
   - `handlePlayerWasted`: cobra `$100` via `chargeFee`, remove armas quando `keep_weapons_on_wasted == false` (mantém quando `true`), emite `gtasa:onPlayerWastedHandled(player)` e respawna no hospital mais próximo.
   - `triggerBustedRespawn(player, bailAmount)`: cobra `bailAmount` via `chargeFee`, remove armas e respawna na delegacia mais próxima.
7. **Safehouses:** `/salvar` funciona perto de safehouse chamando `gtasa_core:savePlayerProfile`; troca de skin valida `skinId` na whitelist.

- [ ] **Step 2: Rodar teste focado e confirmar falha esperada**

Run: `docker compose --profile test run --rm lua-test lua5.1 tests/run_tests.lua tests/gtasa_world/test_world.lua`
Expected: FAIL.

- [ ] **Step 3: Implementar `gtasa_world` (TDD Green)**

- `g_world_data.lua`: coordenadas reais do GTA:SA para hospitais (LS All Saints, County General, SF, LV, Angel Pine, Fort Carson), delegacias (LSPD Pershing Square, SFPD, LVPD, interior), Pay 'n' Spray (Idlewood, Temple, Santa Maria, SF, LV), interiores compartilhados (`dimension = 0`) de Ammu-Nation (LS, SF, LV), Fast-Food (Burger Shot, Cluckin' Bell, Pizza), Safehouses (Grove Street, SF, LV), catálogo fixo de armas/comidas/skins e veículos estacionados icônicos.
- `c_world_ui.lua` (`cache="false"`): HUD leve de menu Ammu-Nation/Fast-Food/Safehouse, overlay "Wasted"/"Busted", detecção de mira no atendente (`onClientPlayerTarget`) enviando pedido de validação ao servidor (sem nunca enviar valor de saque/preço) e loop Syncer simples para atendente armado da Ammu-Nation em estado `combat`.
- `meta.xml`: `<oop>false</oop>`, `<download_priority_group>10</download_priority_group>`, `<include resource="gtasa_core" />`, `cache="false"` em todos client/shared, exports server: `getNearestHospital`, `getNearestPoliceStation`, `triggerBustedRespawn`, `isEmergencyVehicle`, `getStoreRobberyState`.

- [ ] **Step 4: Rodar testes focados + `luac5.1 -p` + `validate_meta.py`**

Run: `docker compose --profile test run --rm lua-test sh -c "find resources/[gtasa-world]/gtasa_world tests/gtasa_world -name '*.lua' -print0 | xargs -0 -n1 luac5.1 -p && lua5.1 tests/run_tests.lua tests/gtasa_world/test_world.lua"; if ($?) { python tools/validate_meta.py }`
Expected: 100% PASS.

- [ ] **Step 5: Portão Nível 1 → Crítico Claude Opus → Commit seletivo**

Commit: `feat(gtasa_world): add interiors, shops, store robberies, Pay 'n' Spray, Wasted/Busted, and parked cars`

---

### Task 6: `gtasa_traffic` — Tráfego Civil Syncer-Aware, Carjacking e Motoristas Bravos

**Modelo Worker:** `gemini-4-argon-high`
**Ownership (únicos arquivos permitidos):**
- Create: `resources/[gtasa-world]/gtasa_traffic/meta.xml`
- Create: `resources/[gtasa-world]/gtasa_traffic/shared/g_traffic_data.lua`
- Create: `resources/[gtasa-world]/gtasa_traffic/server/s_traffic_logic.lua`
- Create: `resources/[gtasa-world]/gtasa_traffic/server/s_main.lua`
- Create: `resources/[gtasa-world]/gtasa_traffic/client/c_traffic_sync.lua`
- Create: `tests/gtasa_traffic/test_traffic.lua`

- [ ] **Step 1: Escrever testes que falham em `tests/gtasa_traffic/test_traffic.lua` (TDD Red)**

Cobrir obrigatoriamente:
1. Tick de spawn consulta clusters via `gtasa_core`, busca nós de veículo no anel `80m–160m` via `gtasa_nav:getNodesInRing` e reserva slots (`vehicle` + `ped`, prioridade `1`, categoria `"traffic"`).
2. Respeita `traffic_density` (com `0.0` não spawna nenhum veículo; com `0.5` limita à metade da cota).
3. Histerese de despawn: veículo a `150m` NÃO despawna; veículo a `> 190m` de *todos* os jogadores despawna e chama `releaseSlot` para veículo e motorista.
4. **Carjacking + motorista bravo:** quando jogador rouba veículo de tráfego, veículo é promovido (sai do controle de despawn de tráfego após liberação), e com `angry_driver_chance = 1.0` o ex-motorista entra em estado `fight_melee` mirando o jogador por até `30s` (encerrando se alvo afastar `> 45m` ou morrer); com `angry_driver_chance = 0.0` entra em `flee`.
5. Resposta a `gtasa:onPoolEvictRequest("traffic", entityIds)` despawna apenas os IDs indicados e limpa referências sem vazar peds órfãos.
6. Troca de Syncer (`onElementStartSync`) reenvia pacote `gtasa:npcSyncState` com waypoints atuais ao novo Syncer.

- [ ] **Step 2: Rodar teste focado e confirmar falha esperada**

Run: `docker compose --profile test run --rm lua-test lua5.1 tests/run_tests.lua tests/gtasa_traffic/test_traffic.lua`
Expected: FAIL.

- [ ] **Step 3: Implementar `gtasa_traffic` (TDD Green)**

- `g_traffic_data.lua`: listas de modelos de veículos e skins de motoristas por região (`LS`, `SF`, `LV`, `COUNTRYSIDE`) + helpers puros de cálculo de ângulo de direção e redução de velocidade em curvas (testáveis em Lua 5.1.5!).
- `c_traffic_sync.lua` (`cache="false"`): executa apenas para peds onde `isElementSyncer(ped)` é verdadeiro; dirige seguindo fila de 3–5 waypoints, desacelera em curvas fechadas, freia quando `processLineOfSight` detecta veículo/obstáculo à frente, e executa estado `fight_melee` (perseguir e dar socos com `setPedControlState("fire")`) ou `flee` quando o motorista foi arrancado do carro.
- `meta.xml`: `<oop>false</oop>`, `<download_priority_group>10</download_priority_group>`, `<include resource="gtasa_core" />`, `<include resource="gtasa_nav" />`, `cache="false"` em client/shared, exports server: `getActiveTrafficCount`, `isTrafficVehicle`, `isTrafficPed`, `despawnTrafficEntity`.

- [ ] **Step 4: Rodar testes focados + `luac5.1 -p` + `validate_meta.py`**

Run: `docker compose --profile test run --rm lua-test sh -c "find resources/[gtasa-world]/gtasa_traffic tests/gtasa_traffic -name '*.lua' -print0 | xargs -0 -n1 luac5.1 -p && lua5.1 tests/run_tests.lua tests/gtasa_traffic/test_traffic.lua"; if ($?) { python tools/validate_meta.py }`
Expected: 100% PASS.

- [ ] **Step 5: Portão Nível 1 → Crítico Claude Opus → Commit seletivo**

Commit: `feat(gtasa_traffic): add Syncer-aware vehicle traffic, hysteresis despawn, and angry carjacked drivers`

---

### Task 7: `gtasa_peds` — Pedestres nas Calçadas, Temperamento Bravo (`fight_melee`) e Pânico

**Modelo Worker:** `gemini-4-hydrogen-high`
**Ownership (únicos arquivos permitidos):**
- Create: `resources/[gtasa-world]/gtasa_peds/meta.xml`
- Create: `resources/[gtasa-world]/gtasa_peds/shared/g_peds_data.lua`
- Create: `resources/[gtasa-world]/gtasa_peds/server/s_peds_logic.lua`
- Create: `resources/[gtasa-world]/gtasa_peds/server/s_main.lua`
- Create: `resources/[gtasa-world]/gtasa_peds/client/c_peds_sync.lua`
- Create: `tests/gtasa_peds/test_peds.lua`

- [ ] **Step 1: Escrever testes que falham em `tests/gtasa_peds/test_peds.lua` (TDD Red)**

Cobrir obrigatoriamente:
1. Spawn de pedestres em nós `"ped"` no anel `80m–160m`, respeitando `ped_density` e cota `"peds"` (prioridade `1`) no `gtasa_core`.
2. Despawn apenas acima de `190m` de todos os jogadores liberando slot no `gtasa_core`.
3. **Temperamento bravo (`fight_melee`):**
   - Pedestre nascido com `temperament = "angry"` (controlado por `angry_ped_chance`), ao receber dano corpo a corpo (`onPedDamage`) sem morrer, muda para estado `fight_melee` com `target = attacker` e timeout de `30s`.
   - Pedestre `"calm"`, ao receber dano, muda para estado `flee` afastando-se do agressor.
   - `fight_melee` encerra automaticamente se o alvo morrer, desconectar, afastar `> 45m` ou passar `30s`, voltando a `"walk"` (ou despawn).
4. **Pânico (`triggerPanicAt(x, y, z, radius)`):** coloca pedestres no raio em estado `flee` por `15–25s` e retorna quantidade afetada, preservando pedestre `"angry"` que já esteja em `fight_melee` colado (`< 6m`) ao agressor.
5. Resposta a `gtasa:onPoolEvictRequest("peds", entityIds)` despawna e libera slots corretamente.

- [ ] **Step 2: Rodar teste focado e confirmar falha esperada**

Run: `docker compose --profile test run --rm lua-test lua5.1 tests/run_tests.lua tests/gtasa_peds/test_peds.lua`
Expected: FAIL.

- [ ] **Step 3: Implementar `gtasa_peds` (TDD Green)**

- `g_peds_data.lua`: skins civis por região (`LS`, `SF`, `LV`, `COUNTRYSIDE`).
- `c_peds_sync.lua` (`cache="false"`): executa apenas quando `isElementSyncer(ped)` é verdadeiro; suporta estados `"walk"` (caminhar entre waypoints de calçada), `"flee"` (correr em direção oposta à ameaça) e `"fight_melee"` (correr até o alvo e socar com `setPedControlState("fire")` + orientação ao alvo). Também detecta disparos/explosões locais com throttle e notifica o servidor para `triggerPanicAt` sem depender de `gtasa_police`.
- `meta.xml`: `<oop>false</oop>`, `<download_priority_group>10</download_priority_group>`, `<include resource="gtasa_core" />`, `<include resource="gtasa_nav" />`, `cache="false"` em client/shared, exports server: `getActivePedCount`, `isCivilianPed`, `triggerPanicAt`.

- [ ] **Step 4: Rodar testes focados + `luac5.1 -p` + `validate_meta.py`**

Run: `docker compose --profile test run --rm lua-test sh -c "find resources/[gtasa-world]/gtasa_peds tests/gtasa_peds -name '*.lua' -print0 | xargs -0 -n1 luac5.1 -p && lua5.1 tests/run_tests.lua tests/gtasa_peds/test_peds.lua"; if ($?) { python tools/validate_meta.py }`
Expected: 100% PASS.

- [ ] **Step 5: Portão Nível 1 → Crítico Claude Opus → Commit seletivo**

Commit: `feat(gtasa_peds): add sidewalk pedestrians, angry melee retaliation, and panic reactions`

---

## Onda 3 — Polícia, Integração Cross-Resource, Extração Real e Documentação

### Task 8: `gtasa_police` — Crimes, Wanted 1–6★, Cúmplices, Escalada, Busted e Decaimento

**Modelo Worker:** `gemini-4-argon-high`
**Ownership (únicos arquivos permitidos):**
- Create: `resources/[gtasa-world]/gtasa_police/meta.xml`
- Create: `resources/[gtasa-world]/gtasa_police/shared/g_police_data.lua`
- Create: `resources/[gtasa-world]/gtasa_police/server/s_police_logic.lua`
- Create: `resources/[gtasa-world]/gtasa_police/server/s_main.lua`
- Create: `resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua`
- Create: `tests/gtasa_police/test_police.lua`

- [ ] **Step 1: Escrever testes que falham em `tests/gtasa_police/test_police.lua` (TDD Red)**

Cobrir obrigatoriamente:
1. **Escalada de crimes (`addCrime`):**
   - `public_shooting` / `carjacking` / `ped_assault` → mínimo `1★` (respeitando cooldown por tipo de crime).
   - `kill_civilian` → sobe para `2★` (múltiplos civis → `3★`).
   - `rob_restaurant` (via `gtasa:onStoreRobberyStarted` `"restaurant"`) → mínimo `2★`.
   - `rob_ammu_nation` (via `gtasa:onStoreRobberyStarted` `"ammu_nation"`) → mínimo `3★`.
   - `kill_police` / `destroy_police_vehicle` → mínimo `3★`, escalando `+1★` a cada 3 policiais abatidos até `6★`.
2. **Regra de Cúmplice (`Accomplice`):**
   - Jogador B (0★) entra como passageiro no veículo do Jogador A (3★) → Jogador B recebe imediatamente `3★`!
   - Jogador B (passageiro) comete crime de dentro do carro subindo para `4★` → Jogador A (motorista) e demais ocupantes recebem `4★`!
   - Jogador A (motorista) passa no Pay 'n' Spray (`gtasa:onPayNSprayUsed(veh, A, {A, B})`) → **tanto A quanto B** têm as estrelas zeradas para `0★`!
   - Se Jogador B sair do carro antes do Pay 'n' Spray, apenas Jogador A é limpo no Pay 'n' Spray e Jogador B mantém suas estrelas independentes.
3. **Escalada de unidades & prioridade de pool:**
   - `1★`: até 2 viaturas regionais (LSPD em LS, SFPD em SF, LVPD em LV, Ranger em Countryside).
   - `4★`: SWAT (Enforcer + MP5/M4, até 6 unidades).
   - `5★`: FBI (FBI Rancher + M4/MP5, até 8 unidades).
   - `6★`: Exército (Patriot/Barracks e Rhino somente quando `enable_army_rhino == true`, até 12 unidades).
   - Reserva slots com `priority = 10` no `gtasa_core`, disparando evicção de civis quando o pool está cheio.
4. **Busted:**
   - Jogador com `>= 1★`, velocidade `< 5 km/h`, policial vivo a `< 3.5m` com LOS por `2500ms` → chama `gtasa_world:triggerBustedRespawn(player, stars * 100)` e zera estrelas.
   - Se jogador acelerar (`>= 5 km/h`) ou afastar (`>= 3.5m`) antes de `2500ms`, cronômetro de Busted reseta.
5. **Decaimento por fuga:**
   - Sem avistamento policial por `45s` em `1★` → reduz para `0★` e despawna unidades.
   - Em `2★` após `75s` sem avistamento → reduz para `1★`; em `3★` após `150s` → reduz para `2★`.
   - Novo avistamento/crime reinicia o cronômetro de fuga.
6. **Desconexão (`onPlayerQuit`) e Wasted (`gtasa:onPlayerWastedHandled`):** limpam estado, cancelam timers e despawnam unidades sem outro alvo ativo (zero vazamento de elementos).

- [ ] **Step 2: Rodar teste focado e confirmar falha esperada**

Run: `docker compose --profile test run --rm lua-test lua5.1 tests/run_tests.lua tests/gtasa_police/test_police.lua`
Expected: FAIL.

- [ ] **Step 3: Implementar `gtasa_police` (TDD Green)**

- `g_police_data.lua`: tabelas de escalada 1–6★ (modelos de veículos por região/força, skins policiais/SWAT/FBI/Exército, armas, limites de unidades, tempos de decaimento e cooldowns).
- `c_police_sync.lua` (`cache="false"`): executa apenas para policiais onde `isElementSyncer(ped)` é verdadeiro; dirige perseguindo alvo/waypoints de interceptação (via `gtasa_nav:findPath`), desembarca quando perto do alvo a pé (`< 22m`), mira/atira conforme nível de estrelas (`1★` prioriza aproximação/cacetete para Busted; `2★+` usa arma de fogo), e reporta linha de visão (`isLineOfSightClear`) com throttle (`500ms`) para Busted/decaimento.
- `meta.xml`: `<oop>false</oop>`, `<download_priority_group>10</download_priority_group>`, `<include resource="gtasa_core" />`, `<include resource="gtasa_nav" />`, `<include resource="gtasa_world" />`, `cache="false"` em client/shared, exports server: `getWantedLevel`, `setWantedLevel`, `addCrime`, `clearWantedLevel`, `isPolicePed`, `isPoliceVehicle`, `getActivePoliceCount`.

- [ ] **Step 4: Rodar testes focados + `luac5.1 -p` + `validate_meta.py`**

Run: `docker compose --profile test run --rm lua-test sh -c "find resources/[gtasa-world]/gtasa_police tests/gtasa_police -name '*.lua' -print0 | xargs -0 -n1 luac5.1 -p && lua5.1 tests/run_tests.lua tests/gtasa_police/test_police.lua"; if ($?) { python tools/validate_meta.py }`
Expected: 100% PASS.

- [ ] **Step 5: Portão Nível 1 → Crítico Claude Opus → Commit seletivo**

Commit: `feat(gtasa_police): add 1-6 star wanted system, vehicle accomplices, Busted, and Syncer pursuit`

---

### Task 9: Integração Cross-Resource, Documentação (`README.md` + `docs/COMMANDS.md`), Extração Real `D:` e Smoke Test Docker

**Modelo Worker:** `gemini-4-hydrogen-high`
**Ownership (únicos arquivos permitidos):**
- Create: `tests/integration/test_open_world_e2e.lua`
- Create: `README.md`
- Create: `docs/COMMANDS.md`

- [ ] **Step 1: Escrever suíte de integração cross-resource em `tests/integration/test_open_world_e2e.lua` (TDD Red → Green)**

Carrega os módulos reais dos 6 resources conectados via `mta_mock.exports` e valida 5 jornadas ponta a ponta:
1. **Assalto em dupla + Cúmplice + Pay 'n' Spray:** Jogador A assalta restaurante (`gtasa_world`) → recebe saque + `2★` (`gtasa_police`); Jogador B entra no carro de A como passageiro → recebe `2★` como cúmplice; entram juntos no Pay 'n' Spray (`gtasa_world`) → pagam `$100`, veículo repara e **ambos** ficam com `0★`.
2. **Assalto à Ammu-Nation + escalada + evicção de pool:** pool preenchido com tráfego (`gtasa_traffic`) e pedestres (`gtasa_peds`); Jogador A assalta Ammu-Nation → atendente revida + `3★`; polícia reserva slots prioridade `10` (`gtasa_core`) evictando civis distantes sem ultrapassar teto local.
3. **Pedestre bravo e motorista bravo:** agressão em pedestre `"angry"` ativa `fight_melee`; carjacking em motorista `"angry"` ativa `fight_melee` e dispara crime `1★`.
4. **Busted + Wasted + Persistência SQLite:** jogador preso respawna na delegacia perdendo fiança (nunca saldo negativo); compra na Ammu-Nation + `/salvar` na safehouse persiste e recarrega exatamente ao reconectar.
5. **Runtime tuning `/gtasa`:** admin executa `/gtasa set traffic_density 0.25` e `/gtasa set angry_ped_chance 0.8` → evento `gtasa:onConfigChanged` atualiza comportamento em tempo real e `/gtasa status` reporta telemetria consistente.

- [ ] **Step 2: Escrever `docs/COMMANDS.md` e `README.md`**

`docs/COMMANDS.md` dividido em 3 seções claras com tabela de comando, sintaxe, permissão e exemplo:
1. Comandos nativos do MTA:SA (Console do Servidor e Cliente: `refresh`, `refreshall`, `start`/`stop`/`restart`, `debugscript 0..3`, `addaccount`, `/login`, `aclrequest`, `performancebrowser`/`ipb`, `openports`, `sinfo`, `status`, `shutdown`, `whois`, `kick`/`ban`).
2. Comandos administrativos e tuning em tempo real (`/gtasa status|get|set|wanted|weather|time|givemoney|saveall` + tabela completa dos 9 parâmetros, tipos, faixas e valores padrão).
3. Comandos e mecânicas de jogador coop (`/salvar`, `/ajuda`, lojas, assaltos, Pay 'n' Spray, cúmplice em veículo).

`README.md`:
- Visão geral dos 6 resources e arquitetura.
- Quickstart passo a passo:
  1. Extrair mapa completo de San Andreas com `python tools/extract_nodes.py --gta-dir "D:\JogosSTEAM\steamapps\common\Grand Theft Auto San Andreas" --output "resources/[gtasa-world]/gtasa_nav/assets/nav_graph.dat"`.
  2. Subir o servidor com `docker compose up -d mta-server`.
  3. Criar conta admin (`docker attach mta-gtasa-world` → `addaccount`, editar `config/acl.xml`, `/login`).
  4. Configurar **Radmin VPN** (conectar amigos na mesma rede Radmin, abrir portas `22003/udp`, `22005/tcp`, `22126/udp` no Firewall do Windows e conectar direto em `<IP-Radmin>:22003`).
  5. Rodar testes e validações locais (`docker compose --profile test run --rm lua-test`, `python tools/validate_meta.py`, `python -m unittest discover -s tests/python`).
  6. Link direto para `docs/COMMANDS.md`.

- [ ] **Step 3: Rodar suíte completa (Portão Nível 1)**

Run:
```powershell
docker compose --profile test run --rm lua-test sh -c "find resources tests -name '*.lua' -print0 | xargs -0 -n1 luac5.1 -p && lua5.1 tests/run_tests.lua"; if ($?) { python tools/validate_meta.py }; if ($?) { python -m unittest discover -s tests/python -v }
```
Expected: 100% PASS em todas as suítes Lua 5.1.5, Python e validador `meta.xml`.

- [ ] **Step 4: Crítico Claude Opus → Commit seletivo**

Commit: `test: add cross-resource E2E suite, README, and MTA/gtasa commands glossary`

- [ ] **Step 5: Verificação Real Final (Coordenador — fora do commit do arquivo derivado do jogo)**

1. Executar o extrator contra o `gta3.img` real do disco `D:` (somente leitura):
   `python tools/extract_nodes.py --gta-dir "D:\JogosSTEAM\steamapps\common\Grand Theft Auto San Andreas" --output "resources/[gtasa-world]/gtasa_nav/assets/nav_graph.dat"`
   Expected: dezenas de milhares de nós de veículos e pedestres extraídos de `nodes0.dat..nodes63.dat` com 0 erros; `git status --short` permanece limpo graças ao `.gitignore`.
2. Subir o servidor MTA:SA 1.6.0 no Docker (`docker compose up -d mta-server`) e inspecionar `docker logs mta-gtasa-world` confirmando que todos os 6 resources (`gtasa_core`, `gtasa_nav` com `source=file`, `gtasa_world`, `gtasa_traffic`, `gtasa_peds`, `gtasa_police`) iniciam sem erros Lua ou de manifesto!
