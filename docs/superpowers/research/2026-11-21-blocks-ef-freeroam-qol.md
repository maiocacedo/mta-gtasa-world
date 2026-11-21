# Deep Research — Blocos E & F (`gtasa_freeroam` ModMenu Sandbox, Mapa+GPS, Customização, Skins, Stats, Superman & QoL)

**Data:** 2026-11-21  
**Escopo:** Bloco E (`E1`–`E7`) e Bloco F (`F1`–`F3`) do Handoff Playtest v2 (`docs/superpowers/handoff/2026-11-21-playtest-v2-handoff.md`)  
**Target Runtime:** MTA:SA 1.6.0 (`<oop>false</oop>`, `cache="false"` em `client`/`shared`, Strict Lua 5.1.5)

---

## 1. Visão Geral e Arquitetura Modular Recomendada (`gtasa_freeroam`)

Atualmente, `resources/[gtasa-world]/gtasa_freeroam/client/c_freeroam_ui.lua` concentra **1.306 linhas** (janela CEGUI de 5 abas + menu de controle `LB+RB` + mapa interativo `M` + proteção Godmode). Adicionar seletores RGB/tunagem, painel de Stats, Mapa de Localização com 49 POIs + GPS Waypoint, Voo Superman, Velocímetro, Câmera em 1ª Pessoa e Drive-By no mesmo arquivo o transformaria em um monólito de ~3.000 linhas, violando a diretriz de `AGENTS.md` (*"client/c_*.lua — UI, HUD, efeitos e loop de controle do Syncer; quebre features grandes em módulos focados"*).

### 1.1 Divisão de Arquivos Recomendada em `gtasa_freeroam`

Todos os scripts `client` e `shared` abaixo devem ser declarados em `resources/[gtasa-world]/gtasa_freeroam/meta.xml` com `cache="false"` para passar em `python tools/validate_meta.py`:

```xml
<meta>
    <info author="Equipe GTASA World" version="1.1.0" name="GTASA Freeroam ModMenu" type="script" />
    <min_mta_version both="1.6.0-9.22279.0" />
    <oop>false</oop>
    <download_priority_group>5</download_priority_group>

    <include resource="gtasa_core" />
    <include resource="gtasa_world" />
    <include resource="gtasa_police" />

    <file src="img/map.png" />

    <script src="shared/g_freeroam_data.lua" type="shared" cache="false" />
    <script src="server/s_freeroam_logic.lua" type="server" />
    <script src="server/s_main.lua" type="server" />

    <script src="client/c_freeroam_ui.lua" type="client" cache="false" />
    <script src="client/c_map_gps.lua" type="client" cache="false" />
    <script src="client/c_superman.lua" type="client" cache="false" />
    <script src="client/c_qol_hud.lua" type="client" cache="false" />
    <script src="client/c_firstperson.lua" type="client" cache="false" />
    <script src="client/c_driveby.lua" type="client" cache="false" />
</meta>
```

### 1.2 Responsabilidade de Cada Módulo e Estado Compartilhado no Cliente

Como todos os scripts `type="client"` do mesmo resource compartilham o mesmo ambiente Lua (`_G`) no cliente, recomenda-se uma tabela global de namespace interno `GtasaFreeroamClient = GtasaFreeroamClient or {}` declarada no topo de `c_freeroam_ui.lua` (e anotada com `-- luacheck: globals GtasaFreeroamClient`):

| Arquivo | Linhas Est. | Responsabilidade Única | Interfaces em `GtasaFreeroamClient` |
| --- | --- | --- | --- |
| `shared/g_freeroam_data.lua` | ~650 | Catálogos puros: veículos, 311 skins categorizadas, cores, rodas/upgrades (`1000..1193`), 20 stats + 4 presets, armas/veículos bloqueados de drive-by, POIs de fallback. | `GtasaFreeroamData` |
| `server/s_freeroam_logic.lua` | ~380 | Validadores puros (`validateVehicleColorRGB`, `validateVehicleUpgrade`, `validatePaintjob`, `validatePlateText`, `validatePedStat`, `validateStatPreset`, etc.), tracker FIFO e rate-limiter. | `GtasaFreeroamLogic` |
| `server/s_main.lua` | ~820 | Handlers remotos validados, fix de `teleportPlayerSafely`, fix de `setGravity` + `setPedGravity` em join/spawn, customização de veículos, stats, sync de Superman. | Eventos `gtasa:fr:*` |
| `client/c_freeroam_ui.lua` | ~1.050 | Janela CEGUI (`F1` / `/menu`), sub-painel/controles de customização de veículo e stats, e Trainer de Controle (`LB+RB` / `F2`). | `isMenuOpen()`, `isPadMenuOpen()`, `isAnyOverlayOpen()`, `setPadControlsLocked(bool)` |
| `client/c_map_gps.lua` | ~320 | Mapa de Localização (`M` / `LB+Back` / `/mapa`), listagem de 49 POIs por categoria + legenda, jogadores online com nomes e sistema de **Waypoint GPS** (`blip 41` + distância HUD + auto-remoção `< 20m`). | `toggleMap(forceState)`, `isMapOpen()`, `setWaypoint(x, y, label)`, `clearWaypoint()`, `getWaypoint()` |
| `client/c_superman.lua` | ~340 | Algoritmo completo de voo "Superman" baseado no `superman.zip` oficial (nado no ar, pitch/roll/yaw por matriz de câmera, proteção de queda e sync coop via `gtasa:superman`). | `toggleSuperman(forceState)`, `isSupermanActive()` |
| `client/c_qol_hud.lua` | ~140 | Velocímetro minimalista no canto inferior direito (`KM/H`, nome do veículo, barra de saúde `250..1000` e indicadores de farol/tranca) + barra discreta de dicas/GPS. | Renderização passiva em `onClientRender` |
| `client/c_firstperson.lua` | ~240 | Câmera em 1ª pessoa a pé e dirigindo (`F3` / `/fp`), ancorada no osso da cabeça (`getPedBonePosition(localPlayer, 8)`), rotação por mouse e analógico direito, alinhamento automático nas curvas do carro. | `toggleFirstPerson(forceState)`, `isFirstPersonActive()` |
| `client/c_driveby.lua` | ~260 | Drive-By para motorista e passageiros baseado no `realdriveby.zip` oficial (`mouse2` / `X` / `LB` no carro sem conflito com `LB+RB`), troca de arma (`Q`/`E`/scroll) e limitador de cadência. | `toggleDriveby()`, `isDrivebyActive()` |

---

## 2. Bloco E — Análise Técnica Detalhada e Soluções Verificadas

### E1 — Diagnóstico Completo e Correção do Teleporte

#### Causas-Raiz Verificadas no Código Atual
1. **Bug principal a pé (`resources/[gtasa-world]/gtasa_freeroam/server/s_main.lua:126`):**
   ```lua
   -- CODIGO ATUAL (BUGADO QUANDO JA ESTA NO INTERIOR 0):
   setElementInterior(player, targetInt, x, y, z)
   setElementDimension(player, targetDim)
   ```
   **Por que falha:** No MTA:SA 1.6, `setElementInterior(el, int, x, y, z)` ignora frequentemente os argumentos opcionais `x, y, z` quando `getElementInterior(el)` já é igual a `int` (ex.: jogador no mundo aberto `interior == 0` teleportando para outro ponto em `interior == 0`).
2. **Teleporte de motorista para amigo dentro de interior (`s_main.lua:109-121` e `478-481`):**
   - Se o jogador está dirigindo um veículo (`seat == 0`) e usa `"Ir ate Jogador"` para um amigo dentro de uma loja (`tInt > 0`, `z ~ 1001`), o código atual move o veículo inteiro para dentro do interior da Ammu-Nation/Binco!
   - Além disso, ao teleportar um veículo em movimento ou capotando, `teleportPlayerSafely` não zera a velocidade linear/angular nem nivela `rx, ry = 0, 0`.
3. **Auto-seleção na lista `"Jogadores Online (Ir ate Amigo)"` (`c_freeroam_ui.lua:125-131` e `s_main.lua:474`):**
   - `refreshOnlinePlayersGrid` inclui o próprio jogador (`"Nick (Voce)"`) na grade. Quando o jogador seleciona a própria linha e clica em `"Ir ate Jogador"`, o servidor cai em `if not isElement(target) or target == player` e exibe `"Jogador destino nao encontrado."`, dando a impressão de que o botão de teleporte está quebrado.
4. **Streaming de colisão a longa distância (LS ↔ LV/SF):**
   - Ao remover o teleporte do mapa (E2) e usar apenas a aba Teleporte (presets e amigos), os presets em `GtasaFreeroamData.TELEPORTS` já possuem coordenadas `z` exatas acima do solo (`13.8`, `484.0`, etc.). Porém, em saltos de > 2.000m, o cliente pode levar ~150–250ms para carregar a colisão (`.col`).

