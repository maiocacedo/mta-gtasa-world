# Deep Research — Bloco A: IA de Polícia Agressiva, Rhino 6★, Drive-By, Desembarque Confiável, Desvio de Obstáculos e Remoção de Busted

**Data:** 2026-11-21  
**Escopo:** `resources/[gtasa-world]/gtasa_police/`, `tests/gtasa_police/test_police.lua`, `tests/integration/test_open_world_e2e.lua`, `tests/harness/mta_mock.lua`  
**Target Runtime:** MTA:SA 1.6.0 · Strict Lua 5.1.5 (`<oop>false</oop>`, `cache="false"`)  
**Status:** Pesquisa técnica concluída (nenhum código-fonte ou teste foi modificado)

---

## Sumário Executivo e Armadilhas Críticas Descobertas

A inspeção cruzada do código atual de `gtasa_police`, dos arquivos nativos do GTA:SA (`Cop.ped`, `PedEvent.txt`, `ROADBLOX.DAT`, `weapon.dat`, `pedstats.dat`) e da implementação oficial `realdriveby.zip` do MTA:SA 1.6 revelou **7 causas-raiz e armadilhas críticas** que explicam o comportamento passivo da polícia no Playtest v2:

1. **Falha de `setPedControlState(ped, "enter_exit", true)` em peds server-side (`c_police_sync.lua:82`):** No MTA:SA 1.6, a ocupação de veículos por peds criados no servidor (`createPed` + `warpPedIntoVehicle`) é autoritativa no servidor. Chamar `"enter_exit"` a cada `120ms` no cliente reinicia/cancela a tarefa `CTaskComplexLeaveCar` ou é revertido pelo sync do servidor. Além disso, a condição `if not targetInVeh and distToTarget < 22` (`c_police_sync.lua:77`) impede que policiais desembarquem quando o jogador está dentro de um carro parado.
2. **Bug silencioso de seleção de arma ativa no spawn (`s_main.lua:766-770`):** O loop `giveWeapon(ped, weapons[wIdx], 999, isPrimary)` define `local isPrimary = (wIdx == 1)`. Como `g_police_data.lua:127-144` define `1★ = { 3, 22 }`, `2★ = { 22, 25 }` e `3★ = { 25, 29 }`, os policiais nascem com o **primeiro** item equipado: em `1★` saem apenas de cacetete (`3`) em vez da pistola (`22`); em `3★` nascem com a Shotgun (`25`, slot 3) equipada em vez da MP5 (`29`, slot 4), o que **impede o motorista de ativar `setPedDoingGangDriveby`** (que exige SMG slot 4 no banco do motorista); e em `6★` nascem apenas com M4 (`{ 31 }`, slot 5), sem SMG no slot 4 para drive-by do motorista de Patriot/Barracks.
3. **Rejeição de `reportLOS` quando o policial está dentro da viatura (`s_main.lua:1573`, `248`, `1488` e `c_police_sync.lua:262`):** No MTA:SA 1.6, quando um `ped` ocupa um `vehicle`, a autoridade de sync e os eventos `onElementStartSync` podem transitar pelo elemento `vehicle` (`getElementSyncer(veh)`), enquanto `getElementSyncer(copPed)` pode divergir momentaneamente ou retornar `false`. `handleReportLOS` validava apenas `getElementSyncer(copPed) ~= sender`, rejeitando relatórios legítimos de LOS no `server.log`.
4. **Ausência de Drive-By em `3★+` e sutileza do control state no MTA:SA 1.6 (`realdriveby.zip`):** Para um `ped` disparar de dentro da viatura em `setPedDoingGangDriveby(ped, true)`, ele precisa estar com slot compatível selecionado (`setPedWeaponSlot(ped, slot)`), mira atualizada continuamente via `setPedAimTarget(ped, x, y, z)` e acionar o control state **`"vehicle_fire"`** (e não `"fire"` de combate a pé).
5. **Ausência de controle de torreta e canhão do Rhino (`432`) em `6★`:** O Rhino possui `1` assento (`seat 0`), é bloqueado para gang drive-by (`realdriveby.zip:driveby_server.lua:339`) e usa `setVehicleTurretPosition(veh, yawRad, pitchRad)` em **radianos relativos ao chassi do veículo**. O disparo do canhão é acionado na **borda de subida** (`false -> true`) de `"vehicle_fire"` no motorista e aplica forte recuo físico (recoil) no tanque — exigindo pulso curto (`120ms`), cooldown (`~3200ms`), alinhamento angular (`<= 12°`) e distância mínima de segurança (`>= 14.0m`) para não se auto-explodir nem ficar empurrando o tanque para trás.
6. **Ausência de desvio de obstáculos e conflito com Ramming/PIT:** `c_police_sync.lua` não possui raycasts de obstáculos (`processLineOfSight`) nem manobra de ré (`unstuck`). Ao introduzir raycasts com `checkBuildings = true`, é obrigatório **excluir o veículo do alvo (`hitElement == targetVeh or hitElement == target`)** e filtrar normais de piso (`normalZ > 0.75`) para que a viatura contorne muros e prédios sem jamais desviar do carro do jogador durante o ramming/PIT.
7. **Remoção de `Busted`:** Com o requisito *"Remover Busted completamente: ou o jogador morre, ou foge!"*, policiais de `1★` deixam de tentar prender no cacetete a `< 3.5m` por `2.5s` e passam a combater letalmente (pistola `22` / agressão direta), exigindo limpeza coordenada em `g_police_data.lua`, `s_police_logic.lua`, `s_main.lua`, `test_police.lua` e `test_open_world_e2e.lua`.

---

## 1. Análise das Fontes Nativas do GTA:SA e Referência Oficial do MTA:SA 1.6

### 1.1. `data\Decision\Cop.ped`, `data\Decision\Allowed\Cop.ped` e `data\Decision\PedEvent.txt`
Nos arquivos de decisão nativos em `D:\JogosSTEAM\steamapps\common\Grand Theft Auto San Andreas\data\Decision\`:

| Evento (`PedEvent.txt`) | ID | Task Primária em `Cop.ped` / `Allowed\Cop.ped` | Pesos (Respect / Like / Dislike / Hate) | Comportamento no Motor GTA:SA |
| :--- | :---: | :---: | :---: | :--- |
| `EVENT_DRAGGED_OUT_CAR` | `7` | `702` → `1000` / `1700` | `0, 100, 100, 100` (`inCar=1, onFoot=1`) | Reage imediatamente ao carjacking retomando veículo ou atacando a pé com 100% de prioridade. |
| `EVENT_DAMAGE` | `9` | `251` / `1105` (`KILL_PED_ON_FOOT`) | `100, 100, 100, 100` | Qualquer dano sofrido aciona combate letal imediato independente de relação prévia. |
| `EVENT_POTENTIAL_GET_RUN_OVER` | `12` | `412` | `0, 100, 100, 100` | Evita atropelamento / reage a ameaça veicular. |
| `EVENT_SHOT_FIRED` | `15` | `1000` / `1101` / `1105` | `0, 0, 50–100, 100` | Disparo ouvido/visto aciona engajamento armado imediato. |
| `EVENT_PED_ENTERED_MY_VEHICLE` | `17` | `1105` | `0, 100, 0, 100` | Engaja criminoso que entra na viatura. |
| `EVENT_GUN_AIMED_AT` | `31` | `1105` | `0, 100, 0, 100` | Mirar arma no policial aciona resposta letal instantânea. |
| `EVENT_ACQUAINTANCE_PED_HATE` | `36` | `1101` / `1105` | `0, 100, 100, 100` | Ao avistar suspeito procurado, engaja sem hesitação. |
| `EVENT_VEHICLE_DAMAGE_WEAPON` | `41` | `1105` → `1700` | `0, 100, 0, 100` (`inCar=1`) | Se a viatura recebe tiro, responde com fogo/desembarque de combate. |
| `EVENT_GOT_KNOCKED_OVER_BY_CAR` | `43` | `1000` → `1105` | `0, 0, 100, 100` | Ao levantar do atropelamento, abre fogo imediatamente. |
| `EVENT_VEHICLE_DAMAGE_COLLISION` | `73` | `200` → `1105` | `0, 0, 50, 100` (`inCar=1`) | Colisão provocada na viatura escala para combate. |
| `EVENT_VEHICLE_ON_FIRE` | `79` | `706` (`FLEE_CAR`) | `0, 0, 0, 100` (`inCar=1`) | Abandona a viatura imediatamente quando em chamas. |

### 1.2. `data\pedstats.dat` (Linha 23 — `STAT_COP`)
```text
# A          B(Flee) C(HeadingRate) D(Fear) E(Temper) F(Lawfulness) G(Sex) H(Atk) I(Def) J(ShootRate) K(DecisionMaker)
STAT_COP     20.0    7.5            10      30        100           50     1.0    1.0    40           1
```
- **`Fear = 10` e `Lawfulness = 100`:** Policiais nunca entram em pânico; mantêm pressão constante sobre o alvo.
- **`Heading change rate = 7.5` e `Shooting Rate = 40`:** Cadência moderada com rajadas contínuas (não é sniper instantâneo de 1 frame, o que preserva a diversão em coop).

### 1.3. `data\weapon.dat` (Alcances e Flags das Armas Policiais)
Inspeção de `D:\JogosSTEAM\steamapps\common\Grand Theft Auto San Andreas\data\weapon.dat`:

| Arma (GTA:SA) | ID MTA | Slot | `targetRange` (m) | `weaponRange` (m) | Dano | `ammoClip` | `animGrp` | Observação Técnica para `gtasa_police` |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :--- |
| `NIGHTSTICK` | `3` | `1` | `10.0` | `1.6` | Melee | — | `BBALLBAT` | Alcance físico curto (`1.6m`–`2.6m`). Sem `Busted`, só deve ser usado se sem munição ou `< 2.2m`. |
| `PISTOL` (`colt_cop`) | `22` | `2` | `30.0` | `35.0` | `25` | `17` | `colt_cop` | Flag `0x7031` (permite `MOVEAIM` + `MOVEFIRE`). Alcance real é `30–35m` (atual `SHOOT_RANGE = 24.0` em `g_police_data.lua:22` está subdimensionado). |
| `SHOTGUN` | `25` | `3` | `35.0–40.0` | `40.0` | `10`/pellet | `1` | `shotgun` | Excelente a pé e como passageiro (`seat >= 1`), mas **não faz drive-by no assento do motorista (`seat 0`)**. |
| `MP5` | `29` | `4` | `35.0–45.0` | `40.0–45.0` | `25` | `30` | `uzi` | **Slot 4 (SMG):** funciona em drive-by tanto para **motorista (`seat 0`)** quanto para **passageiros (`seat 1..3`)** e a pé (`40m`). |
| `M4` | `31` | `5` | `40.0–50.0` | `90.0` | `30` | `50` | `rifle` | Funciona a pé e em drive-by de **passageiro (`seat >= 1`)**, mas motorista precisa de Slot 4 (`MP5`) caso atire dirigindo. |

> [!IMPORTANT]
> **Ajuste de Constantes Baseado em `weapon.dat`:**
> - Elevar `GtasaPoliceData.SHOOT_RANGE` de `24.0` para **`35.0`** metros (compatível com `PISTOL` 30–35m, `SHOTGUN` 35–40m, `MP5` 40–45m e `M4` 50–90m).
> - Definir `GtasaPoliceData.DRIVEBY_RANGE = 38.0` metros.
> - Corrigir o carregamento de armas em `s_main.lua:768` para que a **arma de fogo principal** (`wIdx == #weapons`) seja equipada como ativa (`setAsCurrent = true`), e incluir a `MP5` (`29`, slot 4) em `6★` (`weapons = { 29, 31 }`) para que unidades do Exército em Patriot/Barracks também possuam slot 4 disponível.

