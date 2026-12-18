# AGENTS.md — GTA:SA Open World Coop (MTA:SA 1.6.0)

Sandbox cooperativo estilo **GTA:SA Open World** rodando em **MTA:SA 1.6.0** (Docker). Proposta central: mundo vivo, autêntico e caótico para jogar e dar risada entre amigos (polícia agressiva, tráfego e pedestres responsivos, interiores compartilhados e ModMenu Sandbox liberado).

---

## 1. Estrutura do Repositório

- `resources/[gtasa-world]/` — Os 7 resources do servidor (ordem de boot em `config/mtaserver.conf`):
  - `gtasa_core` — Perfis SQLite, pools de elementos, schema de config ao vivo (`/gtasa`), matemática compartilhada.
  - `gtasa_nav` — Grafo de navegação (`assets/nav_graph.dat` extraído do jogo, gitignored + fallback em `s_fallback_graph.lua`).
  - `gtasa_world` — Interiores compartilhados (`dimension = 0`), lojas (Ammu-Nation, Roupas CJ, Fast-Food), assaltos, Pay 'n' Spray, Safehouses, Wasted.
  - `gtasa_traffic` — Tráfego civil de veículos (spawner por cluster + IA client via Syncer).
  - `gtasa_peds` — Pedestres civis, reação a agressão/atropelamento e NPCs armados.
  - `gtasa_police` — Sistema de procurado (`1★–6★`), cúmplices, perseguição agressiva, drive-by e Rhino (`6★`).
  - `gtasa_freeroam` — ModMenu Sandbox (`F1` / `LB+RB` / `F2`), mapa de localização + GPS (`M`), Superman e QoL de veículos/câmera.
- `tools/` — `extract_nodes.py` (extrai `NODES*.DAT` do GTA:SA para `nav_graph.dat`) e `validate_meta.py` (valida `meta.xml`).
- `tests/` — Suíte Lua 5.1 (`tests/run_tests.lua`, harness `tests/harness/mta_mock.lua`, unitários em `tests/gtasa_*/`, E2E multi-VM em `tests/integration/`) e Python (`tests/python/`).
- `config/` — `mtaserver.conf`, `acl.xml`, `settings.xml`, `vehiclecolors.conf`.
- `databases/` — SQLite em runtime (`internal.db`, `registry.db`).
- `docs/` — Referência de comandos em `docs/COMMANDS.md` (ler ao alterar `/gtasa`, binds ou mecânicas de jogador); specs, planos, handoffs e pesquisas em `docs/superpowers/`.

---

## 2. Caminhos Externos de Referência (Somente Leitura)

Consulte diretamente estes caminhos locais para validar formatos binários, IDs nativos e padrões oficiais do MTA:SA antes de assumir comportamento:

- **GTA:SA (Steam):** `D:\JogosSTEAM\steamapps\common\Grand Theft Auto San Andreas\`
  - Pathfinding e bloqueios: `models\gta3.img`, `data\Paths\NODES0.DAT`..`NODES63.DAT`, `data\Paths\ROADBLOX.DAT`
  - IA e comportamento NPC: `data\Decision\` (`Cop.ped`, `GangMbr.ped`, `m_tough.ped`, `m_norm.ped`, `PedEvent.txt`), `data\ped.dat`, `data\pedstats.dat`, `data\pedgrp.dat`
  - Veículos, tunagem, armas, stats e áudio: `data\vehicles.ide`, `data\carmods.dat`, `data\carcols.dat`, `data\weapon.dat`, `data\statdisp.dat`, `data\AudioEvents.txt`, `data\script\main.scm`
- **MTA:SA 1.6 (Client/Server oficial):** `C:\Program Files (x86)\MTA San Andreas 1.6\`
  - Resources oficiais de referência: `C:\Program Files (x86)\MTA San Andreas 1.6\server\mods\deathmatch\resources\[gameplay]\` (`freeroam.zip`, `superman.zip`, `realdriveby.zip`, `sfxbrowser.zip`, `gps.zip`, `speedometer.zip`, `interiors.zip`)
  - No PowerShell, passe sempre `-LiteralPath` ao acessar caminhos com `[gameplay]` ou `[gtasa-world]` para que colchetes não sejam tratados como wildcards.

---

## 3. Convenções de Código e Arquitetura

- **Strict Lua 5.1.5:**
  - Todo `meta.xml` declara `<oop>false</oop>` e `cache="false"` em todos os scripts `client` e `shared`.
  - Escreva exclusivamente sintaxe Lua 5.1.5 (`unpack`, `math.floor(a / b)`, funções locais/helpers explícitas; mantenha fora recursos de Lua 5.2+ como `goto`, `//`, `table.unpack`, `bit32`).
