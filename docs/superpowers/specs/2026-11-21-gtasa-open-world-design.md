# Design Spec — GTA:SA Open World para MTA:SA 1.6.0

**Data:** 2026-11-21
**Workspace:** `C:\Projetos\MTAresources`
**Alvo da Engine:** Multi Theft Auto: San Andreas (MTA:SA) `1.6.0` (Lua 5.1.5 procedural)
**Perfil de Uso:** Servidor privado / coop com amigos (1 a ~16 jogadores) via conexão direta em **Radmin VPN**
**Orquestração de Implementação:** `gauntlet-orca` (Builder Workers Antigravity em paralelo com TDD + Claude Opus como Crítico/Advisor em revisão adversarial somente leitura)

---

## 1. Objetivo e Escopo (Mundo Vivo Essencial)

Recriar a experiência de mundo aberto do GTA: San Andreas singleplayer dentro do MTA:SA para jogar em coop com amigos, respeitando as restrições arquiteturais da engine (VM Lua 5.1.5 isolada por resource, código procedural `<oop>false</oop>`, limites de streaming de 140 peds / 110 veículos e autoridade física distribuída via Syncer).

### Incluído nesta entrega
1. **Infraestrutura Local & Radmin VPN:** `docker-compose.yml` com servidor MTA 1.6.0 + container de testes Lua 5.1.5 (`lua5.1`, `luac5.1`, `luacheck`), `config/mtaserver.conf`, `config/acl.xml`, scripts de validação e documentação de portas/firewall.
2. **Núcleo & Persistência (`gtasa_core`):** Gerenciador centralizado de orçamento de pools (140 peds / 110 veículos), clustering espacial de jogadores, utilitários de matemática/zonas e persistência SQLite criada em runtime.
3. **Navegação & Extrator (`gtasa_nav` + `tools/extract_nodes.py`):** Grafo espacial de ruas e calçadas indexado em grid 24×24, grafo fallback funcional de Los Santos embutido no repositório e extrator Python que lê `nodes0.dat`..`nodes63.dat` diretamente do `models/gta3.img` do GTA:SA (somente leitura).
4. **Mundo Aberto & Serviços (`gtasa_world`):** Clima/relógio sincronizados, interiores compartilhados na mesma dimensão (Ammu-Nation, restaurantes fast-food, safehouses), **assalto a lojas** (com atendente rendido nos restaurantes e atendente armado que revida na Ammu-Nation), Pay 'n' Spray, Wasted (hospitais), Busted (delegacias) e veículos estacionados icônicos.
5. **Tráfego Civil (`gtasa_traffic`):** Veículos dirigidos por NPCs pelas ruas de San Andreas, controle de densidade por cluster, steering Syncer-aware, desvio de obstáculos/frenagem e chance de motoristas ficarem bravos e revidarem socos ao sofrerem carjacking.
6. **Pedestres (`gtasa_peds`):** Pedestres caminhando nas calçadas, variação de skins por zona, reações de pânico/fuga a tiros/explosões e **pedestres bravos que revidam socos** ao serem agredidos.
7. **Polícia 1–6 Estrelas (`gtasa_police`):** Detecção autoritativa de crimes (incluindo assalto a lojas), escalada fiel (LSPD/SFPD/LVPD/Ranger → SWAT → FBI → Exército), perseguição a pé e motorizada, mecânica de **Cúmplice** em veículos, **Busted**, fuga por cooldown e limpeza via **Pay 'n' Spray**.
8. **Glossário de Comandos & Controle em Tempo Real (`docs/COMMANDS.md` + `/gtasa`):** Referência consolidada de comandos nativos do MTA:SA, comandos de jogador e comandos administrativos `/gtasa` para inspecionar pools e ajustar parâmetros dos scripts ao vivo.

### Fora de escopo nesta entrega (YAGNI)
- Missões da campanha/história do singleplayer, namoradas, academias, barbearias, cassinos, guerras de gangues, Mod Garages/tuning completo e missões secundárias (táxi, paramédico, vigilante).
- Anti-cheat pesado voltado a servidores públicos massivos (100+ jogadores).

---

## 2. Regras Arquiteturais da Engine (Obrigatórias em Todos os Resources)