### 1.4. `data\Paths\ROADBLOX.DAT`
O arquivo binário `ROADBLOX.DAT` (`1.304` bytes) contém um cabeçalho `uint32 count = 325` seguido de `325` pares `(uint16 areaId, uint16 nodeId)` (ex.: `(1, 44), (1, 58), (1, 136), ..., (14, 332)`), que o GTA:SA usa a partir de `3★` para posicionar bloqueios e viaturas de interceptação à frente do vetor de deslocamento do jogador. No `gtasa_police`, a flag `intercept = true` já ativa em `3★..6★` (`g_police_data.lua:142-171`) calcula rotas A* via `gtasa_nav:findPath`, que agora serão combinadas com **interceptação preditiva (lead vector) + PIT/Ramming** no controlador do cliente.

### 1.5. Referência Oficial `realdriveby.zip` do MTA:SA 1.6
A inspeção de `C:\Program Files (x86)\MTA San Andreas 1.6\server\mods\deathmatch\resources\[gameplay]\realdriveby.zip` (`driveby_client.lua` e `driveby_server.lua`) confirma os mecanismos internos do motor MTA:SA 1.6:
1. **Ordem de ativação (`driveby_client.lua:144-145`):**
   ```lua
   setPedDoingGangDriveby(ped, true)
   setPedWeaponSlot(ped, switchToSlot)
   ```
   *(Nota: para NPCs `ped`, garantir `setPedWeaponSlot(ped, switchToSlot)` **antes** e imediatamente **após** `setPedDoingGangDriveby(ped, true)` evita que o motor GTA:SA rejeite a transição caso o ped esteja no slot 0/1).*
2. **Controle de disparo (`driveby_client.lua:277, 290-291`):**
   ```lua
   setPedControlState(ped, "vehicle_fire", true)
   ```
   Quando um `ped` está com `isPedDoingGangDriveby(ped) == true`, o gatilho da arma é **`"vehicle_fire"`** (e **não** `"fire"` nem `"aim_weapon"`).
3. **Armas permitidas por assento (`driveby_server.lua:336-337`):**
   - `driver` (`seat == 0`): `{ 22, 23, 24, 25, 28, 29, 32 }` (no motor GTA:SA puro, slot 4 SMGs `28, 29, 32` têm suporte completo de animação lateral sem travar o volante; `driveby_client.lua:131` dá prioridade explícita ao `slot == 4`: `if not switchTo or slot == 4 then`).
   - `passenger` (`seat >= 1`): `{ 22, 23, 24, 25, 26, 28, 29, 32, 30, 31, 33 }` (pistolas, shotguns, SMGs e rifles M4/AK47).
4. **Veículos bloqueados para gang drive-by (`driveby_server.lua:339`):**
   - `blockedVehicles = { 432, 601, ... }`: O **Rhino (`432`)** é bloqueado de `setPedDoingGangDriveby` porque utiliza torreta nativa controlada por `setVehicleTurretPosition` + `"vehicle_fire"`.

---

## 2. Arquitetura Detalhada das 7 Frentes Técnicas do Bloco A

### 2.1. Desembarque Confiável Server-Side (`removePedFromVehicle`) e Re-embarque

#### Por que `setPedControlState(ped, "enter_exit", true)` falha no MTA:SA 1.6
Em `resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua:77-85`:
```lua
if not targetInVeh and distToTarget < GtasaPoliceData.DISMOUNT_DIST then
    setAnalogOrBool(ped, "accelerate", 0)
    setAnalogOrBool(ped, "brake_reverse", 0)
    if type(setPedControlState) == "function" then
        setPedControlState(ped, "handbrake", true)
        setPedControlState(ped, "enter_exit", true)
    end
    return
end
```
Existem **três falhas** nesse bloco:
1. **Autoridade de ocupação no servidor:** No MTA:SA 1.6, `warpPedIntoVehicle(ped, veh, seat)` registra o vínculo `ped <-> vehicle` na árvore de elementos do servidor. O control state `"enter_exit"` em um `CPed` cliente apenas tenta iniciar `CTaskComplexLeaveCar` localmente, mas:
   - Como `syncTick` roda a cada `120ms` e chama `setPedControlState(ped, "enter_exit", true)` repetidamente sem borda de descida, a tarefa é reiniciada/abortada;
   - Mesmo quando a animação de saída ocorre no cliente, o servidor MTA continua considerando `getPedOccupiedVehicle(ped) == veh` (porque apenas `removePedFromVehicle(ped)` no servidor desfaz a ocupação autoritativa de `ped` em scripts sem `<ped_sync_enter_exit>`).
2. **Passageiros nunca saíam (`c_police_sync.lua:87-92`):** Quando `targetInVeh == true`, `seat ~= 0` forçava `enter_exit = false` e retornava imediatamente.
3. **Alvo em veículo parado ignorado (`c_police_sync.lua:77`):** `if not targetInVeh` impedia o desembarque se o jogador estivesse parado dentro de um carro (`< 8–10 km/h`).

#### Solução Arquitetural: Desembarque Autoritativo no Servidor (`s_main.lua`) + Frenagem de Preparação no Cliente (`c_police_sync.lua`)

##### A) Condição Unificada de Desembarque (`GtasaPoliceLogic.shouldUnitDismount`)
Em `shared/g_police_data.lua`, adicionar constantes:
```lua
M.DISMOUNT_DIST = 22.0
M.DISMOUNT_TARGET_MAX_SPEED_KMH = 10.0
M.DISMOUNT_VEH_MAX_SPEED_KMH = 28.0
M.DISMOUNT_LATERAL_OFFSET = 1.9
M.REBOARD_DIST = 42.0
M.REBOARD_MAX_VEH_DIST = 26.0
M.REBOARD_COOLDOWN_MS = 4500
```
Uma unidade policial `unit` deve desembarcar seus policiais quando **todas** as condições abaixo forem verdadeiras:
1. `unit.mode == "chase"` e `isElement(unit.vehicle)` e `isElement(unit.target)` e `not isPedDead(unit.target)`
2. `getElementModel(unit.vehicle) ~= 432` (**Rhino nunca desembarca**)
3. Pelo menos um policial vivo em `unit.peds` ainda está dentro de `unit.vehicle` (`getPedOccupiedVehicle(ped) == unit.vehicle`)
4. Distância 2D entre a viatura e o alvo: `dist2D(vx, vy, tx, ty) <= GtasaPoliceData.DISMOUNT_DIST` (`22.0m`)
5. Velocidade da viatura policial: `copVehSpeedKmh <= GtasaPoliceData.DISMOUNT_VEH_MAX_SPEED_KMH` (`28.0 km/h` — no cliente, quando a condição de alvo a pé/parado e `dist2D <= 26.0m` é atingida, o motorista já aplica freio total `brake_reverse = 1.0` + `handbrake = true` para parar a viatura rapidamente)
6. **Condição do alvo:**
   - Alvo está **a pé** (`not isElement(getPedOccupiedVehicle(unit.target))`), **OU**
   - Alvo está **em veículo quase parado** (`computePlayerSpeedKmh(unit.target) < GtasaPoliceData.DISMOUNT_TARGET_MAX_SPEED_KMH`, i.e., `< 10.0 km/h`).