- **Separação por responsabilidade em cada resource:**
  - `shared/g_*_data.lua` — catálogos e funções puras (sem dependência de runtime MTA), testáveis diretamente no harness.
  - `server/s_*_logic.lua` — regras de negócio e máquinas de estado puras.
  - `server/s_main.lua` — wiring de eventos MTA, validação de `client`, rate-limit e exports.
  - `client/c_*.lua` — UI, HUD, efeitos e loop de controle do Syncer; quebre features grandes em módulos focados (evite arquivos monolíticos).
- **Segurança de eventos remotos (coop):** valide sempre `client`, distância/estado de vida, rate-limit e limites de pool no servidor; faça clamp de parâmetros numéricos.
- **Armadilhas verificadas do MTA:SA 1.6:**
  - `onPedDamage` existe apenas no cliente (`onClientPedDamage`); reporte dano/atropelamento ao servidor via evento remoto validado.
  - `setPedControlState(ped, "forwards", true)` caminha na direção de `setPedCameraRotation` (graus horários a partir do Norte: `(360 - heading) % 360`), não de `setElementRotation`.
  - `setPedControlState(ped, "enter_exit", true)` é não-confiável para peds server-side; desembarque via `removePedFromVehicle` no servidor.
  - `getElementSyncer(ped)` pode diferir de `getElementSyncer(veh)` quando um ped está embarcado; aceite ambos ao validar telemetria do Syncer.
  - `setElementInterior(el, int, x, y, z)` pode ignorar reposicionamento no mesmo interior; chame `setElementInterior` e `setElementPosition` explicitamente.
  - `setGravity(g)` não atualiza jogadores já spawnados; aplique também `setPedGravity(p, g)` nos jogadores ativos e reaplique em `onPlayerJoin`/`onPlayerSpawn`.
  - `setPedAnimation` usa `loop = true` por padrão; para manter pose final (ex.: mãos pro alto), passe `loop = false, freezeLastFrame = true`.

---

## 4. Ambiente Windows, Docker e Portões de Verificação

- **PowerShell 5.1:** encadeie etapas dependentes com `; if ($?) { ... }` e independentes com `;` (sem `&&`). Para gravar texto em disco via shell, use `Out-File -Encoding utf8` (sem `>`, que grava UTF-16LE).
- **Docker (`mta-gtasa-world`):** pare o container (`docker compose stop mta-server`) antes de editar `config/mtaserver.conf` para evitar que o trap de shutdown sobrescreva o arquivo.
- **Portões obrigatórios após qualquer alteração de código (exigir 0 erros e 0 warnings):**
  ```powershell
  python tools/validate_meta.py
  python -m unittest discover -s tests/python
  docker compose --profile test run --rm lua-test sh -c "find resources tests -name '*.lua' -print0 | xargs -0 -n1 luac5.1 -p && luacheck --std lua51 resources tests && lua5.1 tests/run_tests.lua"
  ```
- **Validação live após restart do servidor:**
  ```powershell
  docker exec mta-gtasa-world tail -n 30 /src/server/mods/deathmatch/logs/server.log
  ```
  Critério: `7 loaded, 0 failed`, zero erros Lua e zero deprecation warnings.

---

## 5. Orquestração e Fluxo de Entrega

- **Alinhamento de design (`grill-with-docs`):** antes de fechar spec/plano para novas features ou refactors com decisões em aberto, conduza entrevista usando `grilling` e `domain-modeling` para resolver trade-offs e registrar ADRs/glossário.
- **Alocação de modelos/agentes:** delegue tarefas de implementação mais simples ao **Hydrogen** e tarefas complexas ao **Neon**; use **Claude** exclusivamente como crítico, revisor e advisor (somente leitura, sem implementar código).
- **TDD e mocks:** adicione novas funções MTA ao `tests/harness/mta_mock.lua`, escreva o teste falhando (Red) antes de implementar (Green) e mantenha `tests/run_tests.lua` 100% verde.
- **Gauntlet Loop via Orca (`gauntlet-orca`):** em planos multi-tarefa, o Coordenador despacha Builder Workers com ownership explícito e testes focados, roda o Portão Nível 1 uma vez, aciona Crítico isolado somente leitura (limitado a no máximo 2 rodadas por tarefa) e fecha grandes entregas com revisão em várias lentes.
- **Commits seletivos:** faça `git add <caminhos-da-tarefa>` preservando arquivos não rastreados pré-existentes e `assets/nav_graph.dat` (gitignored).