1. **Lua 5.1.5 estrito:** proibidas construções de Lua 5.2+ (`table.unpack`, `goto`, `//`, operadores bitwise nativos, `_ENV`). Todo arquivo `.lua` passa obrigatoriamente por `luac5.1 -p`.
2. **Procedural (`<oop>false</oop>`):** todos os `meta.xml` declaram `<oop>false</oop>` e `<min_mta_version both="1.6.0-9.22279.0" />`.
3. **Nomes e convenções:** todos os resources ficam em `resources/[gtasa-world]/`, sem pontos (`.`) nos nomes, com prefixos `shared/g_*.lua`, `server/s_*.lua` e `client/c_*.lua`.
4. **Consistência de cache:** todos os scripts `type="client"` e `type="shared"` em cada resource usam `cache="false"` de forma uniforme (nunca misturar `cache="false"` e `cache="true"`).
5. **Arquivos runtime fora do manifesto:** bancos SQLite (`databases/gtasa_world.db`) e logs nunca aparecem em `meta.xml`.
6. **Zero spam de `setElementData`:** sincronização de NPCs usa eventos direcionados ou estado compacto apenas em transições de objetivo/rota — nunca em `onClientRender` ou loops de alta frequência.
7. **Separação lógica pura vs. adaptador MTA:** cada resource mantém módulos puros (`*_logic.lua`) sem chamadas globais da engine, consumidos pelos adaptadores finos (`s_main.lua`, `c_main.lua`). Isso viabiliza TDD determinístico em Lua 5.1.5.

---

## 3. Estrutura do Monorepo e Dependências

```text
MTAresources/
├── docker-compose.yml
├── README.md
├── docs/
│   ├── COMMANDS.md                 # Glossário de comandos MTA + comandos /gtasa de runtime
│   └── superpowers/specs/
├── config/
│   ├── mtaserver.conf
│   └── acl.xml
├── tools/
│   ├── extract_nodes.py
│   └── validate_meta.py
├── tests/
│   ├── Dockerfile
│   ├── run_tests.lua
│   ├── harness/
│   │   ├── test_runner.lua
│   │   └── mta_mock.lua
│   ├── python/
│   │   ├── test_extract_nodes.py
│   │   └── test_validate_meta.py
│   ├── gtasa_core/
│   ├── gtasa_nav/
│   ├── gtasa_world/
│   ├── gtasa_traffic/
│   ├── gtasa_peds/
│   ├── gtasa_police/
│   └── integration/
└── resources/[gtasa-world]/
    ├── gtasa_core/      # download_priority_group = 30
    ├── gtasa_nav/       # download_priority_group = 20, include: gtasa_core
    ├── gtasa_world/     # download_priority_group = 10, include: gtasa_core
    ├── gtasa_traffic/   # download_priority_group = 10, include: gtasa_core, gtasa_nav
    ├── gtasa_peds/      # download_priority_group = 10, include: gtasa_core, gtasa_nav
    └── gtasa_police/    # download_priority_group = 10, include: gtasa_core, gtasa_nav, gtasa_world
```

---

## 4. Contratos de Interface entre Resources (`<export>` e Eventos)

### 4.1 `gtasa_core` (Prioridade 30)
Responsabilidade: configuração, utilitários espaciais/zonas, gerenciamento central de pools, economia e persistência SQLite.

**Exports Server:**
- `getConfig(key, defaultValue)` → valor tipado de `<settings>` ou `defaultValue`.
- `setConfig(key, value)` → `boolean ok, string err` (valida chave em whitelist de parâmetros configuráveis, tipo e faixa numérica, atualizando em runtime e emitindo `gtasa:onConfigChanged(key, newValue)`).
- `getAllConfig()` → tabela de todos os parâmetros ativos e seus limites.
- `getSpatialClusters(players, radius)` → lista de clusters `{ id, cx, cy, cz, players }`.
- `reserveSlot(category, entityType, clusterId, entityId, priority)` → `boolean granted, table evictedList`.
  - `category`: `"traffic" | "peds" | "police"`.
  - `entityType`: `"vehicle" | "ped"`.
  - `priority`: inteiro (`1` civis, `10` polícia). Se o teto local estiver cheio e `priority` for maior que reservas existentes, seleciona reservas de menor prioridade para evicção e dispara `gtasa:onPoolEvictRequest`.