##### B) Sequência Exata de Desembarque Server-Side (`dismountUnitPeds(unit, nowMs)` em `s_main.lua`)
Quando `policeTick()` (a cada `500ms`) — ou o evento remoto opcional `gtasa:police:requestDismount` enviado pelo Syncer — confirma a condição acima:
1. Ler posição `(vx, vy, vz)` e rotação `(_, _, rz)` de `unit.vehicle`, e posição `(tx, ty, tz)` de `unit.target`.
2. Calcular os vetores unitários planares do chassi da viatura (convenção MTA `0° = Norte (0, +1)`, `90° = Oeste (-1, 0)`):
   $$\text{rad} = \text{math.rad}(rz)$$
   $$\vec{F} = (-\sin(\text{rad}), \cos(\text{rad})), \quad \vec{R} = (\cos(\text{rad}), \sin(\text{rad}))$$
3. Para cada `ped` vivo em `unit.peds` onde `getPedOccupiedVehicle(ped) == unit.vehicle`:
   - Obter `seat = getPedOccupiedVehicleSeat(ped) or 0`.
   - Determinar lado da porta e offset longitudinal para que motorista e passageiros nunca nasçam empilhados na mesma coordenada nem presos na caixa de colisão da viatura:
     - `sideSign = ((seat % 2) == 0) and -1.0 or 1.0` (`seat 0, 2` saem pela esquerda `-1.9m`; `seat 1, 3` saem pela direita `+1.9m`).
     - `longOffset = (seat <= 1) and 0.45 or -0.85` (bancos dianteiros `+0.45m`, bancos traseiros `-0.85m`).
   - Calcular posição segura de desembarque:
     $$x_{\text{out}} = v_x + R_x \cdot (\text{sideSign} \cdot 1.9) + F_x \cdot \text{longOffset}$$
     $$y_{\text{out}} = v_y + R_y \cdot (\text{sideSign} \cdot 1.9) + F_y \cdot \text{longOffset}$$
     $$z_{\text{out}} = v_z + 0.30$$
   - Calcular `headingToTarget = GtasaPoliceData.computeHeadingMTA(tx - x_out, ty - y_out)`.
   - Executar no servidor:
     ```lua
     if type(setPedDoingGangDriveby) == "function" then
         setPedDoingGangDriveby(ped, false)
     end
     removePedFromVehicle(ped)
     setElementPosition(ped, outX, outY, outZ)
     setElementRotation(ped, 0, 0, headingToTarget)
     ```
4. Registrar `unit.dismountedAt = nowMs` e chamar `sendUnitSyncState(unit, unit.target)` para notificar imediatamente o cliente Syncer.
5. No cliente (`c_police_sync.lua`), no próximo `syncTick` (`120ms`), `getPedOccupiedVehicle(ped)` retorna `false`, acionando `updateFootPursuit(ped, st, px, py, tx, ty, tz, hasLOS)` que limpa todos os controles de veículo (`clearVehicleControls(ped)`), desativa `setPedDoingGangDriveby(ped, false)`, seleciona a arma de fogo e abre fogo contra o jogador!

##### C) Re-embarque Server-Side se o Alvo Fugir Longe (`reboardUnitPeds(unit, nowMs)`)
Se o jogador acelerar e fugir enquanto os policiais estão a pé:
1. Em `policeTick()` (`s_main.lua`), verificar se:
   - `unit.dismountedAt ~= nil` e `(nowMs - unit.dismountedAt) >= GtasaPoliceData.REBOARD_COOLDOWN_MS` (`4500ms` de histerese para evitar ciclo entra-e-sai)
   - `isElement(unit.vehicle)` e `policeVehicles[unit.vehicle] == unit` e `not hasPlayerOccupant(unit.vehicle)` e `(getElementHealth(unit.vehicle) or 1000) > 260`
   - `isElement(unit.target)` e a distância 2D entre a viatura e o alvo é **`> GtasaPoliceData.REBOARD_DIST` (`42.0m`)**.
2. Para cada `ped` vivo em `unit.peds` que esteja fora da viatura e a `<= GtasaPoliceData.REBOARD_MAX_VEH_DIST` (`26.0m`) da viatura:
   - Encontrar o menor `seat` livre (`0 .. seatCap - 1`, garantindo que `seat 0` seja preenchido primeiro para a viatura voltar a andar!).
   - Chamar `warpPedIntoVehicle(ped, unit.vehicle, freeSeat)`.
3. Se o assento do motorista (`seat 0`) foi ocupado por um policial da unidade:
   - Limpar `unit.dismountedAt = nil`
   - Atualizar `unit.waypoints` se `unit.intercept == true`
   - Chamar `sendUnitSyncState(unit, unit.target)`.

---

### 2.2. Perseguição Agressiva: Ramming e PIT Maneuver quando Alvo em Movimento

Quando o alvo está em um veículo em movimento (`targetInVeh == true` e `targetSpeedKmh >= 10.0`), os policiais **não desembarcam**: eles perseguem em alta velocidade e jogam a viatura contra o veículo do jogador.

#### Fórmulas Matemáticas de Interceptação Preditiva e PIT (`GtasaPoliceData.computePursuitTargetPoint`)

Seja $(v_x, v_y)$ a posição da viatura policial com velocidade planar $\vec{V}_c = (v_{cx}, v_{cy})$ e rotação $rz_c$, e seja $(t_x, t_y)$ a posição do veículo do jogador com velocidade planar $\vec{V}_t = (v_{tx}, v_{ty})$ (unidades `getElementVelocity` do MTA, onde $1\text{ unidade} \approx 50\text{ m/s}$ ou $180\text{ km/h}$) e rotação $rz_t$.

1. **Distância 2D e Velocidades:**
   $$d = \sqrt{(t_x - v_x)^2 + (t_y - v_y)^2}$$
   $$S_t = \sqrt{v_{tx}^2 + v_{ty}^2 + v_{tz}^2} \cdot 180.0 \quad (\text{km/h})$$
   $$S_c = \sqrt{v_{cx}^2 + v_{cy}^2 + v_{cz}^2} \cdot 180.0 \quad (\text{km/h})$$

2. **Navegação por Waypoints vs. Ataque Direto (Ramming Zone):**
   - Enquanto $d > 38.0\text{ m}$ e existirem waypoints A* ativos (`idx <= #wps`), a viatura segue `wps[idx]`.
   - Quando $d \le 38.0\text{ m}$ (ou quando `hasLOS == true` e $d \le 55.0\text{ m}$), a viatura ignora waypoints intermediários e entra em **modo de interceptação direta / Ramming**.

3. **Vetor de Predição (Lead Point) quando $16.0\text{ m} < d \le 55.0\text{ m}$:**
   $$\Delta t_{\text{lead}} = \text{clamp}\left(\frac{d}{\max(S_c / 3.6,\; 15.0)},\; 0.15,\; 1.10\right)$$
   $$x_{\text{aim}} = t_x + (v_{tx} \cdot 50.0) \cdot \Delta t_{\text{lead}}$$
   $$y_{\text{aim}} = t_y + (v_{ty} \cdot 50.0) \cdot \Delta t_{\text{lead}}$$

4. **Alvo de PIT Maneuver quando $d \le 16.0\text{ m}$ e $S_t \ge 15.0\text{ km/h}$:**
   - Vetor forward do jogador: $\vec{F}_t = (-\sin(\text{rad}(rz_t)),\; \cos(\text{rad}(rz_t)))$
   - Vetor direita do jogador: $\vec{R}_t = (\cos(\text{rad}(rz_t)),\; \sin(\text{rad}(rz_t)))$
   - Vetor forward da viatura: $\vec{F}_c = (-\sin(\text{rad}(rz_c)),\; \cos(\text{rad}(rz_c)))$
   - Se a viatura está perseguindo no mesmo sentido geral ($\vec{F}_c \cdot \vec{F}_t > 0.35$) e próxima da traseira/lateral ($d \le 12.0\text{ m}$):
     - Determinar qual lateral do jogador está mais próxima da viatura:
       $$\text{side} = \text{sign}\big((v_x - t_x) R_{tx} + (v_y - t_y) R_{ty}\big) \quad (\pm 1)$$
     - Mirar na quina traseira ($\text{longPit} = -1.6\text{ m}$) com penetração lateral ($\text{latPit} = \text{side} \cdot 0.65\text{ m}$) para girar a traseira do jogador (PIT):
       $$x_{\text{aim}} = t_x + F_{tx} \cdot (-1.6) + R_{tx} \cdot (\text{side} \cdot 0.65)$$
       $$y_{\text{aim}} = t_y + F_{ty} \cdot (-1.6) + R_{ty} \cdot (\text{side} \cdot 0.65)$$
   - Caso contrário (abordagem frontal ou transversal), mirar diretamente no centro preditivo do chassi do jogador (T-bone / Head-on Ramming) com `accelerate = 1.0`.

5. **Velocidade-Alvo Agressiva da Viatura (`targetKmh`):**
   - No código atual (`c_police_sync.lua:134`), `local targetKmh = (math.abs(diff) > 45.0) and 45.0 or 105.0`.
   - **Novo perfil agressivo:**
     - Em modo Ramming ($d \le 28.0\text{ m}$ e $|\text{diff}| \le 35^\circ$): `targetKmh = 140.0` (`accelerate = 1.0`, `brake_reverse = 0`, sem jamais frear antes do impacto!).
     - Em reta/curva leve ($|\text{diff}| \le 35^\circ$): `targetKmh = 125.0`.
     - Em curva média ($35^\circ < |\text{diff}| \le 65^\circ$): `targetKmh = 75.0`.
     - Em curva fechada ($|\text{diff}| > 65^\circ$): `targetKmh = 52.0`.

---

### 2.3. Fix Exato do `reportLOS` e Sincronia Viatura vs. Policial (`s_main.lua` & `c_police_sync.lua`)