#### Implementação Corrigida Recomendada (`teleportPlayerSafely`)
```lua
local function teleportPlayerSafely(player, x, y, z, interior, dimension)
    local targetInt = tonumber(interior) or 0
    local targetDim = tonumber(dimension) or 0
    local veh = getPedOccupiedVehicle(player)

    -- Só leva o veículo junto se for motorista (seat 0) E o destino for no mundo aberto (interior 0)
    if isElement(veh) and getPedOccupiedVehicleSeat(player) == 0 and targetInt == 0 then
        local _, _, rz = getElementRotation(veh)
        setElementInterior(veh, targetInt)
        setElementDimension(veh, targetDim)
        setElementPosition(veh, x, y, z + 1.0)
        setElementRotation(veh, 0, 0, rz or 0)
        if type(setElementVelocity) == "function" then
            setElementVelocity(veh, 0, 0, 0)
        end
        if type(setElementAngularVelocity) == "function" then
            setElementAngularVelocity(veh, 0, 0, 0)
        end
        local occs = getVehicleOccupants(veh)
        if type(occs) == "table" then
            for _, occ in pairs(occs) do
                if isElement(occ) then
                    setElementInterior(occ, targetInt)
                    setElementDimension(occ, targetDim)
                    if type(setCameraInterior) == "function" and getElementType(occ) == "player" then
                        setCameraInterior(occ, targetInt)
                    end
                end
            end
        end
    else
        if isElement(veh) then
            removePedFromVehicle(player)
        end
        setElementInterior(player, targetInt)
        setElementDimension(player, targetDim)
        setElementPosition(player, x, y, z)
        if type(setElementVelocity) == "function" then
            setElementVelocity(player, 0, 0, 0)
        end
        if type(setCameraInterior) == "function" then
            setCameraInterior(player, targetInt)
        end
        if type(setCameraTarget) == "function" then
            setCameraTarget(player, player)
        end
    end
end
```
- No cliente (`c_freeroam_ui.lua`), filtrar `if not p.isSelf then ... end` na grade `"Jogadores Online (Ir ate Amigo)"` (ou exibir aviso amigável `"Voce ja e este jogador! Selecione um amigo online."` caso clique em si mesmo).

---

### E2 — Mapa de Localização (`M` / `LB+Back`) + Sistema de Waypoint (GPS)