- `releaseSlot(category, entityType, entityId)` → `boolean`.
- `getPoolUsage(clusterId)` → `{ vehicles = { traffic, police, total, max }, peds = { traffic, peds, police, total, max } }`.
- `getPlayerProfile(player)` → tabela de perfil carregada ou `nil`.
- `savePlayerProfile(player)` → `boolean`.
- `adjustPlayerMoney(player, delta)` → `boolean ok, number newBalance` (rejeita se `newBalance < 0`).
- `chargeFee(player, amount)` → `number charged, number newBalance` (cobra até o saldo disponível, garantindo `newBalance >= 0`).
- `getRegionAt(x, y, z)` → `"LS" | "SF" | "LV" | "COUNTRYSIDE"`.

**Eventos Server emitidos:**
- `gtasa:onPoolEvictRequest(category, entityIds)`
- `gtasa:onPlayerProfileLoaded(player, profile)`
- `gtasa:onConfigChanged(key, newValue)`

**Parâmetros Configuráveis em Runtime (`gtasa_core` + comando `/gtasa set`):**
- `traffic_density` (`0.0`–`1.0`, padrão `1.0`)
- `ped_density` (`0.0`–`1.0`, padrão `1.0`)
- `angry_ped_chance` (`0.0`–`1.0`, padrão `0.35`)
- `angry_driver_chance` (`0.0`–`1.0`, padrão `0.30`)
- `keep_weapons_on_wasted` (`true`/`false`, padrão `false`)
- `friendly_fire` (`true`/`false`, padrão `true`)
- `enable_army_rhino` (`true`/`false`, padrão `true`)
- `minute_duration_ms` (`1000`–`60000`, padrão `60000`)
- `robbery_cooldown_sec` (`30`–`1800`, padrão `300`)

**Schema SQLite (`databases/gtasa_world.db`):**
- Tabela `players`: `account_key TEXT PRIMARY KEY`, `last_nick TEXT`, `x REAL`, `y REAL`, `z REAL`, `rot REAL`, `interior INTEGER`, `dimension INTEGER`, `money INTEGER`, `health REAL`, `armor REAL`, `skin INTEGER`, `weapons_json TEXT`, `deaths INTEGER`, `arrests INTEGER`, `crimes INTEGER`, `updated_at INTEGER`.
- Todas as queries usam placeholders parametrizados (`?`) via `dbQuery` / `dbExec` — zero interpolação de string em SQL.
- Identificação coop sem fricção: usa nome da conta MTA se logado; caso contrário usa `serial` do cliente (com fallback seguro em mocks). Primeiro acesso nasce em Grove Street `(2495.3, -1688.2, 13.5)` com `$500` e skin `0`.
- Autosave a cada 120s, em `onPlayerQuit`, compras e safehouses.

---

### 4.2 `gtasa_nav` (Prioridade 20)
Responsabilidade: carregar e consultar o grafo de navegação de veículos e pedestres no servidor (0 MB baixados pelo cliente).

**Formato do arquivo de grafo (`resources/[gtasa-world]/gtasa_nav/assets/nav_graph.dat`):**
- Texto compacto UTF-8 compatível com parser nativo Lua 5.1.5 (sem depender de `string.unpack` do Lua 5.3):
  - Linha 1: `GTASANAV 1`
  - Demais linhas: `T,id,x,y,z,lanes,speed,flags,n1;n2;n3` onde `T` é `V` (veículo) ou `P` (pedestre).
- Indexado em grid espacial `24×24` (células de `250m × 250m` cobrindo `-3000..+3000` em X e Y).
- Se `assets/nav_graph.dat` não existir ou estiver corrompido, carrega automaticamente o módulo embutido `server/s_fallback_graph.lua` (malha viária e calçadas jogáveis da região central de Los Santos) e registra aviso no log do servidor.

**Extrator CLI (`tools/extract_nodes.py`):**
- Argumentos: `--gta-dir <caminho>` (suporta auto-detecção ou caminho explícito no disco `D:`) e `--output <caminho>`.
- Abre `models/gta3.img` em modo **somente leitura**, lê o diretório IMG v2 (`VER2`), extrai os 64 arquivos `nodes0.dat`..`nodes63.dat` em memória, decodifica header, path nodes (veículo vs. ped), links e flags de emergência/rodovia, deduplica links inválidos e escreve `nav_graph.dat`.