#### Causa-Raiz Verificada
No `server.log` do Playtest v2, várias mensagens `[gtasa_police] reportLOS rejeitado: client ~= syncer do policial.` foram emitidas por `resources/[gtasa-world]/gtasa_police/server/s_main.lua:1573-1576`:
```lua
if getElementSyncer(copPed) ~= sender then
    outputDebugString("[gtasa_police] reportLOS rejeitado: client ~= syncer do policial.", 2)
    return
end
```
Quando `copPed` está dentro de `unit.vehicle`, o MTA:SA 1.6 gerencia a sincronização física da viatura através do syncer do elemento `vehicle`. Durante o spawn (`warpPedIntoVehicle`), trocas de cluster ou curvas em coop, `getElementSyncer(copPed)` e `getElementSyncer(veh)` podem diferir por alguns ticks, ou `onElementStartSync` pode disparar no `vehicle` sem disparar individualmente no `ped`.

#### Correções Exatas Necessárias em 4 Pontos

1. **Validação de Syncer em `handleReportLOS` (`s_main.lua:1573`):**
   Aceitar `sender` se ele for o syncer do `copPed` **OU** o syncer da viatura ocupada pelo `copPed` (`getPedOccupiedVehicle(copPed)` ou `unit.vehicle`):
   ```lua
   local occVeh = getPedOccupiedVehicle(copPed)
   if not isElement(occVeh) and isElement(unit.vehicle) then
       occVeh = unit.vehicle
   end
   local pedSyncer = getElementSyncer(copPed)
   local vehSyncer = isElement(occVeh) and getElementSyncer(occVeh) or nil
   if pedSyncer ~= sender and vehSyncer ~= sender then
       outputDebugString("[gtasa_police] reportLOS rejeitado: client ~= syncer do policial/viatura.", 2)
       return
   end
   ```

2. **Resolução de Syncer no envio de `gtasa:policeSyncState` (`s_main.lua:244-257`):**
   Em `sendPedSyncState(unit, ped, fallbackPlayer)`, se `getElementSyncer(ped)` não retornar um jogador válido, consultar `getElementSyncer(unit.vehicle)` antes de cair para `fallbackPlayer`:
   ```lua
   local syncer = getElementSyncer(ped)
   if (not isElement(syncer) or getElementType(syncer) ~= "player") and isElement(unit.vehicle) then
       syncer = getElementSyncer(unit.vehicle)
   end
   if (not isElement(syncer) or getElementType(syncer) ~= "player") and isElement(fallbackPlayer) then
       syncer = fallbackPlayer
   end
   ```

3. **Tratamento de `onElementStartSync` tanto para `ped` quanto para `vehicle` (`s_main.lua:1488-1498`):**
   Se `source` for uma viatura policial (`policeVehicles[source]`), reenviar o payload de sync de todos os seus `unit.peds` para o `newSyncer`:
   ```lua
   local function handleElementStartSync(newSyncer)
       local elem = source
       local pedUnit = policePeds[elem]
       if pedUnit and isElement(elem) and not isPedDead(elem) then
           local syncer = isElement(newSyncer) and newSyncer or getElementSyncer(elem)
           if isElement(syncer) and getElementType(syncer) == "player" then
               triggerClientEvent(syncer, "gtasa:policeSyncState", resourceRoot, buildPedSyncPayload(pedUnit, elem))
           end
           return
       end
       local vehUnit = policeVehicles[elem]
       if vehUnit and not vehUnit.despawning then
           local syncer = isElement(newSyncer) and newSyncer or getElementSyncer(elem)
           if isElement(syncer) and getElementType(syncer) == "player" then
               sendUnitSyncState(vehUnit, syncer)
           end
       end
   end
   ```

4. **Check de Syncer no Cliente (`c_police_sync.lua:262`):**
   No loop `syncTick()`, permitir o controle se `localPlayer` for syncer do `ped` **OU** syncer da viatura ocupada pelo `ped`:
   ```lua
   local occVeh = getPedOccupiedVehicle(ped)
   local isLocalSync = isElementSyncer(ped) or (isElement(occVeh) and isElementSyncer(occVeh))
   ```

---

### 2.4. Drive-By Policial a partir de `3★` (`setPedDoingGangDriveby` + `vehicle_fire` + Spread)

#### Funcionamento no MTA:SA 1.6
A partir de `3★` (`st.stars >= 3`), policiais dentro de viaturas (exceto Rhino `432`) devem atirar de dentro do carro contra o alvo sempre que houver linha de visão (`hasLOS == true`) e distância `<= GtasaPoliceData.DRIVEBY_RANGE` (`38.0m`).

#### Seleção de Slot de Arma para Drive-By
- **Passageiros (`seat >= 1`):** Podem usar Slot 4 (`MP5` ID 29), Slot 5 (`M4` ID 31), Slot 3 (`Shotgun` ID 25) ou Slot 2 (`Pistol` ID 22).
- **Motorista (`seat == 0`):** Só entra em drive-by se tiver uma SMG no **Slot 4** (`MP5` ID 29) e se o ângulo de direção estiver razoavelmente alinhado com a trajetória (`math.abs(steerDiff) <= 35.0°`), para que a animação de tiro lateral do motorista não prejudique curvas fechadas.
- **Helper `selectDrivebyWeaponSlot(ped, seat)` em `c_police_sync.lua`:**
  ```lua
  local PASSENGER_DRIVEBY_SLOTS = { 4, 5, 3, 2 }
  local DRIVER_DRIVEBY_SLOTS = { 4 }

  local function selectDrivebyWeaponSlot(ped, seat)
      if type(getPedWeapon) ~= "function" then
          return (seat == 0) and 4 or 4
      end
      local slots = (seat == 0) and DRIVER_DRIVEBY_SLOTS or PASSENGER_DRIVEBY_SLOTS
      for i = 1, #slots do
          local s = slots[i]
          local wId = getPedWeapon(ped, s)
          local ammo = (type(getPedTotalAmmo) == "function") and getPedTotalAmmo(ped, s) or 999
          if type(wId) == "number" and wId > 0 and (type(ammo) ~= "number" or ammo > 0) then
              return s
          end
      end
      return nil
  end
  ```

#### Imprecisão Proposital (Spread Cinematográfico) e Cadência de Disparo (Burst)
Para evitar mira robótica letal em 1 segundo e aumentar a imersão:
1. **Spread determinístico/oscilante ao redor do alvo (`computeDrivebyAimPoint`):**
   - Raio base de spread: `DRIVEBY_SPREAD_XY = 1.35` metros, `DRIVEBY_SPREAD_Z = 0.45` metros.
   - Usando `nowMs` e um offset por assento (`seat * 1.9`):
     $$x_{\text{aim}} = t_x + \sin(0.0065 \cdot t_{\text{ms}} + 1.9 \cdot \text{seat}) \cdot 1.35$$
     $$y_{\text{aim}} = t_y + \cos(0.0083 \cdot t_{\text{ms}} + 1.9 \cdot \text{seat}) \cdot 1.35$$
     $$z_{\text{aim}} = t_z + 0.35 + \sin(0.0051 \cdot t_{\text{ms}}) \cdot 0.45$$
2. **Controle de Disparo em Rajadas (`"vehicle_fire"`):**
   - Janela de ciclo de rajada: `960ms` (`600ms` atirando com `vehicle_fire = true`, `360ms` pausa com `vehicle_fire = false`), ou alternância de pulso quando a arma equipada é semi-automática (`Shotgun` slot 3 / `Pistol` slot 2).
   - Sequência exata no cliente (`updatePoliceDriveby(ped, veh, seat, st, tx, ty, tz, distToTarget, hasLOS, steerDiff, nowMs)`):
     ```lua
     local canDriveby = (st.stars or 1) >= 3
         and getElementModel(veh) ~= 432
         and hasLOS == true
         and distToTarget <= GtasaPoliceData.DRIVEBY_RANGE
         and (seat ~= 0 or math.abs(steerDiff or 0) <= 35.0)

     if not canDriveby then
         if type(setPedControlState) == "function" then
             setPedControlState(ped, "vehicle_fire", false)
         end
         return
     end

     local slot = selectDrivebyWeaponSlot(ped, seat)
     if not slot then
         if type(setPedControlState) == "function" then
             setPedControlState(ped, "vehicle_fire", false)
         end
         return
     end

     if type(setPedWeaponSlot) == "function" then
         setPedWeaponSlot(ped, slot)
     end
     if type(setPedDoingGangDriveby) == "function" then
         local already = (type(isPedDoingGangDriveby) == "function") and isPedDoingGangDriveby(ped)
         if not already then
             setPedDoingGangDriveby(ped, true)
         end
     end

     local aimX, aimY, aimZ = GtasaPoliceData.computeDrivebyAimPoint(tx, ty, tz, seat, nowMs)
     if type(setPedAimTarget) == "function" then
         setPedAimTarget(ped, aimX, aimY, aimZ)
     end

     local cyclePos = (nowMs + (seat * 240)) % 960
     local shouldFire = (cyclePos < 600)
     if type(setPedControlState) == "function" then
         setPedControlState(ped, "vehicle_fire", shouldFire)
     end
     ```

---

### 2.5. Tanque Rhino (Modelo `432`) em `6★`: Matemática da Torreta e Disparo do Canhão