#### 1. Como Fornecer os 49 POIs de `gtasa_world` ao Cliente sem Acoplamento Frágil
Em `resources/[gtasa-world]/gtasa_world/shared/g_world_data.lua`, já estão catalogados todos os **49 pontos de interesse** do servidor:
- `M.PAY_N_SPRAYS` (7 oficinas)
- `M.HOSPITALS` (6 hospitais)
- `M.POLICE_STATIONS` (5 delegacias)
- `M.INTERIORS` (31 interiores compartilhados):
  - `category == "ammu_nation"` (9 lojas)
  - `category == "clothes"` (14 lojas: Binco, Sub Urban, ProLaps, ZIP, Victim, Didier Sachs)
  - `category == "restaurant"` (5 fast-foods: Burger Shot, Cluckin' Bell, Well Stacked Pizza)
  - `category == "safehouse"` (3 safehouses: Grove Street LS, Doherty SF, Redsands LV)

**Mecanismo de compartilhamento desacoplado e compatível com `validate_meta.py`:**
1. Em `resources/[gtasa-world]/gtasa_world/shared/g_world_data.lua`, adicionar uma função global de nível 0 `function getWorldMapPOIs()` (e `M.getWorldMapPOIs = getWorldMapPOIs`) que constrói e retorna uma lista plana padronizada de 49 POIs:
   ```lua
   function getWorldMapPOIs()
       local list = {}
       for i = 1, #M.PAY_N_SPRAYS do
           local p = M.PAY_N_SPRAYS[i]
           list[#list + 1] = { id = p.id, name = p.name, category = "pay_n_spray", x = p.x, y = p.y, z = p.z }
       end
       for i = 1, #M.INTERIORS do
           local it = M.INTERIORS[i]
           local pos = it.enter
           list[#list + 1] = { id = it.id, name = it.name, category = it.category, x = pos.x, y = pos.y, z = pos.z }
       end
       for i = 1, #M.HOSPITALS do
           local h = M.HOSPITALS[i]
           list[#list + 1] = { id = h.id, name = h.name, category = "hospital", x = h.x, y = h.y, z = h.z }
       end
       for i = 1, #M.POLICE_STATIONS do
           local pd = M.POLICE_STATIONS[i]
           list[#list + 1] = { id = pd.id, name = pd.name, category = "police_station", x = pd.x, y = pd.y, z = pd.z }
       end
       return list
   end
   ```
2. Em `resources/[gtasa-world]/gtasa_world/meta.xml`, exportar:
   ```xml
   <export function="getWorldMapPOIs" type="shared" http="false" />
   ```
   *(Verificado em `tools/validate_meta.py:488-501`: um `<export type="shared">` é válido quando a função global existe em `scripts_by_side["shared"]`).*
3. Em `gtasa_freeroam/client/c_map_gps.lua`, carregar e fazer cache da lista uma única vez (em `onClientResourceStart` ou ao abrir o mapa se vazia) via `exports.gtasa_world:getWorldMapPOIs()`, mantendo um fallback enxuto em `GtasaFreeroamData.FALLBACK_MAP_POIS` caso `gtasa_world` não esteja ativo em testes isolados. Zero chamadas de export dentro de `onClientRender`!

#### 2. Renderização Limpa de Ícones, Legenda e Tooltip no Mapa (`c_map_gps.lua`)
Para evitar poluição visual com 49 nomes sobrepostos em Los Santos:
- **Paleta e Siglas por Categoria (7 categorias):**
  | Categoria | Label na Legenda | Sigla no Mapa | Cor RGB | Ícone Radar Nativo |
  | --- | --- | --- | --- | --- |
  | `pay_n_spray` | Pay 'n' Spray (7) | `P` | `255, 135, 45` (Laranja) | `63` |
  | `ammu_nation` | Ammu-Nation (9) | `A` | `240, 75, 75` (Vermelho) | `6` |
  | `clothes` | Lojas de Roupa CJ (14) | `R` | `195, 115, 255` (Roxo) | `45` |
  | `restaurant` | Fast-Food (5) | `F` | `255, 210, 60` (Amarelo) | `10` |
  | `safehouse` | Safehouses (3) | `S` | `75, 230, 105` (Verde) | `31` |
  | `hospital` | Hospitais (6) | `H` | `255, 115, 155` (Rosa/Cruz) | `22` |
  | `police_station` | Delegacias (5) | `D` | `75, 160, 255` (Azul) | `30` |
- **Caixa de Legenda Lateral:** desenhada à esquerda ou direita do quadrado do mapa (`dxDrawRectangle` + quadradinhos coloridos com a sigla e contagem), mais indicadores para `Voce (Verde)`, `Amigos Online (Ciano)` e `Waypoint GPS (Vermelho)`.
- **Tooltip Inteligente de Hover / Mira do Controle:** quando o cursor do mouse ou a mira do controle (`mapCrosshairX, mapCrosshairY`) estiver a `< 14px` de qualquer POI, destacar o ícone com borda branca e exibir no rodapé do mapa:  
  `[Categoria] Nome da Loja — Distância: 480m (Clique / [A] para marcar GPS)`.
- **Jogadores Online:** sempre renderizar quadrado `10x10` + nome (`getPlayerName(p)`) ao lado, em verde (`80, 255, 90`) para `localPlayer` e azul-ciano (`80, 195, 255`) para amigos.

#### 3. Fluxo Completo do Waypoint (GPS)
- **Marcar Waypoint:**
  - **Mouse:** Clique esquerdo dentro dos limites do mapa (`handleMapClick`, `button == "left"`). Se houver um POI a `< 14px` do clique, faz snap para `(poi.x, poi.y, poi.name)`; caso contrário, marca em `(wx, wy, "Destino Marcado")`.
  - **Controle / Teclado:** Pressionar `A` (`joy1`) ou `Enter` com o mapa aberto marca o Waypoint na posição da mira `(mapCrosshairX, mapCrosshairY)` (com snap automático se a mira estiver sobre um POI).
  - **Blip Nativo:** Destrói o blip anterior (se existir) e cria `waypointBlip = createBlip(wx, wy, 0, 41, 2, 255, 60, 60, 255, 0, 16383)` (ícone `41` = Bandeira/Alvo de Waypoint, visível no radar/minimapa e no `F11`).
- **Remover Waypoint:**
  - **Manual:** Botão direito do mouse dentro do mapa (`button == "right"`), ou botão **`X` no controle (`joy3`)**, ou tecla `Delete` / `C` limpa o Waypoint ativo (`destroyElement(waypointBlip)`). *(Se não houver waypoint ativo, botão direito fecha o mapa; `M`, `B` (`joy2`) ou `Backspace` sempre fecham o mapa mantendo o GPS ativo).*
  - **Automático ao chegar (`< 20m`):** No loop `onClientRender`, calcular a distância 2D entre `getElementPosition(localPlayer)` e `(waypoint.x, waypoint.y)`. Se `dist2D < 20.0`, destruir `waypointBlip`, limpar `waypointState` e exibir notificação na tela (`"[GPS] Voce chegou ao destino: " .. waypoint.label`).
- **HUD de Distância:** Enquanto `waypointState` estiver ativo e o mapa fechado, desenhar uma pílula discreta acima/ao lado do radar (ou na barra inferior esquerda):  
  `GPS: Pay 'n' Spray Idlewood — 345 m` (atualizada em tempo real).

---

### E3 — Personalização Completa de Veículos (Cores RGB, Rodas, Upgrades, Paintjob, Placa, Utilidades)

#### 1. Funções Nativas do MTA:SA 1.6 e Comportamento Verificado
Inspecionado em `freeroam.zip` (`fr_client.lua:1260-1625`, `remote_player_call_validation_server.lua:133-160`) e nos arquivos nativos `D:\JogosSTEAM\steamapps\common\Grand Theft Auto San Andreas\data\carmods.dat` e `data\maps\veh_mods\veh_mods.ide`:

- **Cores do Veículo (RGB Primária e Secundária):**
  - `getVehicleColor(veh, true)` retorna `r1, g1, b1, r2, g2, b2, r3, g3, b3, r4, g4, b4` (`0..255`).
  - `setVehicleColor(veh, r1, g1, b1, r2, g2, b2)` aplica RGB diretamente na cor primária e secundária no servidor, sincronizando para todos os jogadores.
- **Cor dos Faróis:**
  - `setVehicleHeadLightColor(veh, r, g, b)` (`0..255`, padrão branco `255, 255, 255`).
- **Upgrades Compatíveis vs. Rodas Universais:**
  - `getVehicleCompatibleUpgrades(veh)` (ou `getVehicleCompatibleUpgrades(veh, slot)`) retorna todos os IDs de upgrades (`1000..1193`) compatíveis com o modelo atual conforme `carmods.dat`.
  - `getVehicleUpgradeSlotName(slotOrUpgradeId)` retorna o nome do slot (`"Hood"`, `"Vent"`, `"Spoiler"`, `"Sideskirt"`, `"Front Bullbars"`, `"Rear Bullbars"`, `"Headlights"`, `"Roof"`, `"Nitro"`, `"Hydraulics"`, `"Stereo"`, `"Unknown"`, `"Wheels"`, `"Exhaust"`, `"Front Bumper"`, `"Rear Bumper"`, `"Misc"`).
  - **Catálogo completo de Rodas Universais (`veh_mods.ide`, slot 12 — todas as 17 rodas funcionam em qualquer carro de 4 rodas):**
    | ID | Modelo (`veh_mods.ide`) | Nome Amigável no ModMenu |
    | --- | --- | --- |
    | `1025` | `wheel_or1` | Offroad |
    | `1073` | `wheel_sr6` | Shadow |
    | `1074` | `wheel_sr3` | Mega |
    | `1075` | `wheel_sr2` | Rimshine |
    | `1076` | `wheel_lr4` | Wires |
    | `1077` | `wheel_lr1` | Classic |
    | `1078` | `wheel_lr3` | Twist |
    | `1079` | `wheel_sr1` | Cutter |
    | `1080` | `wheel_sr5` | Switch |
    | `1081` | `wheel_sr4` | Grove |
    | `1082` | `wheel_gn1` | Import |
    | `1083` | `wheel_lr2` | Dollar |
    | `1084` | `wheel_lr5` | Trance |
    | `1085` | `wheel_gn2` | Atomic |
    | `1096` | `wheel_gn3` | Ahab |
    | `1097` | `wheel_gn4` | Virtual |
    | `1098` | `wheel_gn5` | Access |
  - **Catálogo de Nitro (slot 8) e Hidráulica (slot 9):**
    - `1009` (`nto_b_s`) = Nitro 2x
    - `1008` (`nto_b_l`) = Nitro 5x
    - `1010` (`nto_b_tw`) = Nitro 10x
    - `1087` (`hydralics`) = Hidráulica
    - `1086` (`stereo`) = Som / Stereo Boost
- **Paintjob (`setVehiclePaintjob`):**
  - `setVehiclePaintjob(veh, pj)` onde `pj` ∈ `{0, 1, 2, 3}` (`0, 1, 2` são pinturas artísticas de carros tunáveis como Sultan, Elegy, Jester, Uranus, Flash, Stratum, Remington, Savanna, Blade, Slamvan, Broadway, Tornado, Camper; `3` remove o paintjob e volta à pintura lisa).
  - Dica técnica: ao aplicar paintjob `0..2`, definir a cor primária para branco (`255, 255, 255`) caso o carro esteja escuro garante que a arte do paintjob fique visível com as cores originais!
- **Placa Personalizada (`setVehiclePlateText`):**
  - `setVehiclePlateText(veh, text)` altera o texto da placa em tempo real no MTA:SA 1.6 (até 8 caracteres).
  - Validação server-side (`validatePlateText`): converter para `string.upper`, permitir apenas `A-Z`, `0-9`, espaço e hífen (`^[A-Z0-9 %-]+$`), comprimento `1..8`.
- **Controles de Utilidade do Veículo:**
  - **Faróis (`setVehicleOverrideLights`):** alternar entre `2` (Forçar Ligado) e `1` (Forçar Desligado) / `0` (Automático).
  - **Motor (`setVehicleEngineState`):** alternar `getVehicleEngineState(veh)` entre `true` e `false`.
  - **Portas (`setVehicleLocked`):** alternar `isVehicleLocked(veh)` entre `true` e `false`.
  - **Limpar Upgrades:** iterar sobre `getVehicleUpgrades(veh)` e chamar `removeVehicleUpgrade(veh, upgId)` em cada um (além de `setVehiclePaintjob(veh, 3)` opcional).

#### 2. Design de UI na Aba "Veículos" (Sem Poluir a Janela)
Dentro da aba `Veículos` (`668x365`), dividir ou adicionar um botão **"Personalizar / Tunar Carro Atual..."** (ou sub-abas dentro da aba `Veículos`: `"Spawnar Veiculo"` e `"Oficina / Tuning & Cores"`):
- **Sub-aba 1 — Spawnar Veículo & Ações Rápidas:** Grid de veículos por categoria + busca + botões rápidos (Spawnar, Reparar, Desvirar, Indestrutível, Limpar Carros).
- **Sub-aba 2 — Oficina / Tuning & Cores (opera no veículo atual do jogador):**
  - **Paleta de 12 Cores Rápidas** (Preto, Branco, Prata, Vermelho, Azul, Verde Grove, Amarelo, Laranja, Roxo, Rosa, Dourado, Azul Polícia) + inputs `R, G, B` (`0-255`) com botões `"Aplicar Cor 1"`, `"Aplicar Cor 2"`, `"Aplicar Cor Farol"`.
  - **Upgrades Dinâmicos do Carro Atual:** ComboBox de Slot (`Todos Compatíveis`, `Rodas (Universal)`, `Spoiler`, `Nitro`, `Hidraulica`, `Escapamento`, `Saia Lateral`, `Para-choques`, `Capo / Teto`) + GridList populado dinamicamente via `getVehicleCompatibleUpgrades(veh)` + `UNIVERSAL_WHEELS`, com botões `"Instalar Peca"`, `"Remover Peca"`, `"Limpar Todos Upgrades"`.
  - **Paintjob, Placa e Utilidades:** Botões `Paintjob 1`, `Paintjob 2`, `Paintjob 3`, `Sem Paintjob`, EditBox de Placa (`8 chars`) + botão `"Aplicar Placa"`, e botões toggle `"Farol ON/OFF"`, `"Motor ON/OFF"`, `"Trancar/Destrancar"`.
- **No Menu de Controle (`LB+RB`):** adicionar na Aba 1 (`Veículos`) itens rápidos para Cores Prontas, Rodas Populares, Nitro 2x/5x/10x, Hidráulica, Paintjobs `0..3`, Faróis, Motor, Trancar e Limpar Upgrades.

---

### E4 — Catálogo Completo de Skins Válidas (`freeroam.zip` → `data/skins.xml`)

#### Verificação Exata de IDs em `freeroam.zip/data/skins.xml`
A inspeção automatizada de `C:\Program Files (x86)\MTA San Andreas 1.6\server\mods\deathmatch\resources\[gameplay]\freeroam.zip` (`data/skins.xml`) revelou:
- Range total de IDs de skin no GTA:SA / MTA:SA 1.6: **`0` a `312`** (313 IDs possíveis).
- Quantidade de skins válidas presentes em `data/skins.xml`: **311 skins únicas**.
- **Únicos IDs ausentes/inválidos no MTA:SA 1.6 (`0..312`):** **`74`** e **`208`**!
- Nota sobre `GtasaFreeroamData.INVALID_SKINS` atual (`s_freeroam_logic.lua:31` e `test_freeroam.lua:89`):
  - O arquivo atual bloqueava `{3, 4, 5, 6, 8, 42, 65, 74, 86, 119, 149, 208, 273, 289}` (lista legada do SA-MP). No MTA:SA 1.6, as skins especiais de cutscene (`3, 4, 5, 6, 8, 42, 65, 86, 119, 149, 273, 289` — ex.: Big Bear, Suzy, Officer Sheriff, Cab Driver, etc.) funcionam nativamente e estão listadas em `data/skins.xml` com o comentário `<! -- NEW SPECIAL SKIN -->`.
  - Ao atualizar `GtasaFreeroamData.INVALID_SKINS = { [74] = true, [208] = true }`, todas as **311 skins válidas** do MTA:SA 1.6 ficam liberadas e o teste existente `assert_false(Logic.validateSkinId(74))` em `tests/gtasa_freeroam/test_freeroam.lua:89` **continua passando 100% sem quebrar nada**!

#### Organização Recomendada em 7 Categorias em `GtasaFreeroamData.SKINS`
Adicionar `GtasaFreeroamData.SKIN_CATEGORIES` e o campo `cat` em cada entrada de `GtasaFreeroamData.SKINS` (permitindo filtrar por categoria ou busca textual na aba Jogador):
1. **`"Historia e Especiais"`** (`0` CJ, `1` Truth, `2` Maccer, `265` Tenpenny, `266` Pulaski, `267` Hernandez, `268` Dwaine, `269` Big Smoke, `270` Sweet, `271` Ryder, `272` Forelli, `290` Rosenberg, `291` Kent Paul, `292` Cesar Vialpando, `293` OG Loc, `294` Woozie, `295` Mike Toreno, `296` Jizzy, `297` Madd Dogg, `298` Catalina, `299` Claude, `300..312`, `190..195` Namoradas do CJ).
2. **`"Gangues"`** (`102..104` Ballas, `105..107` Grove Street, `108..110` Vagos, `114..116` Aztecas, `173..175` Rifa, `117..120` Triads, `121..123` Da Nang Boys, `111..113` Mafia Russa, `124..127` Mafia Italiana, `100, 247, 248, 254` Bikers).
3. **`"Policia e Emergencia"`** (`280` LSPD, `281` SFPD, `282` LVPD, `283` Sheriff, `284` Moto Policia, `285` SWAT, `286` FBI, `287` Exercito, `288` Desert Sheriff, `3, 4` Deputy/Sheriff, `71, 163..166` Segurancas/Agentes, `274..276` Paramedicos, `277..279` Bombeiros).
4. **`"Servicos e Trabalhos"`** (`50, 268, 305` Mecanicos, `61` Piloto, `68` Padre, `70` Cientista, `11, 82..84, 171, 172` Cassino/Elvis, `16, 27, 153, 260` Construcao, `155, 167, 168, 205, 209` Fast-Food, `156, 176, 177` Barbeiros, `128, 133, 201, 202, 206` Caminhoneiros, `36, 189, 253, 255` Motoristas/Valet).
5. **`"Civis Masculinos"`** (Praia, Casuais, Esportistas, Interior/Country, Formais/Empresários, Idosos — todas as skins masculinas restantes de `skins.xml`).
6. **`"Civis Femininos"`** (Praia, Casuais, Formais/Ricas, Esportistas, Interior/Country — todas as skins femininas de `skins.xml`).
7. **`"Curiosos e Variados"`** (`49` Ninja Sensei, `80, 81` Boxeadores, `137` Boxhead, `167` Fantasia Frango, `264` Palhaco, `217` Staff/Admin, `252` Naked Valet, `77..79, 134..136, 200, 212, 213, 230` Mendigos/Weirdos).

---

### E5 — Stats do Jogador (`setPedStat`) + Presets Rápidos + Persistência SQLite

#### 1. Tabela de Stats Verificada (`freeroam.zip/data/stats.xml` + `GTA:SA/data/statdisp.dat`)
Todos os stats abaixo usam a escala inteira **`0` a `1000`** via `setPedStat(player, statId, value)` no servidor:

| Stat ID | Nome Nativo (`statdisp.dat`) | Nome no ModMenu | Efeito no Gameplay (GTA:SA / MTA:SA) |
| --- | --- | --- | --- |
| `21` | `FAT` | Gordura (Fat) | Altera morfologia corporal do CJ (skin 0) e postura de corrida. |
| `22` | `STAMINA` | Fôlego / Stamina | Duração de sprint/nado/pedal antes de cansar. |
| `23` | `BODY_MUSCLE` | Músculo (Muscle) | Altera massa muscular visível do CJ (skin 0) e dano melee. |
| `24` | `MAX_HEALTH` | Vida Máxima (Max Health) | Padrão `569` = `100 HP`. Em `1000`, a barra de vida suporta **`200 HP`**! |
| `225` | `UNDERWATER_STAMINA` | Capacidade Pulmonar | Tempo de mergulho embaixo d'água sem perder vida. |
| `69` | `WEAPONTYPE_PISTOL_SKILL` | Skill: Pistola 9mm | Em `1000` (Hitman): **Duas Pistolas (Dual Wield)** + trava de mira rápida. |
| `70` | `WEAPONTYPE_PISTOL_SILENCED_SKILL` | Skill: Pistola Silenciada | Em `1000` (Hitman): andar mirando + precisão e cadência máximas. |
| `71` | `WEAPONTYPE_DESERT_EAGLE_SKILL` | Skill: Desert Eagle | Em `1000` (Hitman): andar mirando + recarga e cadência rápidas. |
| `72` | `WEAPONTYPE_SHOTGUN_SKILL` | Skill: Shotgun | Em `1000` (Hitman): andar mirando + cadência máxima. |
| `73` | `WEAPONTYPE_SAWNOFF_SHOTGUN_SKILL` | Skill: Sawn-off Shotgun | Em `1000` (Hitman): **Duas Sawn-offs (4 tiros seguidos)**. |
| `74` | `WEAPONTYPE_SPAS12_SHOTGUN_SKILL` | Skill: Combat Shotgun | Em `1000` (Hitman): andar atirando com máxima cadência. |
| `75` | `WEAPONTYPE_MICRO_UZI_SKILL` | Skill: Micro Uzi / Tec-9 | Em `1000` (Hitman): **Duas Uzis / Duas Tec-9 (Dual Wield)**. |
| `76` | `WEAPONTYPE_MP5_SKILL` | Skill: MP5 | Em `1000` (Hitman): movimentação livre mirando + precisão máxima. |
| `77` | `WEAPONTYPE_AK47_SKILL` | Skill: AK-47 | Em `1000` (Hitman): movimentação livre mirando + menor recuo. |
| `78` | `WEAPONTYPE_M4_SKILL` | Skill: M4 | Em `1000` (Hitman): movimentação livre mirando + alcance/precisão. |
| `79` | `WEAPONTYPE_SNIPERRIFLE_SKILL` | Skill: Sniper Rifle | Em `1000` (Hitman): movimentação mirando + recarga rápida. |
| `160` | `DRIVING_SKILL` | Skill: Direção (Carro) | Estabilidade de curvas e controle de derrapagem. |
| `223` | `FLYING_SKILL` | Skill: Pilotagem (Avião/Heli) | Estabilidade de voo. |
| `229` | `BIKE_SKILL` | Skill: Moto (Bike) | Reduz drasticamente a chance de cair da moto em batidas. |
| `230` | `CYCLE_SKILL` | Skill: Bicicleta (Cycling) | Permite dar Bunnyhop muito mais alto de BMX/Mountain Bike. |

#### 2. Regra Especial para `Max Health (24)` e Botão `"Vida/Colete"`
No GTA:SA, a relação entre o stat `24` (`0..1000`) e o HP máximo real do ped é:
- `stat24 = 569` → `100 HP` (padrão inicial do GTA:SA).
- `stat24 = 1000` → `200 HP` (barra de vida máxima completa).
- Fórmula de conversão pura para `GtasaFreeroamLogic.computeMaxHealthForStat(stat24)`:
  ```lua
  function M.computeMaxHealthForStat(stat24)
      local val = math.max(0, math.min(1000, tonumber(stat24) or 569))
      if val <= 569 then
          return 100
      end
      return math.floor(100 + ((val - 569) / (1000 - 569)) * 100 + 0.5)
  end
  ```
- Quando o jogador define `stat 24` (ou usa um preset com `Max Health = 1000`), o servidor deve chamar `setPedStat(player, 24, val)` **e** atualizar `setElementHealth(player, M.computeMaxHealthForStat(val))` (e na ação `"heal"`, restaurar `setElementHealth(player, 200)` — o MTA limita automaticamente ao máximo permitido pelo stat `24` atual!).

#### 3. Presets Rápidos (`GtasaFreeroamData.STAT_PRESETS`)
- **`"cj_muscular"` ("CJ Bombado"):** `{ [23] = 1000, [21] = 0, [22] = 1000, [24] = 1000 }` + `heal = 200`
- **`"cj_fat"` ("CJ Gordo"):** `{ [21] = 1000, [23] = 0 }`
- **`"cj_skinny"` ("CJ Magro"):** `{ [21] = 0, [23] = 0, [22] = 500 }`
- **`"all_hitman"` ("Todas Skills Hitman / Max"):** `{ [22] = 1000, [24] = 1000, [225] = 1000, [69] = 1000, [70] = 1000, [71] = 1000, [72] = 1000, [73] = 1000, [74] = 1000, [75] = 1000, [76] = 1000, [77] = 1000, [78] = 1000, [79] = 1000, [160] = 1000, [223] = 1000, [229] = 1000, [230] = 1000 }` + `heal = 200`

#### 4. Persistência Opcional de `stats_json` em `gtasa_core` (Atenção ao Impacto em `test_core.lua`)
Em `resources/[gtasa-world]/gtasa_core/server/s_profile_logic.lua` e `s_main.lua`:
- A migração de banco segue exatamente o padrão de `clothes_json` em `migratePlayersTableSchema()` (`s_main.lua:63-85`):
  ```lua
  if not hasStats then
      dbExec(dbConn, "ALTER TABLE players ADD COLUMN stats_json TEXT DEFAULT '{}'")
  end
  ```
- **Ponto de atenção crítico para os testes:** `tests/gtasa_core/test_core.lua:512` testa explicitamente `assert_eq(#params, 18)` no retorno de `Profile.buildSaveParams(...)`, e `gtasa_core/server/s_main.lua:596` chama `unpack(params, 1, 18)`.
  - Se `stats_json` for adicionado como 19ª coluna em `COLUMNS` / `CREATE_TABLE_SQL` / `UPSERT_PLAYER_SQL` / `buildSaveParams`, é obrigatório atualizar `s_main.lua:596` para `unpack(params, 1, 19)` e `test_core.lua:512` para `assert_eq(#params, 19)` (adicionando teste de `encodeStatsJson`/`decodeStatsJson`).
  - As funções `encodeStatsJson(statsMap)` e `decodeStatsJson(jsonStr)` devem serializar pares `"statId":valor` ordenados numericamente (ex.: `'{"21":0,"23":1000,"24":1000}'`) e validar `0 <= valor <= 1000`.
  - Em `applyProfileToPlayer(player, profile)`, aplicar `setPedStat(player, statId, val)` **antes** de `setElementHealth(player, ...)` para que um jogador salvo com `stat 24 = 1000` e `health = 200` receba os `200 HP` completos ao spawnar!

---

### E6 — Modo Voar "Superman" (`gtasa_freeroam/client/c_superman.lua`)

#### 1. Algoritmo Real Extraído de `superman.zip` (`CHandleSuperman.lua` + `CSupermanConfig.lua` + `SHandleSuperman.lua`)
O resource oficial `superman.zip` do MTA:SA 1.6 funciona com o seguinte pipeline físico e visual em `onClientRender`:

- **Constantes de Voo Verificadas (`CSupermanConfig.lua`):**
  - `MAX_SPEED = 2.5`, `EXTRA_SPEED_FACTOR = 2.6` (segurando `sprint` → vel máx `6.5`), `LOW_SPEED_FACTOR = 0.40` (segurando `walk` → vel máx `1.0`).
  - `ACCELERATION = 0.035`, `EXTRA_ACCELERATION_FACTOR = 1.8`, `LOW_ACCELERATION_FACTOR = 0.85`.
  - `MAX_ANGLE_SPEED = 6` (graus máx de curva 2D por frame), `MAX_Y_ROTATION = 70` (roll/inclinação lateral máx em curvas), `ROTATION_Y_SPEED = 3.8`.
  - `TAKEOFF_VELOCITY = 1.75`, `TAKEOFF_FLIGHT_DELAY = 750` (ou `100ms` ao ativar por duplo-pulo no ar).
  - `LANDING_DISTANCE = 3.2`, `GROUND_ZERO_TOLERANCE = 0.18`.
  - **Animações:**
    - Em movimento (`speed >= ZERO_TOLERANCE`): bloco `"swim"`, anim `"Swim_Dive_Under"`, `time = -1, loop = false, updatePosition = true, interruptable = false`.
    - Parado/Flutuando no ar (`speed < ZERO_TOLERANCE`): bloco `"cop_ambient"`, anim `"Coplook_loop"`, `time = -1, loop = true, updatePosition = false, interruptable = false`.
- **Física e Direção 3D (`onClientRenderSupermanProcessControls`):**
  1. Lê `forwards`/`backwards` (`Direction.y = 1 / -1`) e `left`/`right` (`Direction.x = 1 / -1`).
     - *Melhoria Sandbox QoL:* permitir também `jump` (`Espaço` / `X`/`A`) para subir verticalmente e `crouch` (`C` / `L3`) para descer verticalmente mesmo quando parado!
  2. Obtém o vetor unitário da câmera `SightDirection` a partir de `getCameraMatrix()` (invertendo se `getPedControlState(localPlayer, "look_behind")`).
  3. Quando o jogador está voando parado ou desacelerando (`DirectionModule == 0`), define `setGravity(0)` localmente no cliente para flutuar sem cair! Quando em movimento, restaura `setGravity(activeWorldGravity)`.
  4. Combina `SightDirection` com `Direction` (`vx = Sight.x * Dir.y - Sight.y * Dir.x`, `vy = Sight.x * Dir.x + Sight.y * Dir.y`, `vz = Sight.z * Dir.y`), suaviza a mudança de ângulo horizontal em até `MAX_ANGLE_SPEED = 6°/frame` e aplica `setElementVelocity(localPlayer, vx, vy, vz)`.
- **Rotação 3D (Pitch, Roll, Yaw) e Pouso (`onClientRenderSupermanProcessFlight`):**
  - Executado para **todos os jogadores streamed-in** que estão com voo ativo (`getElementData(p, "gtasa:superman") == true`):
  - **Colisão:** `setElementCollisionsEnabled(p, p == localPlayer)` (evita que jogadores remotos voando empurrem carros/jogadores por desync, mantendo colisão ativa no `localPlayer`).
  - **Detecção de solo:** `processLineOfSight(px, py, baseZ, px, py, baseZ - 4.2, true, true, true, true, true, false, false, false)`.
    - Se `distanceToGround < 0.18` (tocou o chão), encerra o voo (`restorePlayerFromSuperman`), limpa animação, zera rotação X/Y e restaura `setGravity(activeWorldGravity)`.
    - Se `distanceToGround < 3.2` (aproximação de pouso), interpola o pitch: `Rotation.x = -(85 - (distanceToGround * 85 / 3.2)) - 40`.
    - Caso contrário, em voo livre:
      - `Rotation.z` (Yaw) a partir de `atan(vel.x / vel.y)` (ou da direção da câmera quando flutuando parado).
      - `Rotation.x` (Pitch) = `-math.deg(vel.z / speed * 1.2) - 40` (`-40°` compensa a inclinação nativa da animação `Swim_Dive_Under`).
      - `Rotation.y` (Roll/Bank) = `-diffAngle * 70 / 6`, suavizado em `3.8°/frame` para o personagem inclinar o corpo lateralmente ao fazer curvas no ar!

#### 2. Sincronização Coop Segura e Integração com ModMenu / Controle / Duplo-Pulo
- **Ativação:**
  1. **ModMenu (`F1`) → Aba `Caos / Extras`:** CheckBox `"Modo Voar Superman (Duplo Pulo no Ar)"` + botão `"Decolar Superman Agora"`.
  2. **Menu de Controle (`LB+RB` / `F2`) → Aba 5 (`Caos / Extras`):** item `"[CAOS] Modo Voar Superman (ON/OFF)"`.
  3. **Duplo-Pulo no Ar:** Quando a permissão/modo Superman do jogador estiver habilitada (ou ao pressionar a tecla `jump` enquanto `getPedSimplestTask(localPlayer) == "TASK_SIMPLE_IN_AIR"` e não estiver de Jetpack/Paraquedas), impulsiona com `setElementVelocity(localPlayer, 0, 0, 1.75)` e inicia o voo após `100ms`!
- **Sincronização Server-Side (`gtasa_freeroam/server/s_main.lua`):**
  - Evento remoto `gtasa:fr:setSuperman(isFlying)`:
    - Se `isFlying == true`: se o jogador estiver com Jetpack (`isPedWearingJetpack(player)`), remove o Jetpack; se estiver em veículo ou interior `~= 0`, rejeita. Define `setElementData(player, "gtasa:superman", true)`.
    - Se `isFlying == false`: define `setElementData(player, "gtasa:superman", false)`.
  - Proteções de servidor idênticas ao `SHandleSuperman.lua`:
    - `onPlayerStealthKill`: se `getElementData(source, "gtasa:superman") == true`, `cancelEvent()`.
    - `onPlayerVehicleEnter`: se `getElementData(source, "gtasa:superman") == true`, `removePedFromVehicle(source)` (evita o glitch clássico do MTA onde entrar em veículo durante animação de nado lança o carro do amigo para o espaço).
    - `onPlayerWasted`: limpa `setElementData(source, "gtasa:superman", false)`.
  - Proteção de dano no cliente: cancelar `onClientPlayerDamage` enquanto `isSupermanFlying` for `true` **e** durante uma janela de graça de `1.500ms` após o pouso (`lastLandingTick`).

---

### E7 — Correção Completa da Gravidade no Jogador

#### Causa-Raiz Verificada
Em `resources/[gtasa-world]/gtasa_freeroam/server/s_main.lua:585-587`:
```lua
if type(setGravity) == "function" then
    setGravity(g)
end
```
No MTA:SA 1.6, `setGravity(g)` altera apenas a gravidade global do mundo (aplicada a veículos e objetos), mas **a gravidade física dos jogadores/peds é controlada individualmente por `setPedGravity(ped, g)`** (confirmado em `freeroam.zip/fr_server.lua:2346-2355`, que usa `setPedGravity(player, grav)`).

#### Correção Completa Server + Client
1. Em `gtasa_freeroam/server/s_main.lua`:
   - Manter `local currentWorldGravity = (type(getGravity) == "function" and getGravity()) or GtasaFreeroamData.DEFAULT_GRAVITY`.
   - Criar helper `applyGravityToAllPlayers(g)`:
     ```lua
     local function applyGravityToPlayer(player, g)
         if isElement(player) and getElementType(player) == "player" then
             if type(setPedGravity) == "function" then
                 setPedGravity(player, g)
             end
         end
     end

     local function applyWorldGravity(g)
         currentWorldGravity = g
         if type(setGravity) == "function" then
             setGravity(g)
         end
         setElementData(resourceRoot, "gtasa:gravity", g)
         local players = getElementsByType("player")
         for i = 1, #players do
             applyGravityToPlayer(players[i], g)
         end
         triggerClientEvent(root, "gtasa:fr:syncGravity", resourceRoot, g)
     end
     ```
2. **Persistência de Sessão em `onPlayerJoin` e `onPlayerSpawn`:**
   - Registrar em `gtasa_freeroam/server/s_main.lua`:
     - `addEventHandler("onPlayerJoin", root, ...)` → `applyGravityToPlayer(source, currentWorldGravity)`
     - `addEventHandler("onPlayerSpawn", root, ...)` → `applyGravityToPlayer(source, currentWorldGravity)` (garante que após morrer/Wasted e respawnar via `spawnPlayer` no `gtasa_world` ou `gtasa_core`, o jogador mantenha a gravidade lunar/personalizada ativa!).
3. **Sincronização no Cliente (`gtasa:fr:syncGravity`):**
   - No cliente, escutar `gtasa:fr:syncGravity(g)` e chamar `setGravity(g)` local + atualizar `GtasaFreeroamClient.worldGravity = g` (usado pelo `c_superman.lua` ao restaurar a gravidade após o voo!).

---

## 3. Bloco F — Análise Técnica Detalhada (QoL Veículos e Jogador)

### F1 — Velocímetro Minimalista (`gtasa_freeroam/client/c_qol_hud.lua`)

Baseado na fórmula oficial de `speedometer.zip` (`client.lua:7-8, 25-31`):
- **Quando exibir:** Apenas quando `local veh = getPedOccupiedVehicle(localPlayer)` existir (`isElement(veh)`), o jogador estiver vivo (`not isPedDead(localPlayer)`) e o Mapa Interativo (`M`) não estiver cobrindo a tela.
- **Cálculo de Velocidade (`KM/H`):**
  ```lua
  local vx, vy, vz = getElementVelocity(veh)
  local speedKmh = math.floor(math.sqrt(vx * vx + vy * vy + vz * vz) * 180.0 + 0.5)
  ```
- **Nome do Veículo:**
  ```lua
  local vehName = (type(getVehicleName) == "function" and getVehicleName(veh)) or "Veiculo"
  ```
- **Barra de Integridade / Saúde do Veículo (`250..1000`):**
  - No GTA:SA, `1000` é 100% intacto e `250` é o limiar em que o motor pega fogo.
  - `local health = getElementHealth(veh) or 1000`
  - `local hpRatio = math.max(0.0, math.min(1.0, (health - 250.0) / 750.0))`
  - Cor da barra:
    - Se `isVehicleDamageProof(veh)` for `true`: Azul-Dourado (`90, 210, 255`) com tag `[INDESTRUTIVEL]`.
    - Se `hpRatio > 0.60`: Verde (`80, 225, 110`).
    - Se `hpRatio > 0.30`: Amarelo/Laranja (`245, 190, 50`).
    - Se `hpRatio <= 0.30`: Vermelho Alerta (`235, 65, 65`).
- **Layout Minimalista (Canto Inferior Direito):**
  - Caixa compacta (`176x64 px` em `sw - 194, sh - 84`), fundo escuro translúcido `tocolor(14, 16, 22, 195)`, velocidade em destaque (`"142"`, fonte `1.65 "default-bold"`), sufixo `"KM/H"`, nome do modelo à esquerda/topo e barra de integridade de `6px` na base.

---

### F2 — Câmera em Primeira Pessoa A Pé e Dirigindo (`gtasa_freeroam/client/c_firstperson.lua`)

#### 1. Ancoragem no Osso da Cabeça e Cálculo de Matriz (`onClientPreRender`)
- **Atalho de Toggle:** Tecla **`F3`** (e comando `/fp`, além de item na aba `Caos / Extras` do `F1` e do menu de controle `LB+RB`).
- **Posição da Cabeça:**
  - `local bx, by, bz = getPedBonePosition(localPlayer, 8)` (`8 = BONE_HEAD`).
  - **Offset Anti-Clipping:** avançar a câmera `+0.14m` a pé (ou `+0.10m` no veículo) na direção horizontal do vetor de visão (`forwardX, forwardY`) e `+0.05m` em `Z`, evitando que o near-plane da câmera atravesse o interior da malha da cabeça/óculos/chapéu do CJ.
- **Controle de Rotação (Mouse + Analógico Direito do Controle):**
  - **Mouse (`onClientCursorMove`):**
    - Ignorar quando `isCursorShowing()` for `true` (menus abertos).
    - Converter o deslocamento relativo ao centro `(0.5, 0.5)`:
      ```lua
      local dx = (cursorRelX - 0.5) * 180.0 * MOUSE_SENSITIVITY
      local dy = (cursorRelY - 0.5) * 180.0 * MOUSE_SENSITIVITY
      ```
  - **Controle (`getAnalogControlState` em `onClientPreRender` com `dtMs`):**
    - Ler `look_right` / `look_left` e `look_up` / `look_down` (com deadzone `0.15`), acumulando `yaw` e `pitch` a `140°/s`.
- **Comportamento A Pé vs. Dirigindo Veículo:**
  1. **A Pé (`not isElement(veh)`):**
     - `fpYaw` livre (`0..360°`), `fpPitch` limitado a `[-75°, +75°]`.
     - Sincronizar `setPedCameraRotation(localPlayer, (360 - fpYaw) % 360)` (e `setElementRotation(localPlayer, 0, 0, fpYaw)` quando mirando/atirando) para que o movimento com `W` / analógico esquerdo e a mira da arma sigam exatamente o eixo da câmera em 1ª pessoa!
  2. **Dentro de Veículo (`isElement(veh)`):**
     - Manter o yaw relativo ao veículo (`fpRelYaw` em `[-150°, +150°]`, `fpPitch` em `[-45°, +55°]`).
     - A cada frame em `onClientPreRender`, ler `local vrx, vry, vrz = getElementRotation(veh)`.
     - O yaw final no mundo é `worldYaw = (vrz + fpRelYaw) % 360` e o pitch final soma a inclinação longitudinal da rampa/ladeira (`worldPitch = fpPitch + vrx`). Assim, **ao fazer uma curva com o carro, a câmera vira junto com o capô naturalmente**!
     - **Auto-centralização suave ao dirigir:** se o motorista não mexer no mouse/analógico direito por `> 1.500ms` e o veículo estiver em movimento (`> 12 km/h`) sem estar em modo drive-by, interpolar `fpRelYaw` suavemente de volta para `0°` (olhando para o para-brisa).
- **Desativação / Suspensão Segura e Restauração:**
  - Ao desligar a 1ª pessoa (`F3`), morrer (`onClientPlayerWasted`) ou parar o resource (`onClientResourceStop`): remover `onClientPreRender` e chamar `setCameraTarget(localPlayer)` para devolver o controle à câmera 3ª pessoa nativa do GTA:SA.
  - Se o jogador ativar o Voo Superman (E6) ou abrir o Mapa (`M`), suspender/restaurar automaticamente para não conflitar com `getCameraMatrix` do Superman.

---

### F3 — Drive-By para Jogadores (`gtasa_freeroam/client/c_driveby.lua`)

#### 1. Algoritmo Real Extraído de `realdriveby.zip` (`driveby_client.lua`)
Inspecionado em `C:\Program Files (x86)\MTA San Andreas 1.6\server\mods\deathmatch\resources\[gameplay]\realdriveby.zip`:

- **Armas Permitidas por Assento (`GtasaFreeroamData.DRIVEBY`):**
  - **Motorista (`seat == 0`):** `{ [22] = true, [23] = true, [24] = true, [28] = true, [29] = true, [32] = true }` (Pistola 9mm, Silenciada, Desert Eagle, Micro Uzi, MP5, Tec-9 — prioridade automática para o slot 4 de SMGs ao ativar!).
  - **Passageiro (`seat > 0`):** `{ [22] = true, [23] = true, [24] = true, [25] = true, [26] = true, [27] = true, [28] = true, [29] = true, [30] = true, [31] = true, [32] = true, [33] = true }` (Pistolas, Shotguns, SMGs, AK-47, M4, Country Rifle).
- **Veículos Bloqueados (`DRIVEBY_BLOCKED_VEHICLES`):**
  - Tanques/Blindados (`432` Rhino, `601` SWAT), Ônibus (`431, 437`), Bicicletas (`481` BMX, `509` Bike, `510` Mountain Bike), todos os Aviões, Helicópteros, Barcos, Trens e Trailers (lista completa de `realdriveby.zip/driveby_server.lua:5`, corrigindo o typo `570472` do zip oficial para `570, 472`).
  - Carros, caminhonetes, caminhões, quadriciclos (`471`) e motos (`522, 461, 468, 463, 521, 581, 462`) **permitem** drive-by!
- **Ciclo de Vida do Drive-By no Cliente:**
  1. **Ao entrar no veículo (`onClientPlayerVehicleEnter`):** define `setPedWeaponSlot(localPlayer, 0)` e `exitingVehicle = false`.
  2. **Ao alternar Drive-By (`toggleDriveby`):**
     - Se não está em drive-by (`not isPedDoingGangDriveby(localPlayer)`):
       - Busca a última arma válida usada ou a primeira arma compatível com o assento atual (`seat == 0` vs `seat > 0`) que tenha `getPedTotalAmmo(localPlayer, slot) > 0` (priorizando `slot == 4` SMG).
       - Chama `setPedDoingGangDriveby(localPlayer, true)` e `setPedWeaponSlot(localPlayer, targetSlot)`.
       - Desabilita controles que conflitam com o modo gang drive-by do GTA:SA (herança do PS2 onde olhar para os lados acelera/freia):
         ```lua
         toggleControl("vehicle_look_left", false)
         toggleControl("vehicle_look_right", false)
         toggleControl("vehicle_secondary_fire", false)
         ```
       - Ativa o limitador de cadência (`SHOT_DELAY_MS = { [22] = 300, [23] = 300, [24] = 800, [26] = 700, [27] = 330 }`) para evitar que Desert Eagle/Shotgun disparem na velocidade de submetralhadora.
     - Se já está em drive-by:
       - Chama `setPedDoingGangDriveby(localPlayer, false)` e `setPedWeaponSlot(localPlayer, 0)`.
       - Restaura `toggleControl("vehicle_look_left", true)`, `toggleControl("vehicle_look_right", true)`, `toggleControl("vehicle_secondary_fire", true)` e `toggleControl("vehicle_fire", true)`.
  3. **Proteção contra Instant-Eject (`onClientVehicleStartExit`) e Limpeza:**
     - Em `onClientVehicleStartExit` (quando `player == localPlayer`), desativar imediatamente `setPedDoingGangDriveby(localPlayer, false)` e `setPedWeaponSlot(localPlayer, 0)` para impedir o bug nativo do GTA:SA em que sair do carro durante drive-by teleporta o ped para fora instantaneamente sem animação de abrir a porta.
     - Limpar todos os toggles também em `onClientPlayerVehicleExit`, `onClientPlayerWasted` e `onClientResourceStop`.

#### 2. Mapeamento de Teclas e Controle (`LB` sem Conflitar com `LB+RB` do ModMenu!)
- **Mouse / Teclado:**
  - `mouse2` (Botão Direito do Mouse) ou tecla **`x`** (`down`): alterna Drive-By dentro do veículo (quando nenhum menu/mapa está aberto).
  - `e` / `mouse_wheel_up`: próxima arma válida de drive-by.
  - `q` / `mouse_wheel_down`: arma anterior de drive-by.
- **Controle / Gamepad (`joy5` = `LB / L1`):**
  - **Como evitar conflito com `LB+RB` (`joy5 + joy6` = ModMenu) e `LB+Back` (`joy5 + joy7` = Mapa):**
    - Quando o jogador pressiona `joy5` (`down`), registrar `lbDownTick = getTickCount()` e `lbComboUsed = false`.
    - Se `joy6` (`RB`) ou `joy7` (`Back`) for pressionado enquanto `joy5` está segurado, `handlePadComboCheck()` marca `lbComboUsed = true` e abre o ModMenu ou Mapa.
    - Registrar o toggle do Drive-By no evento **`bindKey("joy5", "up", ...)`** (ao soltar `LB`): só aciona `toggleDriveby()` se `not lbComboUsed`, `(getTickCount() - lbDownTick) < 400`, `isPedInVehicle(localPlayer)` e `not GtasaFreeroamClient.isAnyOverlayOpen()`!
    - Se já estiver em Drive-By no controle, `pov_left` / `pov_right` (D-Pad Esquerda/Direita) troca entre as armas válidas de drive-by!

#### 3. Integração Automática com `gtasa_police` (Crimes e Cúmplices)
Verificado em `resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua:364-375` e `server/s_main.lua:1138-1163`:
- Quando o motorista ou passageiro dispara em drive-by, `onClientPlayerWeaponFire` dispara no cliente do atirador e envia `gtasa:police:reportPublicShot` ao servidor.
- Se atingir um pedestre ou policial, `onClientPedDamage` / `onPedWasted` identifica `attacker == localPlayer`.
- Em `gtasa_police/server/s_main.lua:1138`, `addCrime(player, crimeType)` verifica `local veh = getPedOccupiedVehicle(player)` e chama `GtasaPoliceLogic.propagateCrimeToVehicleOccupants(policeState, player, occupants, nowMs)`, tornando automaticamente o motorista e todos os passageiros cúmplices com o mesmo nível de procurado! Nenhuma duplicação de lógica policial é necessária.

---

## 4. Novos Mocks Necessários em `tests/harness/mta_mock.lua`

Verificando `tests/harness/mta_mock.lua` (atualmente 2.481 linhas), as seguintes funções MTA:SA 1.6 já existem no mock:
- Já existem: `setVehicleColor`, `getVehicleColor`, `setVehicleDamageProof`, `isVehicleDamageProof`, `addVehicleUpgrade`, `setGravity`, `getGravity`, `setGameSpeed`, `getGameSpeed`, `createBlip`, `setPedWearingJetpack`, `isPedWearingJetpack`.

**Funções MTA:SA 1.6 a adicionar em `tests/harness/mta_mock.lua` para cobrir 100% dos Blocos E & F:**

| Função MTA:SA 1.6 | Estado no Elemento Mock (`veh` / `ped`) | Comportamento no Mock |
| --- | --- | --- |
| `setPedGravity(ped, gravity)` | `ped.gravity = tonumber(gravity) or 0.008` | Valida `ped` (`"ped"` ou `"player"`), salva `ped.gravity`, retorna `true`. |
| `getPedGravity(ped)` | `return ped.gravity or 0.008` | Retorna a gravidade individual do ped/player (`0.008` padrão). |
| `setPedStat(ped, statId, value)` | `ped.stats[statId] = clamp(floor(value), 0, 1000)` | Valida `statId` (`0..230`) e `value`, armazena em `ped.stats[statId]`, retorna `true`. |
| `getPedStat(ped, statId)` | `return ped.stats[statId] or (statId == 24 and 569 or 0)` | Retorna o valor do stat (padrão `569` para `statId == 24`, `0` para os demais). |
| `removeVehicleUpgrade(veh, upgradeId)` | `veh.upgrades[id] = nil` | Remove `upgradeId` de `veh.upgrades`, retorna `true`. |
| `getVehicleUpgrades(veh)` | `return sorted array of upgradeIds` | Retorna array Lua 1-based com os IDs instalados em `veh.upgrades`. |
| `getVehicleCompatibleUpgrades(veh, slot)` | `return list of compatible upgrade IDs` | Retorna lista determinística de upgrades compatíveis (ex.: `1008, 1009, 1010, 1073..1087`). |
| `getVehicleUpgradeSlotName(slotOrId)` | `return slotName` | Mapeia slot `0..16` ou upgrade `1000..1193` para o nome oficial do slot. |
| `setVehicleHeadLightColor(veh, r, g, b)` | `veh.headlightColor = { r, g, b }` | Valida `0..255` e salva em `veh.headlightColor`, retorna `true`. |
| `getVehicleHeadLightColor(veh)` | `return unpack(veh.headlightColor)` | Retorna `r, g, b` (padrão `255, 255, 255`). |
| `setVehiclePaintjob(veh, pj)` | `veh.paintjob = pj` | Valida `pj` (`0..3`), salva em `veh.paintjob`, retorna `true`. |
| `getVehiclePaintjob(veh)` | `return veh.paintjob or 3` | Retorna `0..3` (padrão `3` = sem paintjob). |
| `setVehiclePlateText(veh, text)` | `veh.plate = string.sub(text, 1, 8)` | Atualiza `veh.plate` (máx 8 chars), retorna `true`. |
| `getVehiclePlateText(veh)` | `return veh.plate or "GTASA"` | Retorna o texto da placa do veículo. |
| `setVehicleOverrideLights(veh, state)` | `veh.overrideLights = state` | Salva `0`, `1` ou `2` em `veh.overrideLights`, retorna `true`. |
| `getVehicleOverrideLights(veh)` | `return veh.overrideLights or 0` | Retorna estado dos faróis (`0` auto, `1` off, `2` on). |
| `setVehicleEngineState(veh, state)` | `veh.engineState = (state == true)` | Liga/desliga motor do veículo, retorna `true`. |
| `getVehicleEngineState(veh)` | `return veh.engineState ~= false` | Retorna booleano do estado do motor (padrão `true`). |
| `setVehicleLocked(veh, locked)` | `veh.locked = (locked == true)` | Tranca/destranca portas do veículo, retorna `true`. |
| `isVehicleLocked(veh)` | `return veh.locked == true` | Retorna booleano se o veículo está trancado. |
| `setPedDoingGangDriveby(ped, state)` | `ped.doingGangDriveby = (state == true)` | Ativa/desativa flag de gang drive-by no ped/player. |
| `isPedDoingGangDriveby(ped)` | `return ped.doingGangDriveby == true` | Retorna se o ped/player está em modo gang drive-by. |
| `setCameraInterior(player, interior)` | `player.cameraInterior = tonumber(interior) or 0` | Atualiza interior da câmera do jogador. |
| `getCameraInterior(player)` | `return player.cameraInterior or 0` | Retorna interior da câmera do jogador. |
| `setElementCollisionsEnabled(el, enabled)` | `el.collisionsEnabled = (enabled == true)` | Controla flag de colisão do elemento (usado no Superman). |
| `getPedBonePosition(ped, boneId)` | `return x, y, z + 0.65` | Retorna posição 3D simulada do osso do ped (ex.: `boneId == 8` cabeça). |

---

## 5. Plano de Testes Automatizados (Lua 5.1.5 TDD)

1. **`tests/gtasa_freeroam/test_freeroam.lua` (Unitários Puros + Integração Server):**
   - **E1 (Teleporte):**
     - Verificar que `gtasa:fr:teleportPreset` e `gtasa:fr:teleportPlayer` atualizam `getElementPosition(p1)` **mesmo quando `getElementInterior(p1)` já é `0`** (testando explicitamente se `setElementPosition` foi chamado).
     - Verificar que teleportar de carro (`seat == 0`) para um amigo dentro de interior (`interior == 1`, Ammu-Nation) **desembarca o motorista** (`getPedOccupiedVehicle(p1) == false`) em vez de puxar o carro para dentro da loja!
     - Verificar que teleportar de carro em exterior (`interior == 0`) zera a velocidade do veículo e nivela `rx = 0, ry = 0`.
   - **E2 (Mapa POIs):**
     - Verificar `GtasaWorldData.getWorldMapPOIs()` (e export `getWorldMapPOIs`) retornando os **49 POIs** com `id`, `name`, `category`, `x`, `y`, `z` cobrindo as 7 categorias (`pay_n_spray`, `ammu_nation`, `clothes`, `restaurant`, `safehouse`, `hospital`, `police_station`).
   - **E3 (Personalização de Veículos):**
     - Validadores puros: `validateVehicleColorRGB`, `validateHeadlightColorRGB`, `validateVehicleUpgrade` (`1000..1193`), `validatePaintjob` (`0..3`), `validatePlateText` (aceita `"GROVE 4L"`, rejeita `""`, `> 8` chars ou caracteres especiais).
     - Integração `gtasa:fr:vehicleAction`: testar `paint_rgb` (primária + secundária), `headlight_rgb`, `add_upgrade` (`1079` Cutter, `1087` Hidráulica, `1008` Nitro 5x), `remove_upgrade`, `clear_upgrades`, `paintjob` (`0..3`), `plate` (`"CJ 1992"`), `toggle_lights`, `toggle_engine`, `toggle_lock`.
   - **E4 (Skins):**
     - Verificar que `GtasaFreeroamData.SKINS` contém todas as categorias e que `validateSkinId` aceita skins especiais do MTA 1.6 (`0`, `1`, `5`, `270`, `312`) e rejeita `74`, `208`, `-1` e `313`.
   - **E5 (Stats do Jogador):**
     - Validadores puros: `validatePedStat(23, 1000)` OK, `validatePedStat(999, 500)` falso, `computeMaxHealthForStat(569) == 100`, `computeMaxHealthForStat(1000) == 200`.
     - Integração `gtasa:fr:setStat` e `gtasa:fr:applyStatPreset`: testar preset `"cj_muscular"` (`getPedStat(p1, 23) == 1000`, `getPedStat(p1, 21) == 0`, `getPedStat(p1, 24) == 1000`, `getElementHealth(p1) == 200`) e `"all_hitman"` (`69..79 == 1000`).
   - **E6 (Voar Superman):**
     - Integração `gtasa:fr:setSuperman`: verificar que ativar Superman remove Jetpack ativo, seta `getElementData(p1, "gtasa:superman") == true`, cancela `onPlayerStealthKill`, ejeta de veículo em `onPlayerVehicleEnter` e reseta para `false` em `onPlayerWasted`.
   - **E7 (Gravidade):**
     - Verificar que `gtasa:fr:setChaos("gravity", 0.002)` altera `getGravity() == 0.002` **E** `getPedGravity(p1) == 0.002`, `getPedGravity(p2) == 0.002`.
     - Verificar que um novo jogador que entra depois (`onPlayerJoin`) ou respawna (`onPlayerSpawn`) recebe automaticamente `getPedGravity(pNew) == 0.002`!
2. **`tests/gtasa_core/test_core.lua` (Persistência SQLite de Stats):**
   - Testar `encodeStatsJson` / `decodeStatsJson` e persistência round-trip de `stats` no perfil SQLite durante `onPlayerQuit` → `onPlayerJoin`.
3. **Portões de Verificação Obrigatórios:**
   ```powershell
   python tools/validate_meta.py
   python -m unittest discover -s tests/python
   docker compose --profile test run --rm lua-test sh -c "find resources tests -name '*.lua' -print0 | xargs -0 -n1 luac5.1 -p && luacheck --std lua51 resources tests && lua5.1 tests/run_tests.lua"
   ```