**Exports Server:**
- `isLoaded()` → `boolean`
- `getStats()` → `{ vehicleNodes, pedNodes, cells, source }` (`source`: `"file"` ou `"fallback"`)
- `getNodeById(nodeType, nodeId)` → `node | nil`
- `findNearestNode(nodeType, x, y, z, maxRadius)` → `node | nil`
- `getNodesInRing(nodeType, x, y, z, minRadius, maxRadius, limit)` → `table` de nós
- `getNextNode(nodeType, currentNodeId, prevNodeId, preferredHeading)` → `node | nil`
- `findPath(nodeType, startNodeId, goalNodeId, maxSteps)` → `table` de `nodeId` (A* limitado por `maxSteps` para interceptação policial)

---

### 4.3 Orçamento Centralizado de Pools e Modelo Syncer

Limites rígidos do cliente GTA:SA: **140 peds** e **110 veículos** streamed in.

**Cotas seguras por cluster de jogadores (raio ~200m):**
| Categoria | Veículos (máx) | Peds (máx) | Prioridade |
| --- | --- | --- | --- |
| `traffic` | 35 | 35 (1 motorista/veículo) | 1 |
| `peds` | 0 | 35 | 1 |
| `police` | 12 | 24 | 10 (evicta civis distantes se necessário) |
| **Total NPCs** | **47** (de 110) | **94** (de 140) | — |
| **Reserva livre** | **63** (jogadores/estacionados) | **46** (jogadores/lojistas) | — |

**Histerese de ciclo de vida:**
- Spawn apenas no anel **80m a 160m** de um cluster de jogadores (evita spawn na frente da câmera).
- Despawn apenas quando a entidade está a **> 190m** de *todos* os jogadores (evita piscar/pop-out e vazamento de elementos órfãos).

**Divisão Servidor ↔ Cliente Syncer:**
- **Servidor:** reserva slot no `gtasa_core`, cria/destrói entidades, escolhe sequência curta de waypoints (`3–5` nós à frente), muda estado lógico (`cruise`, `flee`, `chase`, `combat`) e processa mortes/crimes.
- **Cliente Syncer (`isElementSyncer`):** recebe o pacote compacto de waypoints/estado via evento direcionado (`gtasa:npcSyncState`) e no timer/frame local aplica `setPedControlState` / `setPedAnalogControlState` / direção, redução em curvas, frenagem por obstáculo à frente e mira/tiro policial. Ao trocar o Syncer (`onElementStartSync`), o servidor reenvia o estado atual ao novo Syncer.

---

### 4.4 `gtasa_world` (Prioridade 10)
Responsabilidade: ambiente vivo, interiores compartilhados, lojas, Pay 'n' Spray, Wasted, Busted respawn e veículos estacionados.