#### Especificação de `setVehicleTurretPosition` e `getVehicleTurretPosition` no MTA:SA 1.6
- **Assinatura:** `bool setVehicleTurretPosition(vehicle turretVehicle, float positionX, float positionY)`
- **Unidades:** **Radianos** (`[-math.pi, math.pi]` horizontal, `[-0.20, 0.45]` vertical).
- **Sistema de coordenadas:** **Relativo ao chassi do veículo (`turretVehicle`)**:
  - `positionX = 0` aponta para a frente do chassi do Rhino (`vehRotZ`).
  - `positionX > 0` gira a torreta para a **esquerda (anti-horário)** em relação ao chassi, seguindo a mesma orientação de `rotZ` do MTA:SA.
  - `positionX < 0` gira a torreta para a **direita (horário)** em relação ao chassi.
  - `positionY = 0` mantém o canhão nivelado com o plano horizontal do chassi; `positionY > 0` eleva o canhão; `positionY < 0` abaixa o canhão.

#### Fórmulas Matemáticas Exatas (`GtasaPoliceData.computeRhinoTurretAngles`)
Dados:
- Posição do Rhino $(v_x, v_y, v_z)$ e rotação do chassi $(rx_v, ry_v, rz_v)$ em graus;
- Posição do alvo $(t_x, t_y, t_z)$;
- Posição atual da torreta $(\theta_{\text{cur}}, \phi_{\text{cur}})$ obtida via `getVehicleTurretPosition(veh)` (ou `(0, 0)` se indisponível);
- Passo máximo de rotação da torreta por tick de `120ms`: $\Delta\theta_{\max} = \text{math.rad}(18.0) \approx 0.31416\text{ rad}$ ($\approx 150^\circ/\text{s}$, dando peso realista de tanque e permitindo que carros muito rápidos tentem flanquear de perto!).

1. **Heading desejado no mundo (graus MTA):**
   $$\psi_{\text{world}} = \text{computeHeadingMTA}(t_x - v_x,\; t_y - v_y)$$

2. **Diferença angular relativa ao chassi do Rhino (graus em $[-180, 180]$ e radianos em $[-\pi, \pi]$):**
   $$\Delta\psi_{\text{deg}} = \text{angleDiffDeg}(rz_v,\; \psi_{\text{world}})$$
   $$\theta_{\text{target}} = \text{math.rad}(\Delta\psi_{\text{deg}})$$

3. **Interpolação angular suave no círculo $[-\pi, \pi]$ (evitando salto em $\pm\pi$):**
   $$\delta\theta_{\text{deg}} = \text{angleDiffDeg}\big(\text{math.deg}(\theta_{\text{cur}}),\; \Delta\psi_{\text{deg}}\big)$$
   $$\text{step}_{\text{deg}} = \text{clamp}(\delta\theta_{\text{deg}},\; -18.0,\; 18.0)$$
   $$\theta_{\text{next}} = \text{math.rad}\big(\text{angleDiffDeg}(0,\; \text{math.deg}(\theta_{\text{cur}}) + \text{step}_{\text{deg}})\big)$$
   $$\text{aimErrorDeg} = |\delta\theta_{\text{deg}} - \text{step}_{\text{deg}}|$$

4. **Elevação vertical (Pitch $\phi_{\text{next}}$ em radianos):**
   - Altura do canhão da torreta do Rhino: $z_{\text{turret}} = v_z + 1.15$
   - Altura do centro do alvo: $z_{\text{aim}} = t_z + 0.45$
   - Distância planar: $d_{2D} = \max\big(1.0,\; \sqrt{(t_x - v_x)^2 + (t_y - v_y)^2}\big)$
   $$\phi_{\text{raw}} = \text{atan2}(z_{\text{aim}} - z_{\text{turret}},\; d_{2D}) - \text{math.rad}(rx_v \cdot \cos(\theta_{\text{next}}))$$
   $$\phi_{\text{next}} = \text{clamp}(\phi_{\text{raw}},\; -0.20,\; 0.45)$$

#### Lógica de Disparo do Canhão do Rhino (Rising-Edge Pulse + Cooldown + Safe Distance)
- **Constantes em `g_police_data.lua`:**
  ```lua
  M.RHINO_MIN_FIRE_DIST = 14.0      -- Não dispara à queima-roupa (< 14m apenas atropela!)
  M.RHINO_MAX_FIRE_DIST = 68.0      -- Alcance máximo do canhão
  M.RHINO_FIRE_COOLDOWN_MS = 3200   -- 1 disparo a cada 3.2 segundos (evita spam e recoil excessivo)
  M.RHINO_MAX_AIM_ERROR_DEG = 12.0  -- Só dispara quando a torreta estiver alinhada em <= 12 graus
  ```
- **Regras de disparo no `updateRhinoCannon(ped, veh, st, vx, vy, vz, rx, rz, tx, ty, tz, hasLOS, nowMs)`:**
  1. Calcular `yawRad, pitchRad, aimErrorDeg, dist3D = GtasaPoliceData.computeRhinoTurretAngles(...)`.
  2. Chamar `setVehicleTurretPosition(veh, yawRad, pitchRad)`.
  3. Verificar se pode disparar neste tick:
     - `hasLOS == true`
     - `dist3D >= GtasaPoliceData.RHINO_MIN_FIRE_DIST` (`14.0m`) e `dist3D <= GtasaPoliceData.RHINO_MAX_FIRE_DIST` (`68.0m`)
     - `aimErrorDeg <= GtasaPoliceData.RHINO_MAX_AIM_ERROR_DEG` (`12.0°`)
     - `(nowMs - (st.lastRhinoFireMs or -10000)) >= GtasaPoliceData.RHINO_FIRE_COOLDOWN_MS` (`3200ms`)
  4. **Gatilho por pulso de 1 tick (rising edge):**
     - Se todas as condições forem atendidas:
       - `st.lastRhinoFireMs = nowMs`
       - `st.rhinoFirePulse = true`
       - `setPedControlState(ped, "vehicle_fire", true)`
     - Caso contrário (nos ticks seguintes durante os `3200ms` de cooldown):
       - `st.rhinoFirePulse = false`
       - `setPedControlState(ped, "vehicle_fire", false)`
  5. **Condução do chassi do Rhino:**
     - O Rhino continua executando a direção normal de perseguição (`computeSteerForTarget` + desvio de obstáculos/paredes), **nunca desembarca** mesmo se `distToTarget < 22m`, e se o jogador estiver a `< 14.0m`, o Rhino avança com `accelerate = 1.0` para esmagar/empurrar o veículo do jogador sem explodir o próprio canhão à queima-roupa!

---

### 2.6. Desvio de Obstáculos, Muros e Prédios SEM Prejudicar o Ramming Proposital

#### Por que o Desvio de Obstáculos Policial precisa diferir do Tráfego Civil
1. **Detecção de muros, muretas e prédios (`checkBuildings = true`):** Se `checkBuildings` for `false` (como estava em `c_traffic_sync.lua:108`), viaturas policiais batem de frente em muros, quinas de prédios, pilares de viadutos e muretas de pontes e ficam acelerando infinitamente contra a parede.
2. **Prevenção de falso positivo em ladeiras (San Fierro):** O raio deve partir de `baseZ = vz + 1.0` (1 metro acima do centro do chassi) e seguir o vetor unitário 3D `(fwdX, fwdY, fwdZ)` extraído da matriz de transformação da viatura (`getElementMatrix(veh)`), de modo que o raio seja **paralelo à inclinação (pitch) da rampa**. Além disso, se `processLineOfSight` retornar uma superfície cujo vetor normal tem `normalZ > 0.75` (ou seja, chão/rampa inclinada e não parede vertical), o impacto é ignorado!
3. **Exclusão Crítica do Alvo para Preservar o Ramming/PIT:**
   - Uma viatura policial **quer** bater no veículo do jogador (`targetVeh`) e no jogador (`target` / `st.targets`)!
   - Se o raycast frontal detectar o carro do jogador e acionar `computeObstacleAvoidance`, a viatura vai frear ou desviar do jogador no último segundo em vez de fazer o PIT/Ramming!
   - Portanto, em `castPoliceObstacleRay`:
     - Construir um conjunto `targetElements` contendo todos os jogadores em `st.targets` (e `st.target`) **e** os veículos ocupados por qualquer um deles (`getPedOccupiedVehicle(t)`).
     - Quando `processLineOfSight` retornar `hit, hitX, hitY, hitZ, hitElement, normalX, normalY, normalZ`:
       1. Se `hitElement ~= nil and targetElements[hitElement] == true` → **retornar `false` (não é obstáculo, é o alvo de ramming!)**.
       2. Se `type(normalZ) == "number" and normalZ > 0.75` → **retornar `false` (transição de piso/ladeira)**.
       3. Se a distância até o ponto de impacto `dist2D(vx, vy, hitX, hitY)` for maior ou igual a `distToTarget - 2.5` quando `hasLOS == true` → **retornar `false` (o obstáculo está atrás/junto do alvo visível)**.

#### Especificação dos 3 Raios e Manobra de Unstuck Policial (`c_police_sync.lua` & `g_police_data.lua`)

```lua
-- Constantes de desvio de obstáculos policial em g_police_data.lua:
M.OBSTACLE_RAY_START_DIST = 3.2
M.OBSTACLE_RAY_CENTER_DIST = 11.5
M.OBSTACLE_RAY_SIDE_DIST = 9.5
M.OBSTACLE_FEELER_DEG = 25.0
M.POLICE_STUCK_MS = 1400
M.POLICE_REVERSE_DURATION_MS = 1350
```