- **Clima e Relógio:** ciclo contínuo sincronizado (`setMinuteDuration(60000)` configurável via `<settings>`), transição periódica de climas naturais por região.
- **Interiores (mesma `dimension = 0` para visibilidade coop):**
  - Entradas/saídas com markers amarelos e teleporte seguro (cooldown anti-loop de 1.5s).
  - **Ammu-Nation (LS, SF, LV):** catálogo fixo no servidor (Pistola 9mm, Desert Eagle, Shotgun, MP5, AK-47, M4, Sniper, Colete); servidor valida proximidade, ID do item e saldo via `adjustPlayerMoney`.
  - **Fast-Food (Burger Shot, Cluckin' Bell, Well Stacked Pizza):** combos com preços fixos no servidor que restauram vida até `100`.
  - **Safehouses (Grove Street, SF, LV):** entrar/sair, salvar perfil manualmente (`savePlayerProfile`) e trocar skin entre lista pré-validada.
- **Assalto a Lojas (Restaurantes e Ammu-Nation):**
  - Cada loja possui um **atendente NPC** no balcão (dentro da reserva livre de peds) e cooldown individual configurável (`robbery_cooldown_sec`, padrão `300s`).
  - O assalto inicia quando o jogador entra na loja e aponta arma para o atendente (detectado via `onClientPlayerTarget` + validação estrita no servidor de proximidade, interior, arma equipada e cooldown).
  - **Restaurantes (assalto padrão):** atendente levanta as mãos (`ROB_Bank` / `SHP_HandsUp_Scr`), preenche o saque em `6s` (`$250`–`$800` creditados via `adjustPlayerMoney`) e dispara `gtasa:onStoreRobberyStarted(player, storeId, "restaurant", x, y, z)` (`2★` no `gtasa_police`). Se o jogador sair da loja antes do fim, o saque é cancelado; se matar o atendente antes de concluir, libera saque reduzido (`$100`–`$250`) no caixa.
  - **Ammu-Nation (assalto de alto risco — fiel ao GTA:SA):** ao apontar arma ou atirar na Ammu-Nation, o atendente armado **revida com shotgun/pistola** (via Syncer em estado `combat`) e dispara `gtasa:onStoreRobberyStarted(player, storeId, "ammu_nation", x, y, z)` (`3★` no `gtasa_police`); neutralizar o atendente e interagir com o caixa em até `20s` rende `$600`–`$1500` antes de entrar em cooldown.
- **Pay 'n' Spray (LS, SF, LV e interior):**
  - Valida veículo presente, exclui veículos de emergência (`isEmergencyVehicle`), cobra `$100` via `adjustPlayerMoney`, repara veículo (`1000`), troca cor, aplica fade curto e dispara `gtasa:onPayNSprayUsed(vehicle, driver, occupants)`.
- **Wasted (Hospitais):**
  - Ao morrer (`onPlayerWasted`), exibe fade/texto "Wasted", cobra taxa hospitalar (`$100` via `chargeFee`), remove armas se setting `keep_weapons_on_wasted` for `false` (padrão `false`, fiel ao GTA:SA), dispara `gtasa:onPlayerWastedHandled(player)` e respawna no hospital mais próximo.
- **Busted Respawn:** expõe `triggerBustedRespawn(player, bailAmount)` para `gtasa_police`: exibe fade/texto "Busted", cobra fiança via `chargeFee`, remove armas e respawna na delegacia mais próxima.
- **Veículos Estacionados:** conjunto curado em pontos icônicos (Grove Street, delegacias, aeroportos) com respawn automático quando destruídos ou abandonados longe de jogadores.

**Exports Server:** `getNearestHospital(x, y, z)`, `getNearestPoliceStation(x, y, z)`, `triggerBustedRespawn(player, bailAmount)`, `isEmergencyVehicle(modelId)`, `getStoreRobberyState(storeId)`.
**Eventos Server emitidos:** `gtasa:onPayNSprayUsed(vehicle, driver, occupants)`, `gtasa:onPlayerWastedHandled(player)`, `gtasa:onStoreRobberyStarted(player, storeId, storeType, x, y, z)`.

---

### 4.5 `gtasa_traffic` (Prioridade 10)
Responsabilidade: tráfego de veículos civis com motoristas NPC.

- Tick periódico no servidor (1000ms) calcula clusters via `gtasa_core:getSpatialClusters`, despawna veículos > 190m de todos os jogadores e spawna novos em nós de veículo (`gtasa_nav:getNodesInRing`) respeitando a cota da categoria `"traffic"`.
- Seleção de modelos de veículos por região (LS, SF, LV, Countryside) com velocidades compatíveis com o atributo `speed` do nó.
- Quando um jogador rouba um carro do tráfego (`onVehicleEnter` como motorista), o veículo é promovido a veículo comum (liberado do slot `"traffic"` após um período, evitando despawn enquanto o jogador dirige); o ex-motorista NPC tem chance configurável (`angry_driver_chance`, padrão `30%`) de ficar **bravo e revidar com socos** (`fight_melee` via Syncer por até `30s` ou até o alvo afastar `> 45m`), enquanto os demais entram em fuga (`flee`).
- Responde a `gtasa:onPoolEvictRequest("traffic", entityIds)` despawnando os veículos/motoristas indicados.

**Exports Server:** `getActiveTrafficCount()`, `isTrafficVehicle(vehicle)`, `isTrafficPed(ped)`, `despawnTrafficEntity(entity)`.

---

### 4.6 `gtasa_peds` (Prioridade 10)
Responsabilidade: pedestres nas calçadas e reações ambientais.

- Tick periódico no servidor (1200ms) gerencia spawn/despawn de pedestres em nós `"ped"` no anel 80m–160m respeitando a cota `"peds"`.
- Skins variados por região (LS, SF, LV, Countryside).
- **Temperamento e revide corpo a corpo (`fight_melee`):** cada pedestre nasce com temperamento `"calm"` ou `"angry"` (probabilidade configurável via `angry_ped_chance`, padrão `35%`). Ao sofrer agressão corpo a corpo ou atropelamento leve sem morrer (`onPedDamage`), pedestres `"angry"` entram no estado `fight_melee` (perseguem o agressor a pé e desferem socos via Syncer com `setPedControlState("fire")` + aproximação, encerrando se o agressor morrer, fugir `> 45m` ou após timeout de `30s`), enquanto `"calm"` fogem (`flee`).
- **Reação de pânico (`triggerPanicAt(x, y, z, radius)`):** `gtasa_peds` detecta disparos e explosões de forma independente (sem depender de `gtasa_police`) e também expõe `triggerPanicAt` para chamadas externas; pedestres no raio recebem estado `flee` afastando-se da origem por 15–25s (exceto pedestres `"angry"` que já estejam em combate corpo a corpo colado ao agressor).
- Responde a `gtasa:onPoolEvictRequest("peds", entityIds)`.

**Exports Server:** `getActivePedCount()`, `isCivilianPed(ped)`, `triggerPanicAt(x, y, z, radius)`.

---

### 4.7 `gtasa_police` (Prioridade 10)
Responsabilidade: sistema completo de procurado (1–6 estrelas), cúmplices em veículos, escalada policial, perseguição, fuga e Busted.

**Regras de Crime e Escalada:**
| Evento / Crime | Estrelas mínimas / Delta | Cooldown |
| --- | --- | --- |
| Tiro em público perto de NPC/polícia | Mínimo `1★` | 8s |
| Roubo de veículo com motorista NPC / agressão a ped | Mínimo `1★` | 5s |
| Assalto a restaurante (`gtasa:onStoreRobberyStarted`, `"restaurant"`) | Mínimo `2★` | 5s |
| Assalto à Ammu-Nation (`gtasa:onStoreRobberyStarted`, `"ammu_nation"`) | Mínimo `3★` | 5s |
| Matar pedestre civil | Sobe para `2★` (ou acumula pontos para `3★`) | 2s |
| Matar policial / destruir viatura | Mínimo `3★` (+1★ a cada 3 policiais abatidos até `6★`) | 1s |
| Explosão grave em via pública | Mínimo `2★` (+1★ se já >= `2★` com cooldown) | 6s |

**Regra de Cúmplice (`Accomplice`):**
- **Entrada como passageiro:** ao entrar em veículo (`onPlayerVehicleEnter`), se qualquer ocupante já tem `wantedLevel > 0`, o novo ocupante recebe `math.max(seuWanted, maxWantedDoVeiculo)` imediatamente com notificação de cúmplice.
- **Crime de dentro do veículo:** sempre que qualquer ocupante (motorista ou passageiro em drive-by) tem o nível de procurado aumentado enquanto está no veículo, **todos os ocupantes** do veículo recebem o novo nível (`math.max`).
- **Pay 'n' Spray:** ao receber `gtasa:onPayNSprayUsed(vehicle, driver, occupants)`, limpa as estrelas de **todos os ocupantes** do veículo.
- **Saída do veículo:** após sair do veículo, cada jogador segue seu próprio ciclo independente de escalada/decaimento.

**Escalada de Forças Policiais (por estrela):**
| Estrelas | Força / Veículos | Máx. Viaturas (por alvo/cluster) | Armas dos NPCs |
| --- | --- | --- | --- |
| `1★` | LSPD / SFPD / LVPD / Ranger (por região) | 2 | Cacetete / Pistola 9mm |
| `2★` | Polícia regional | 3 | Pistola 9mm / Shotgun |
| `3★` | Polícia regional + interceptação em rota | 4 | Shotgun / MP5 |
| `4★` | SWAT (Enforcer + viaturas) | 6 | MP5 / M4 |
| `5★` | FBI (FBI Rancher) | 8 | M4 / MP5 |
| `6★` | Exército (Patriot / Barracks / Rhino opcional via setting) | 12 | M4 |

**Busted & Decaimento:**
- **Busted:** jogador com `>= 1★`, a pé ou em veículo com velocidade `< 5 km/h`, com policial vivo a `< 3.5m` e linha de visão por `2.5s` contínuos → chama `gtasa_world:triggerBustedRespawn(player, stars * 100)` e limpa estrelas.
- **Decaimento por fuga (fora de linha de visão de qualquer policial):** `1★`: 45s; `2★`: 75s; `3★+`: 150s por estrela (reduz 1 estrela por ciclo sem avistamento; qualquer novo avistamento/crime reinicia o cronômetro).

**Exports Server:** `getWantedLevel(player)`, `setWantedLevel(player, stars, reason)`, `addCrime(player, crimeType, metadata)`, `clearWantedLevel(player, reason)`, `isPolicePed(ped)`, `isPoliceVehicle(vehicle)`, `getActivePoliceCount()`.

---

### 4.8 Tratamento de Erros e Casos de Borda
- **Grafo ausente ou corrompido (`gtasa_nav`):** se `assets/nav_graph.dat` não existir, tiver header inválido ou 0 nós utilizáveis, ativa automaticamente `s_fallback_graph.lua` e registra aviso no log do servidor.
- **Desconexão no meio de perseguição/Busted:** `onPlayerQuit` cancela timers de Busted/fuga, libera slots de unidades policiais que não tenham outro alvo ativo e salva o perfil sem vazar elementos órfãos.
- **Troca de Syncer (`onElementStartSync`):** quando o Syncer de um NPC desconecta ou se afasta, o servidor reenvia o estado/waypoints atuais ao novo Syncer sem teleportar a entidade.
- **Falha no SQLite:** erros de I/O/query são registrados no log sem abortar o spawn do jogador, mantendo perfil em memória até a próxima tentativa de salvamento.
- **Validação de entrada cliente → servidor:** compras na Ammu-Nation, fast-food, assalto a lojas, Pay 'n' Spray e troca de skin na safehouse validam no servidor: existência do `itemId`/`skinId`/`storeId` em whitelist fixa, distância real ao marker/interior/atendente, arma equipada (no caso de assalto), cooldown ativo e saldo suficiente (nunca confiar em preço, saque ou coordenadas enviados pelo cliente).

---

### 4.9 Comandos Administrativos/Coop (`/gtasa`) e Glossário (`docs/COMMANDS.md`)
- **`docs/COMMANDS.md`** (linkado no `README.md`) consolida três seções prontas para consulta rápida:
  1. **Comandos nativos do MTA:SA (Servidor & Cliente):** `refresh`, `refreshall`, `start`/`stop`/`restart <resource>`, `debugscript 0..3`, `addaccount`, `/login`, `aclrequest list|allow|deny`, `start performancebrowser` / `ipb`, `openports`, `sinfo`, `status`, `shutdown`, `whois`, `kick`/`ban`.
  2. **Comandos de administração e tuning em tempo real (`/gtasa ...`):** protegidos por verificação de permissão Admin/ACL (`hasObjectPermissionTo` / `general.adminpanel` ou grupo `Admin`):
     - `/gtasa status` — exibe uso atual dos pools (veículos/peds por categoria), clusters ativos, origem do grafo (`file`/`fallback`) e unidades policiais ativas.
     - `/gtasa get [param]` e `/gtasa set <param> <valor>` — consulta e altera parâmetros em tempo real (`traffic_density`, `ped_density`, `angry_ped_chance`, `angry_driver_chance`, `keep_weapons_on_wasted`, `friendly_fire`, `enable_army_rhino`, `minute_duration_ms`, `robbery_cooldown_sec`).
     - `/gtasa wanted <jogador> <0-6>` — ajusta estrelas manualmente (chama `gtasa_police:setWantedLevel`).
     - `/gtasa weather <id>` e `/gtasa time <hora> <minuto>` — ajusta clima/horário do mundo imediatamente.
     - `/gtasa givemoney <jogador> <valor>` — ajusta saldo de jogador para testes/admin.
     - `/gtasa saveall` — força salvamento SQLite imediato de todos os jogadores conectados.
  3. **Comandos de jogador (coop):** `/salvar` (salva o perfil em safehouse), `/ajuda` (mostra atalhos de lojas, assalto, Pay 'n' Spray e mecânica de cúmplice).

---

## 5. Infraestrutura Local (Docker + Radmin VPN), Testes e `gauntlet-orca`

### 5.1 Docker & Radmin VPN
- `docker-compose.yml`:
  - `mta-server` (`ghcr.io/luminaire1337/mtasa-docker:latest`): portas `22003:22003/udp`, `22005:22005/tcp`, `22126:22126/udp` abertas em `0.0.0.0` para conexão direta via localhost e IP do Radmin VPN; volumes `./resources`, `./config`, `./databases`, `./http-cache`.
  - `lua-test` (`tests/Dockerfile`): imagem Alpine mínima com `lua5.1` (`5.1.5`), `luac5.1` e `luacheck` (`--std lua51`).
- `config/mtaserver.conf`: `<serverip></serverip>`, `<ase>0</ase>`, `<httpserver>1</httpserver>`, `<httpport>22005</httpport>`, autostart ordenado (`gtasa_core`, `gtasa_nav`, `gtasa_world`, `gtasa_traffic`, `gtasa_peds`, `gtasa_police`) e `performancebrowser` disponível para profiling.
- `README.md`: instruções exatas para subir o container, rodar `tools/extract_nodes.py` apontando para o GTA:SA no disco `D:`, liberar as 3 portas no Firewall do Windows para o Radmin VPN e operar `debugscript 3` / `refresh` / `restart` / `performancebrowser`.

### 5.2 Estratégia de TDD e Portão Nível 1
- **Test Harness Lua 5.1.5 (`tests/harness/`):** runner puro Lua 5.1.5 (`describe`/`it`/`assert`) + `mta_mock.lua` simulando elementos, posições, veículos, ocupantes, wanted level, eventos, timers, `setElementData` e banco SQLite em memória.
- **Portão Nível 1 (Coordenador):**
  1. `git status --short` (verificação de ownership) e `git diff --check`.
  2. `luac5.1 -p` em todos os arquivos `.lua` (via container `lua-test`).
  3. `python tools/validate_meta.py` (valida XML, nomes sem ponto, `<oop>false</oop>`, consistência de `cache="false"`, existência dos `src`, ausência de `.db` e existência dos `<export>`).
  4. `python -m unittest discover -s tests/python` (testes do extrator `extract_nodes.py` e do `validate_meta.py`).
  5. Suíte completa Lua 5.1.5 (`lua5.1 tests/run_tests.lua` via container `lua-test`).

### 5.3 Plano de Ondas para `gauntlet-orca`
- **Coordenador:** nunca edita código das tarefas; roda Portão Nível 1, monta contexto isolado para o Crítico, gere Nível 3 e faz `git add <caminhos>` + `git commit` seletivos.
- **Builder Workers (`--agent antigravity`):** TDD Red → Green com ownership estrito; tarefas diretas em `gemini-4-hydrogen-high` e tarefas complexas (`gtasa_nav` + extrator, `gtasa_traffic` Syncer, `gtasa_police` + cúmplices) em `gemini-4-argon-high`.
- **Crítico & Advisor (`--agent claude`, Claude Opus):** revisão adversarial somente leitura (sem justificativas do Builder), veredito binário `APROVADO` / `REPROVADO`.
- **Ondas (ownership 100% disjunto):**
  - **Onda 0 (Sequencial):** Infra Docker + `config/` + `tests/harness/` + `tools/validate_meta.py`.
  - **Onda 1 (Paralela — 2 workers):** `gtasa_core` **‖** `gtasa_nav` + `tools/extract_nodes.py`.
  - **Onda 2 (Paralela — 3 workers):** `gtasa_world` **‖** `gtasa_traffic` **‖** `gtasa_peds`.
  - **Onda 3 (Integração & Verificação Final):** `gtasa_police` → suíte de integração cross-resource (`tests/integration/`) → execução de `tools/extract_nodes.py` no `gta3.img` do disco `D:` → smoke test do container `mta-server` + `README.md` + `docs/COMMANDS.md`.