```mermaid
flowchart TD
    A["updateVehiclePursuit (seat == 0)"] --> B{"Rhino (432)?"}
    B -- "Sim" --> C["Nunca desembarca; atualiza Torreta + Canhão (14m..68m)"]
    B -- "Não" --> D{"Alvo a pé OU carro < 10 km/h a <= 22m?"}
    D -- "Sim" --> E["Freia viatura (handbrake + brake) -> Servidor executa removePedFromVehicle"]
    D -- "Não" --> F["Calcula Goal: Waypoint A* (>38m) ou Ponto Preditivo / PIT (<=38m)"]
    C --> F
    F --> G["3 Raycasts 3D com checkBuildings=true (z+1.0, pitch paralelo)"]
    G --> H{"hitElement é o jogador/carro do alvo OU normalZ > 0.75?"}
    H -- "Sim" --> I["Ignora hit (Mantém Ramming/PIT com accelerate = 1.0!)"]
    H -- "Não" --> J["computePoliceObstacleAvoidance (contorno lateral ou ré unstuck 1.4s)"]
```

#### Função Pura `GtasaPoliceData.computePoliceObstacleAvoidance`
- **Entradas:** `(baseSteer, baseTargetKmh, centerHit, leftHit, rightHit, speedKmh, stuckMs, isReversing, reverseSteer, isRammingClose)`
- **Comportamento:**
  1. Se `isReversing == true`: mantém `mode = "reverse"`, `steer = reverseSteer`, `targetKmh = 0`.
  2. Se `stuckMs >= 1400` e `speedKmh < 3.5`: inicia manobra de ré (`startReverse = true`, `mode = "reverse"`), escolhendo `reverseSteer`:
     - Se `leftHit and not rightHit` → `reverseSteer = 0.9` (dá ré jogando a traseira para a esquerda / frente para a direita livre).
     - Se `rightHit and not leftHit` → `reverseSteer = -0.9` (dá ré jogando a frente para a esquerda livre).
     - Caso contrário → `reverseSteer = (baseSteer >= 0) and -0.9 or 0.9`.
     - Além disso, no cliente, se a viatura estava seguindo `st.waypoints[st.waypointIndex]` a `< 22m` quando travou, incrementa `st.waypointIndex = st.waypointIndex + 1` para pular o nó obstruído!
  3. Se `not centerHit`:
     - Se `not isRammingClose`: aplica leve repulsão lateral dos feelers (`leftHit` → `steer - 0.35`; `rightHit` → `steer + 0.35`).
     - Retorna `mode = "drive"`, `targetKmh = baseTargetKmh`.
  4. Se `centerHit == true`:
     - Se `not leftHit and rightHit`: contorna pela esquerda (`steer = 0.85`, `targetKmh = math.min(baseTargetKmh, 48.0)`, `mode = "avoid"`).
     - Se `leftHit and not rightHit`: contorna pela direita (`steer = -0.85`, `targetKmh = math.min(baseTargetKmh, 48.0)`, `mode = "avoid"`).
     - Se `not leftHit and not rightHit`: contorna pelo lado favorável ao `baseSteer` (`steer = (baseSteer < -0.05) and -0.85 or 0.85`, `targetKmh = math.min(baseTargetKmh, 48.0)`, `mode = "avoid"`).
     - Se todos os 3 raios estiverem bloqueados (`centerHit and leftHit and rightHit`): freia (`mode = "brake"`, `targetKmh = 0`) até o `stuckMs >= 1400` acionar a ré.

---

### 2.7. Combate a Pé Agressivo desde `1★` e Remoção Completa de `Busted`

#### Comportamento a Pé em `1★..6★` após Remoção de `Busted`
Com a remoção de `Busted` (*"ou o jogador morre, ou foge!"*):
- Em `c_police_sync.lua:169-204` (`updateFootPursuit`):
  - **Corrigir `s_main.lua:768`:**
    ```lua
    local weapons = profile.weapons or {}
    for wIdx = 1, #weapons do
        local isPrimary = (wIdx == #weapons) -- Última arma da lista é a arma de fogo principal!
        giveWeapon(ped, weapons[wIdx], 999, isPrimary)
    end
    ```
    Assim, em `1★` (`weapons = { 3, 22 }`), o policial recebe o cacetete (`3`) e a **Pistola (`22`) como arma ativa (`isPrimary = true`)**! Em `2★` (`{ 22, 25 }`) nasce com Shotgun (`25`) ativa; em `3★` (`{ 25, 29 }`) nasce com MP5 (`29`) ativa; em `4★..6★` nasce com M4 (`31`) ativa e MP5 (`29`) no slot 4.
  - **Em `updateFootPursuit` (`c_police_sync.lua:159-204`):**
    - Remover o bloco `if stars <= 1 then` que forçava todos os policiais de `1★` a correrem atrás do jogador apenas de cacetete (`aim_weapon = false`) para tentar acionar `Busted`.
    - Em todos os níveis `1★..6★`, se o policial possui arma de fogo (slots `2..5`), ele usa combate armado a distância (`dist <= GtasaPoliceData.SHOOT_RANGE` = `35.0m` e `hasLOS == true`), mirando com `setPedAimTarget(ped, tx, ty, tz + 0.4)` (com leve spread a pé `±0.45m` para permitir esquiva) e disparando em rajadas, avançando (`forwards = dist > 10.0`) se o jogador tentar abrir distância. Se `dist <= GtasaPoliceData.MELEE_RANGE` (`2.2m`) ou sem arma de fogo, executa ataque corpo a corpo.

#### Mapa Completo de Referências a `Busted` para Remoção Limpa

| Arquivo | Linhas Exatas | O que existe hoje | Ação Recomendada |
| :--- | :---: | :--- | :--- |
| [g_police_data.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/shared/g_police_data.lua#L9-L12) | `9–12` | `M.BUSTED_MAX_DIST = 3.5`, `M.BUSTED_MAX_SPEED_KMH = 5.0`, `M.BUSTED_DURATION_MS = 2500`, `M.BAIL_PER_STAR = 100` | **Remover** as 4 constantes de `Busted`. |
| [s_police_logic.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/server/s_police_logic.lua#L17-L29) | `23`, `218–250`, `278` | Campo `bustedProgressMs = 0` em `ensurePlayerRecord`, função `M.updateBustedProgress(...)`, e reset `rec.bustedProgressMs = 0` em `updateEscapeDecay`. | **Remover** `bustedProgressMs` e `M.updateBustedProgress`. |
| [s_main.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/server/s_main.lua#L827-L925) | `827–867`, `892–925` | `checkPlayerSightAndNearestCop`, `computePlayerSpeedKmh` (manter `computePlayerSpeedKmh` pois será usado na condição de desembarque `< 10 km/h`!), e o bloco `updateBustedProgress` + `triggerBustedRespawn` em `policeTick()`. | **Remover** `updateBustedProgress` e a chamada a `exports.gtasa_world:triggerBustedRespawn(p, bail)` do `policeTick()`. Simplificar `checkPlayerSightAndNearestCop` para `hasPlayerActiveLOS(player, nowMs)` (se necessário) e manter apenas `GtasaPoliceLogic.updateEscapeDecay(policeState, p, false, nowMs)`. |
| [test_police.lua](file:///C:/Projetos/MTAresources/tests/gtasa_police/test_police.lua#L104-L1179) | `104`, `336–342`, `351`, `578–611`, `843–893`, `1093–1179` | Mock `bustedCalls`, teste unitário de `updateBustedProgress` (`578–611`), teste de integração server de `Busted` (`843–893`), e asserção de `Busted` no final do teste `[B2]` (`1163–1179`). | **Remover** os 2 testes exclusivos de `Busted` (`578–611` e `843–893`), substituir a parte final do teste `[B2]` (`1163–1179`) por verificação de desembarque/combate e anti-spoof de `reportLOS`, e adicionar os novos testes de Desembarque, Drive-By, Rhino 6★ e Desvio de Obstáculos. |
| [test_open_world_e2e.lua](file:///C:/Projetos/MTAresources/tests/integration/test_open_world_e2e.lua#L550-L603) | `550–603` | Teste E2E #4: `"4) Busted bail never goes negative, Wasted respawns at hospital, and /salvar persists SQLite"`. Nas linhas `556–590` testa Busted via `reportLOS`, e nas linhas `591–683` testa Wasted hospital fee (incluindo clamp de saldo nunca negativo) + Ammu-Nation + `/salvar` SQLite. | **Atualizar** as linhas `550–603` do Teste E2E #4: em vez de o jogador ser preso (`Busted`) ao ficar parado perto do policial, verificar que o policial **desembarca da viatura (`getPedOccupiedVehicle(cop) == false`)** quando o jogador está a pé/parado a `< 22m`, e testar o clamp de saldo nunca negativo (`setPlayerMoney(p1, 50)` < `$100` hospital fee → `getPlayerMoney(p1) == 0`) diretamente no fluxo de **Wasted**! |
| `gtasa_world` ([meta.xml](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_world/meta.xml#L17), [s_main.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_world/server/s_main.lua#L367), [test_world.lua](file:///C:/Projetos/MTAresources/tests/gtasa_world/test_world.lua#L811)) | `meta.xml:17`, `s_main.lua:367–413` | `gtasa_world` exporta `triggerBustedRespawn` e `tests/gtasa_world/test_world.lua:811-843` chama `triggerBustedRespawn(p1, 300)` diretamente. | **Atenção:** Como o Handoff (`linha 38`) especifica *"Remover mecânica de Busted em `gtasa_police/server/s_police_logic.lua` e `s_main.lua` (e ajustar os testes correspondentes em `tests/gtasa_police/test_police.lua` e `tests/integration/test_open_world_e2e.lua`)"*, `gtasa_police` nunca mais chamará `triggerBustedRespawn`. Manter a função exportada em `gtasa_world` evita quebrar `tests/gtasa_world/test_world.lua` sem necessidade. |

---

## 3. Fluxos Client ↔ Server, Rate-Limits, Anti-Spoof e Edge Cases Coop

### 3.1. Fluxo de Eventos e Validações Anti-Spoof

```mermaid
sequenceDiagram
    participant C as Client Syncer (c_police_sync.lua)
    participant S as Server (gtasa_police/server/s_main.lua)
    participant Nav as Server (gtasa_nav)

    Note over S: policeTick() a cada 500ms
    S->>Nav: findPath (se stars >= 3 e intercept refresh 2000ms)
    S->>S: Avalia shouldUnitDismount (dist <= 22m, alvo a pé ou < 10 km/h, model ~= 432)
    alt Deve Desembarcar
        S->>S: removePedFromVehicle(ped) + posiciona lateralmente (±1.9m) + rotaciona para alvo
    else Alvo fugiu > 42m após >= 4.5s desembarcado
        S->>S: warpPedIntoVehicle(ped, unit.vehicle, seat) (Re-embarque)
    end
    S->>C: triggerClientEvent(syncer, "gtasa:policeSyncState", payload)

    Note over C: syncTick() a cada 120ms (isElementSyncer(ped) or isElementSyncer(veh))
    C->>C: Verifica isLineOfSightClear para todos st.targets
    C->>S: triggerServerEvent("gtasa:police:reportLOS", resourceRoot, ped, cand, hasLOS) [throttle 500ms]
    S->>S: Valida sender == syncer(ped) OR sender == syncer(veh)
    S->>S: Valida target in unit.eligibleTargets, interior/dim iguais, dist3D <= 120m
    S->>S: Atualiza lastSeenMs (reseta timer de decay 45s/75s/150s)

    alt Policial em Viatura (seat 0)
        C->>C: 3 Raycasts 3D (checkBuildings=true, ignora target/targetVeh e normalZ > 0.75)
        C->>C: Dirige (Waypoints A* ou Lead/PIT Ramming a 125-140 km/h, ou Ré Unstuck 1.4s)
    end
    alt Policial em Viatura (stars >= 3, model ~= 432)
        C->>C: Drive-By: setPedWeaponSlot + setPedDoingGangDriveby(true) + setPedAimTarget(com spread) + "vehicle_fire"
    end
    alt Policial em Rhino (model == 432, seat 0)
        C->>C: setVehicleTurretPosition(veh, yawRad, pitchRad) + Pulso "vehicle_fire" (14m..68m, cooldown 3.2s, erro <= 12°)
    end
    alt Policial a Pé (stars 1..6)
        C->>C: Combate armado (dist <= 35m com LOS: setPedAimTarget + "aim_weapon" + "fire") ou perseguição sprint
    end
```

### 3.2. Matriz de Rate-Limits e Segurança Server-Side
1. **`gtasa:police:reportLOS(copPed, targetPlayer, hasLOS)`:**
   - **Check de Syncer Duplo:** `getElementSyncer(copPed) == client or (isElement(occVeh) and getElementSyncer(occVeh) == client)`.
   - **Check de Pertencimento:** `isTargetEligibleForUnit(unit, targetPlayer)` (impede que um cliente reporte falso LOS para um amigo procurado em outro cluster do mapa).
   - **Throttle Server-Side:** `500ms` por tupla `(client, copPed, targetPlayer)`.
   - **Check Geométrico Server-Side:** Quando `hasLOS == true`, exige mesmo `interior` e `dimension` e `dist3D(copPed, targetPlayer) <= 120.0m`.
2. **Desembarque e Re-embarque 100% Autoritativos no Servidor (`policeTick` a cada `500ms`):**
   - Nenhuma coordenada de teleporte de policial vem do cliente. O servidor calcula `(outX, outY, outZ)` a partir de `getElementPosition(unit.vehicle)` e `getElementRotation(unit.vehicle)` no próprio servidor, eliminando qualquer vetor de exploit onde um cliente malicioso tente teleportar policiais para longe.

### 3.3. Edge Cases Cooperativos (2+ Jogadores Procurados, Troca de Syncer, Capotamento)

1. **Coop: 2+ Jogadores Procurados no Mesmo Carro (Motorista + Cúmplices):**
   - `unit.eligibleTargets` contém todos os ocupantes procurados do carro (`collectClusterEligibleTargets` em `s_main.lua:638`).
   - Se o motorista parar o carro (`speedKmh < 10.0`), as viaturas próximas desembarcam os policiais e cada policial engaja seu `unit.target` (distribuído round-robin por `pickBalancedTargetForCluster`), enquanto os passageiros de viaturas `3★+` em aproximação fazem drive-by contra o veículo.
   - Os raycasts de obstáculos ignoram **tanto o veículo quanto todos os jogadores em `st.targets`**, garantindo que todas as viaturas do cluster possam fazer ramming/PIT no carro compartilhado.
2. **Coop: Jogador A (a pé) e Jogador B (em carro rápido) no mesmo cluster (< 200m):**
   - Como `pickBalancedTargetForCluster` (`s_main.lua:697`) distribui as unidades round-robin entre `Jugador A` e `Jugador B`:
   - As unidades cujo `unit.target == Jogador A` (a pé) vão frear ao chegar a `< 22m` de `A` e desembarcar para atirar em `A` a pé.
   - As unidades cujo `unit.target == Jogador B` (em carro rápido) **não** desembarcam ao passar perto de `A`; elas continuam motorizadas perseguindo e fazendo PIT/ramming e drive-by em `B`!
3. **Troca de Syncer em Movimento (`onElementStartSync`):**
   - Quando uma viatura cruza o raio entre `Jogador A` e `Jogador B` e o MTA transfere o syncer da viatura ou do policial para `Jogador B`, `handleElementStartSync` (escutando tanto `policePeds[source]` quanto `policeVehicles[source]`) envia imediatamente `gtasa:policeSyncState` para `Jogador B`.
   - No cliente de `Jogador A` (antigo syncer), `isLocalSync` passa a ser `false` no próximo `syncTick` (`120ms`). **Detalhe importante:** ao detectar transição de `wasSynced == true` para `isLocalSync == false`, o cliente antigo deve chamar `clearVehicleControls(ped)` e `clearFootControls(ped)` uma única vez para não deixar teclas virtuais presas localmente.
4. **Viatura Destruída, Roubada ou Capotada:**
   - **Explosão (`onVehicleExplode`):** `s_main.lua:1438` já desvincula `unit.vehicle = nil`, libera o slot de veículo e agenda `scheduleWreckCleanup(veh)` (`10s`). Se ainda houver policiais vivos em `unit.peds` (que já tinham desembarcado), a unidade continua ativa a pé ancorada em `unit.peds[1]`!
   - **Roubo de Viatura (`onPlayerVehicleEnter` no `seat 0`):** `s_main.lua:1261` já desvincula `unit.vehicle = nil` e move para `stolenPoliceVehicles[vehicle] = true`, mantendo os policiais que foram ejetados/desembarcados lutando a pé e impedindo que o re-embarque (`reboardUnitPeds`) tente colocar policiais de volta em uma viatura roubada pelo jogador!
   - **Viatura Capotada (Upside-Down):** Se a viatura capotar (`|rx| > 110°` ou `|ry| > 110°` em `getElementRotation(unit.vehicle)`) com policiais dentro e `speedKmh < 5.0`, o servidor no `policeTick()` deve forçar `dismountUnitPeds(unit, nowMs)` imediatamente (mesmo longe do alvo!) e desvincular a viatura capotada, evitando que os policiais morram queimados passivamente dentro da viatura virada de cabeça para baixo! (Comportamento fiel ao `EVENT_VEHICLE_ON_FIRE (79) -> TASK_COMPLEX_FLEE_CAR (706)` do `Cop.ped` nativo!).

---

## 4. Novos Mocks Necessários em `tests/harness/mta_mock.lua`

A inspeção de [mta_mock.lua](file:///C:/Projetos/MTAresources/tests/harness/mta_mock.lua) mostrou que `removePedFromVehicle` (linha 680) e `getElementSyncer`/`setElementSyncer` (linhas 611–634) **já existem**, mas as funções abaixo precisam ser adicionadas ao `api` de `mta_mock.lua` para permitir testes unitários e de integração completos do Bloco A sem depender de stubs manuais ad-hoc:

| Função MTA:SA 1.6 | Estado em `mta_mock.lua` | Implementação Recomendada no Mock |
| :--- | :---: | :--- |
| `setVehicleTurretPosition(veh, rx, ry)` | **Ausente** | Validar `veh._type == "vehicle"`, gravar `veh.turretPos = { tonumber(rx) or 0, tonumber(ry) or 0 }`, retornar `true`. |
| `getVehicleTurretPosition(veh)` | **Ausente** | Validar `veh._type == "vehicle"`, retornar `veh.turretPos[1], veh.turretPos[2]` (default `0, 0`). |
| `setPedDoingGangDriveby(ped, stateVal)` | **Ausente** | Validar `ped._type == "ped" or ped._type == "player"`, gravar `ped.gangDriveby = (stateVal == true)`, retornar `true`. |
| `isPedDoingGangDriveby(ped)` | **Ausente** | Validar `ped`, retornar `ped.gangDriveby == true`. |
| `isElementSyncer(elem)` | **Ausente** | Validar `elem`, retornar `(elem.syncer ~= nil and elem.syncer == _G.localPlayer) or (elem.isLocalSyncer == true)`. |
| `setPedControlState(ped, ctrl, stateVal)` | **Ausente** | Gravar `ped.controls[ctrl] = (stateVal == true)`, retornar `true`. |
| `getPedControlState(ped, ctrl)` | **Ausente** | Retornar `(ped.controls and ped.controls[ctrl]) == true`. |
| `setPedAnalogControlState(ped, ctrl, val)` | **Ausente** | Gravar `ped.analogControls[ctrl] = math.max(0, math.min(1, tonumber(val) or 0))`, retornar `true`. |
| `getPedAnalogControlState(ped, ctrl)` | **Ausente** | Retornar `(ped.analogControls and ped.analogControls[ctrl]) or 0`. |
| `setPedAimTarget(ped, x, y, z)` | **Ausente** | Gravar `ped.aimTarget = { tonumber(x) or 0, tonumber(y) or 0, tonumber(z) or 0 }`, retornar `true`. |
| `getVehicleMaxPassengers(veh)` | **Ausente** | Consultar tabela por `veh.model` (`[432]=0, [523]=0, [599]=1, [433]=1`, default `3`). |
| `getElementMatrix(elem)` | **Ausente** | Calcular matriz `4x4` ortonormal a partir de `elem.pos` e `elem.rot` (`rx, ry, rz` em graus). |
| `isLineOfSightClear(...)` | **Ausente** | Retornar `true` por padrão (ou delegar para callback configurável `M.setLineOfSightHandler(fn)`). |
| `processLineOfSight(...)` | **Ausente** | Retornar `false` por padrão (ou delegar para callback configurável `M.setProcessLineOfSightHandler(fn)`). |

---

## 5. Plano de Implementação e Testes (Strict Lua 5.1.5)

### 5.1. Resumo das Alterações por Arquivo (Para a Fase de Execução)

1. **`resources/[gtasa-world]/gtasa_police/shared/g_police_data.lua`:**
   - Remover `BUSTED_MAX_DIST`, `BUSTED_MAX_SPEED_KMH`, `BUSTED_DURATION_MS`, `BAIL_PER_STAR`.
   - Atualizar `SHOOT_RANGE = 35.0`, adicionar constantes de Desembarque/Re-embarque (`DISMOUNT_TARGET_MAX_SPEED_KMH = 10.0`, `DISMOUNT_VEH_MAX_SPEED_KMH = 28.0`, `DISMOUNT_LATERAL_OFFSET = 1.9`, `REBOARD_DIST = 42.0`, `REBOARD_MAX_VEH_DIST = 26.0`, `REBOARD_COOLDOWN_MS = 4500`), Drive-By (`DRIVEBY_RANGE = 38.0`, `DRIVEBY_SPREAD_XY = 1.35`, `DRIVEBY_SPREAD_Z = 0.45`), Rhino (`RHINO_MIN_FIRE_DIST = 14.0`, `RHINO_MAX_FIRE_DIST = 68.0`, `RHINO_FIRE_COOLDOWN_MS = 3200`, `RHINO_MAX_AIM_ERROR_DEG = 12.0`, `RHINO_TURRET_STEP_DEG = 18.0`) e Obstáculos (`OBSTACLE_RAY_START_DIST = 3.2`, `OBSTACLE_RAY_CENTER_DIST = 11.5`, `OBSTACLE_RAY_SIDE_DIST = 9.5`, `POLICE_STUCK_MS = 1400`, `POLICE_REVERSE_DURATION_MS = 1350`).
   - Em `M.ESCALATION[6]`, atualizar `weapons = { 29, 31 }` (garantindo MP5 slot 4 + M4 slot 5).
   - Adicionar helpers matemáticos puros:
     - `M.computeDismountTransform(vx, vy, vz, rz, seat, tx, ty)`
     - `M.computePursuitTargetPoint(vx, vy, rz, vcx, vcy, tx, ty, rzt, vtx, vty)`
     - `M.computeDrivebyAimPoint(tx, ty, tz, seat, nowMs)`
     - `M.computeRhinoTurretAngles(vx, vy, vz, rx, rz, tx, ty, tz, curYawRad, curPitchRad, maxStepDeg)`
     - `M.computePoliceObstacleAvoidance(baseSteer, baseTargetKmh, centerHit, leftHit, rightHit, speedKmh, stuckMs, isReversing, reverseSteer, isRammingClose)`

2. **`resources/[gtasa-world]/gtasa_police/server/s_police_logic.lua`:**
   - Remover `bustedProgressMs` e `M.updateBustedProgress`.
   - Adicionar funções puras testáveis:
     - `M.shouldUnitDismount(vehModel, distToTarget, copVehSpeedKmh, targetInVeh, targetSpeedKmh, isVehFlipped)`
     - `M.shouldUnitReboard(vehModel, distToTarget, dismountedAtMs, nowMs)`

3. **`resources/[gtasa-world]/gtasa_police/server/s_main.lua`:**
   - Em `spawnPoliceUnit` (linha 768): trocar `local isPrimary = (wIdx == 1)` por `local isPrimary = (wIdx == #weapons)`.
   - Em `policeTick` (linhas 892–925): remover `updateBustedProgress` e `triggerBustedRespawn`; manter `updateEscapeDecay`.
   - Em `policeTick` (loop de unidades ativas): adicionar `dismountUnitPeds(unit, nowMs)` (quando `shouldUnitDismount` for verdadeiro ou viatura capotada) e `reboardUnitPeds(unit, nowMs)` (quando o alvo se afastar `> 42m` após `>= 4.5s`).
   - Em `sendPedSyncState` (linha 248), `handleElementStartSync` (linha 1488) e `handleReportLOS` (linha 1573): suportar syncer da viatura (`getElementSyncer(occVeh)`) além de `getElementSyncer(copPed)`.

4. **`resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua`:**
   - Em `syncTick`: checar `isElementSyncer(ped) or (isElement(occVeh) and isElementSyncer(occVeh))` e limpar controles ao perder sync.
   - Em `updateVehiclePursuit`:
     - Se `getElementModel(veh) == 432`: nunca frear para desembarcar; executar `updateRhinoCannon` (girando torreta via `setVehicleTurretPosition` e pulsando `"vehicle_fire"` a cada `3.2s` quando alinhado entre `14m` e `68m`) + condução agressiva.
     - Se `getElementModel(veh) ~= 432`:
       - Para `seat == 0`: se alvo a pé ou `< 10 km/h` a `<= 22m`, frear viatura (`brake_reverse = 1.0`, `handbrake = true`) para o desembarque server-side; caso contrário, calcular ponto preditivo/PIT (`computePursuitTargetPoint`), executar `detectPoliceObstacles3Ray` (`checkBuildings = true`, ignorando `target`/`targetVeh` e `normalZ > 0.75`) + `computePoliceObstacleAvoidance` (contorno ou ré de `1.35s` quando preso por `>= 1.4s`) e acelerar até `125–140 km/h`.
       - Para todos os assentos (`seat >= 1` e `seat == 0` alinhado) com `stars >= 3`: executar `updatePoliceDriveby` (`setPedWeaponSlot` + `setPedDoingGangDriveby(ped, true)` + `setPedAimTarget` com spread + rajadas de `"vehicle_fire"`).
   - Em `updateFootPursuit`:
     - Desativar `setPedDoingGangDriveby(ped, false)` caso ainda ativo.
     - Combate letal em `1★..6★` usando arma de fogo até `35m` com LOS (ou cacetete se `< 2.2m` / sem arma de fogo).

### 5.2. Plano de Testes Unitários e de Integração (Lua 5.1.5)

1. **`tests/gtasa_police/test_police.lua`:**
   - **Remover:** testes de `updateBustedProgress` e `triggerBustedRespawn`.
   - **Adicionar em `shared data & pure logic`:**
     - `computes dismount lateral/longitudinal transforms per seat (0..3) without overlapping vehicle hull`
     - `evaluates shouldUnitDismount for foot target, slow vehicle (<10 km/h), moving vehicle (>=10 km/h), flipped cruiser, and never dismounts Rhino (432)`
     - `computes predictive pursuit lead point and rear-quarter PIT target for moving vehicles`
     - `computes Rhino turret relative yaw/pitch in radians with smooth step clamping and [-0.20, 0.45] pitch bounds`
     - `computes police obstacle avoidance (left/right contour, 1.4s unstuck reverse, and ramming override)`
   - **Adicionar em `server adapter integration`:**
     - `dismounts police peds server-side via removePedFromVehicle when target is on foot or in slow car (<10 km/h) and reboards when target flees >42m`
     - `accepts reportLOS when client is syncer of the occupied police vehicle even if ped syncer differs, and resends sync state on vehicle onElementStartSync`
     - `equips primary firearm as active weapon across 1..6 stars (pistol at 1*, MP5 at 3*, M4+MP5 at 6*)`
   - **Adicionar em `client Syncer controller`:**
     - `engages 3*+ gang drive-by for passengers and aligned driver using setPedWeaponSlot, setPedDoingGangDriveby, spread aim, and vehicle_fire bursts`
     - `rotates 6* Rhino (432) turret in radians toward target, pulses vehicle_fire with 3.2s cooldown between 14m..68m, and suppresses cannon fire <14m`
     - `avoids buildings/walls with checkBuildings=true and reverses when stuck, while ignoring target vehicle during intentional ramming`
     - `fires lethal weapon on foot at 1*..6* without attempting Busted arrest`

2. **`tests/integration/test_open_world_e2e.lua`:**
   - Atualizar o Teste #4 (`linhas 550–603`): verificar que a polícia de `2★` desembarca (`getPedOccupiedVehicle(cop) == false`) para combater o jogador parado em vez de acionar `Busted`, e validar que a taxa de hospital (`Wasted`) com saldo `$50 < $100` nunca deixa o saldo negativo (`getPlayerMoney(p1) == 0`), mantendo intacta toda a verificação de respawn no hospital, compra de Desert Eagle na Ammu-Nation e persistência SQLite via `/salvar`.
