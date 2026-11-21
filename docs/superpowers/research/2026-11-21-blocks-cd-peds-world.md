# Deep Research — Blocos C & D (Pedestres Agressivos, Atropelamento, NPCs Armados & Assalto a Lojas)

**Data:** 2026-11-21  
**Escopo:** Pesquisa técnica profunda para implementação dos Blocos C e D do [handoff Playtest v2](file:///C:/Projetos/MTAresources/docs/superpowers/handoff/2026-11-21-playtest-v2-handoff.md)  
**Target runtime:** MTA:SA `>= 1.6.0-9.22279.0` (`Strict Lua 5.1.5`, `<oop>false</oop>`, `cache="false"` em scripts `client`/`shared`)  
**Status:** Documento de pesquisa (nenhum código-fonte ou teste foi alterado).

---

## 1. Sumário Executivo & Armadilhas Críticas Descobertas

1. **`onPedDamage` NÃO existe no servidor no MTA:SA 1.6** — ele existe apenas no cliente (`onClientPedDamage`). Atualmente:
   - [gtasa_peds/server/s_main.lua#L794](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_peds/server/s_main.lua#L794) registra `addEventHandler("onPedDamage", root, handlePedDamage)`, que **nunca dispara em produção**.
   - **Achado adicional crítico:** [gtasa_police/server/s_main.lua#L1822](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/server/s_main.lua#L1822) também depende de `addEventHandler("onPedDamage", root, handlePedDamage)` para chamar `addCrime(player, "ped_assault")` ([s_main.lua#L1336](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/server/s_main.lua#L1336)). Logo, agressão não-fatal e atropelamento não-fatal também não estão gerando crime `ped_assault` (1★) no jogo real!
2. **Multiplicação de eventos no Coop via `onClientPedDamage`:** No MTA:SA, `onClientPedDamage` dispara em **todos os clientes** que possuem o ped em stream, não apenas no atacante ou no syncer. Filtrar estritamente por `attacker == localPlayer` (a pé/arma) ou `getElementType(attacker) == "vehicle" and getVehicleOccupant(attacker, 0) == localPlayer` (atropelamento) garante que **exatamente 1 cliente** reporte ao servidor.
3. **Colisão de testes existentes com `armed_ped_chance`:** Os testes em [test_peds.lua#L441-L499](file:///C:/Projetos/MTAresources/tests/gtasa_peds/test_peds.lua#L441-L499) e [test_open_world_e2e.lua#L471-L548](file:///C:/Projetos/MTAresources/tests/integration/test_open_world_e2e.lua#L471-L548) assumem que `angry_ped_chance = 1.0` faz todo ped reagir com `fight_melee`. Se `armed_ped_chance` (padrão `0.12` ou `0.15`) entrar sem cuidado nos mocks/roll, peds armados passarão a entrar em `fight_gun`, causando flakiness se os testes não isolarem `armed_ped_chance`.
4. **Contrato de 9 parâmetros em `gtasa_core`:** Adicionar `armed_ped_chance` altera `GtasaConfigSchema.KEYS` de 9 para 10 parâmetros ([g_config_schema.lua#L5-L15](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_core/shared/g_config_schema.lua#L5-L15)), exige `<setting name="*armed_ped_chance" ... />` em [gtasa_core/meta.xml#L15-L25](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_core/meta.xml#L15-L25) e atualização do teste em [test_core.lua#L120-L167](file:///C:/Projetos/MTAresources/tests/gtasa_core/test_core.lua#L120-L167).
5. **Animação do caixa em loop (`SHP_HandsUp_Scr`) + Áudio 3D em interiores:**
   - A chamada atual em [gtasa_world/server/s_main.lua#L907](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_world/server/s_main.lua#L907) (`setPedAnimation(clerkPed, "ROB_BANK", "SHP_HandsUp_Scr")`) usa `loop = true` por padrão. Com `(-1, false, false, false, true)` ele congela com as mãos erguidas até `setPedAnimation(ped, false)`.
   - Os sons nativos de grito foram verificados diretamente em `sfxbrowser.zip` (`sfxBrowser_data.lua`): **`pain_a` bank `1` sounds `88..130`** (`VOICE_PAIN_FEMALE` — Burger Shot skin `205`) e **`pain_a` bank `2` sounds `69..100`** (`VOICE_PAIN_MALE` — Cluckin' Bell `167`, Pizza `155`, Ammu-Nation `179`), além dos bancos dedicados de atendentes em **`spc_fa` (`11`, `13`, `15`, `17`)**.
   - **Armadilha de interior:** `playSFX3D` cria o elemento de som no `interior 0` / `dimension 0` por padrão; é obrigatório aplicar `setElementInterior(snd, storeInterior)` e `setElementDimension(snd, storeDimension)` para o som ser ouvido dentro da loja!

---

## 2. Análise das Fontes Nativas do GTA:SA

Arquivos inspecionados em `D:\JogosSTEAM\steamapps\common\Grand Theft Auto San Andreas\data\`:

### 2.1. Decision Makers (`data\Decision\PedEvent.txt`, `m_norm.ped`, `m_tough.ped`, `GangMbr.ped`, `Allowed\R_*.ped`)
Em `PedEvent.txt`, os eventos centrais ligados a este escopo são:
- `9` = `EVENT_DAMAGE`
- `12` = `EVENT_POTENTIAL_GET_RUN_OVER`
- `15` = `EVENT_SHOT_FIRED`
- `31` = `EVENT_GUN_AIMED_AT`
- `43` = `EVENT_GOT_KNOCKED_OVER_BY_CAR`
- `65` = `EVENT_SEEN_PANICKED_PED`

Nos arquivos de decisão (`Allowed/R_Norm.ped`, `Allowed/R_Tough.ped`, `Allowed/R_Weak.ped`, `Allowed/GangMbr.ped` e raiz `m_norm.ped`, `m_tough.ped`, `GangMbr.ped`):
- **Civis comuns (`m_norm.ped` / `m_tough.ped`):** diante de `EVENT_DAMAGE (9)`, possuem resposta mista entre lutar (`200` / `415`) ou fugir (`1000` / `1700`), enquanto `EVENT_SHOT_FIRED (15)` e `EVENT_GOT_KNOCKED_OVER_BY_CAR (43)` disparam fuga (`911`/`300`) e reação de pânico.
- **Pedestres difíceis (`Allowed/R_Tough.ped`):** em `EVENT_DAMAGE (9)`, têm peso alto para contra-atacar (`726` / `251`), e em `EVENT_SEEN_PANICKED_PED (65)` investigam/reagem em vez de fugir cegamente como `R_Weak.ped`.
- **Gangues (`Allowed/GangMbr.ped`):** em `EVENT_DAMAGE (9)`, `EVENT_SHOT_FIRED (15)` e `EVENT_GUN_AIMED_AT (31)`, respondem com `1200` (engajamento hostil imediato), sem fugir.

**Tradução para nossa IA coop em MTA:SA:** O GTA:SA singleplayer mantém a rua viva porque *mesmo pedestres normais* frequentemente partem para a briga quando agredidos no corpo a corpo, e gangues/criminosos reagem armados. No servidor MTA, onde a IA do GTA:SA é substituída pela nossa máquina de estados (`gtasa_peds`), replicar isso exige:
1. Alta chance de revide corpo a corpo (`75%–85%`) em dano melee (`0..15`), inclusive para peds `"calm"`/`"normal"`.
2. Um subtipo `"armed"` (inspirado em `GANG1..GANG8` + `CRIMINAL` + `STAT_TOUGH_GUY`) que saca arma e troca tiro (`fight_gun`) quando provocado.
3. Propagação de pânico em raio (`~25m`) quando há atropelamento (`EVENT_GOT_KNOCKED_OVER_BY_CAR` / `EVENT_SEEN_PANICKED_PED`), preservando quem já está em combate próximo.

### 2.2. Temperamentos, Grupos e Skins (`ped.dat`, `pedstats.dat`, `pedgrp.dat`, `peds.ide`)
De `pedstats.dat`:
- `STAT_STREET_GUY` / `STAT_STREET_GIRL`: `Fear=45`, `Temper=30`, `ShootingRate=40`
- `STAT_TOUGH_GUY` / `STAT_TOUGH_GIRL`: `Fear=30`, `Temper=70`, `ShootingRate=55` (`50` female)
- `STAT_GANG1..10`: `Fear=20`, `Temper=65`, `ShootingRate=45`
- `STAT_CRIMINAL`: `Fear=30`, `Temper=55`, `ShootingRate=60`

De `pedgrp.dat` + `peds.ide` (skins válidas para subtipo `"armed"`, evitando `0` [CJ], `280..288` [polícia/exército] e `INVALID_SKINS` de `gtasa_freeroam/shared/g_freeroam_data.lua`):

| Região | Facções / Arquétipos (`peds.ide` + `pedgrp.dat`) | Skin IDs Verificados |
| :--- | :--- | :--- |
| **LS** | Grove (`FAM1..3`), Ballas (`BALLAS1..3`), Vagos (`LSV1..3`), Aztecas (`VLA1..3`), Criminosos/Dealers (`BMYCR`, `HMYCR`, `BMYDRUG`, `WMYDRUG`, `HMYDRUG`, `WBDYG1..2`) | `21, 24, 25, 28, 29, 30, 47, 102, 103, 104, 105, 106, 107, 108, 109, 110, 114, 115, 116` |
| **SF** | San Fierro Rifa (`SFR1..3`), Da Nang Boys (`DNB1..3`), Triads (`TRIADA`, `TRIADB`, `TRIBOSS`), Bikers (`BIKERA`, `BIKERB`), Criminosos SF (`SWMYCR`, `SHMYCR`) | `117, 118, 120, 121, 122, 123, 173, 174, 175, 223, 247, 248, 250` |
| **LV** | Mafia (`MAFFA`, `MAFFB`, `MAFBOSS`, `VMAFF1..4`), Criminosos LV (`VWMYCR`, `VBMYCR`, `VHMYCR`), Bouncers/Security (`BMYBOUN`, `WMYBOUN`) | `111, 112, 113, 124, 125, 126, 127, 163, 164, 181, 183, 184` |
| **COUNTRYSIDE** | Criminosos/Rural Tough (`WMYCR`, `BIKDRUG`, `DWMYLC1..2`, `DNMYLC`, `CWMYFR`, `CWMYHB1..2`) | `34, 100, 128, 161, 162, 200, 202, 254` |

*(Observação: Algumas dessas skins como `24, 25, 28, 29, 30, 47, 124, 128, 161, 162, 223` já constam em `GtasaPedsData.SKINS_BY_REGION`; para `"armed"` convém ter `ARMED_SKINS_BY_REGION` dedicado com gangues/criminosos/capangas para dar leitura visual imediata de "esse cara pode estar armado!")*

### 2.3. Skins & Vozes dos Atendentes de Loja (`peds.ide`)
Verificado em `peds.ide` contra `GtasaWorldData.INTERIORS` ([g_world_data.lua#L223-L590](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_world/shared/g_world_data.lua#L223-L590)):

| Loja (`gtasa_world`) | Skin ID | Modelo `peds.ide` | PedType & Voice em `peds.ide` | Gênero |
| :--- | :---: | :--- | :--- | :--- |
| `burgershot_ls`, `burgershot_sf` | `205` | `WFYBURG` | `PED_TYPE_GFD`, `VOICE_GFD_WFYBURG` | Feminino |
| `cluckinbell_ls`, `cluckinbell_lv` | `167` | `WMYBELL` | `PED_TYPE_GFD`, `VOICE_GFD_WMYBELL` | Masculino |
| `pizza_ls` | `155` | `WMYPIZZ` | `PED_TYPE_GFD`, `VOICE_GFD_WMYPIZZ` | Masculino |
| `ammu_*` (todas as 9 lojas) | `179` | `WMYAMMO` | `PED_TYPE_GFD`, `VOICE_GFD_WMYAMMO` | Masculino |

---

## 3. Verificação Oficial no `sfxbrowser.zip` (MTA:SA 1.6)

Inspecionado `C:\Program Files (x86)\MTA San Andreas 1.6\server\mods\deathmatch\resources\[gameplay]\sfxbrowser.zip` (`sfxBrowser.lua` e `sfxBrowser_data.lua`).

### 3.1. Convenção de Índices de `playSFX` / `playSFX3D`
Em `sfxBrowser.lua`:
- `self.m_CurrentBank = selectedRow` (0-based; acessa `self.ms_Data[container][bank + 1]`).
- `for i = 0, numSounds - 1 do ... end` (0-based).
- Chamada: `playSFX(container, bankId, soundId, looped)` (e `playSFX3D(container, bankId, soundId, x, y, z, looped)`).
- Os **9 containers** suportados em `sfxBrowser_data.lua` coincidem 1:1 com os arquivos em `GTA San Andreas\audio\SFX\`: `feet`, `genrl`, `pain_a`, `script`, `spc_ea`, `spc_fa`, `spc_ga`, `spc_na`, `spc_pa`.

### 3.2. Containers, Banks e Sound IDs Verificados para Grito / Pânico / Loja

#### A) Container `pain_a` (3 banks — **Gritos explícitos e verificados por faixa**)
- **Bank `0` (`VOICE_PAIN_CARL`, `num = 169`):** respiração, tosse, gemidos do CJ (`0..168`).
- **Bank `1` (`VOICE_PAIN_FEMALE`, `num = 131`):**
  - `001-025` Coughing → 0-based `0..24`
  - `026-088` Short Groans of Pain → 0-based `25..87`
  - **`089-131` Screams of Pain → 0-based `88..130`** ✅ *(Ideal para `burgershot_*`, skin `205` `WFYBURG`)*
- **Bank `2` (`VOICE_PAIN_MALE`, `num = 101`):**
  - `001-007` Coughing → 0-based `0..6`
  - `008-069` Short Groans of Pain → 0-based `7..68`
  - **`070-101` Screams of Pain → 0-based `69..100`** ✅ *(Ideal para `cluckinbell_*` `167`, `pizza_ls` `155`, `ammu_*` `179`)*

#### B) Container `spc_fa` (18 banks — Vozes específicas de vendedores/atendentes)
Bancos exatos dos atendentes no `spc_fa`:
- **Bank `11` (`VOICE_GFD_WFYBURG`, `num = 34`, IDs `0..33`):** Burger Shot.
- **Bank `13` (`VOICE_GFD_WMYAMMO`, `num = 75`, IDs `0..74`):** Ammu-Nation.
- **Bank `15` (`VOICE_GFD_WMYBELL`, `num = 38`, IDs `0..37`):** Cluckin' Bell.
- **Bank `17` (`VOICE_GFD_WMYPIZZ`, `num = 42`, IDs `0..41`):** Pizza Stack.
*(Nota: `sfxBrowser_data.lua` não documenta os sub-ranges internos de `spc_fa`, ao contrário de `pain_a` que documenta explicitamente `"Screams of Pain"`. Por isso, `pain_a` bank `1` [`88..130`] e bank `2` [`69..100`] são a escolha segura e determinística para **grito de pânico**, evitando que um sound ID aleatório de `spc_fa` toque uma saudação de boas-vindas tipo "Welcome to Burger Shot!" durante um assalto.)*

#### C) Container `script` (218 banks — Alarmes opcionais)
Se quiser complementar um assalto (ex.: Ammu-Nation ou alarme de caixa):
- **Bank `7` (`num = 2`, IDs `0..1`):** `3400 - 3401` (`Air Conditioner & Fire Alarm`; `AudioEvents.txt:977` confirma `SOUND_OFFICE_FIRE_ALARM 3401` → sound `1`).
- **Bank `36` (`num = 2`, IDs `0..1`):** `9200 - 9201` (`'Security Alarm' / 'Wooden Door Breach'`; `AudioEvents.txt:2491` confirma `9200` → sound `0`).
- **Bank `199` (`num = 1`, ID `0`):** `41800` (`Security Alarm`).

#### D) `setPedVoice` (MTA:SA)
- Em GTA:SA (`peds.ide`), `createPed(205, ...)` já associa `PED_TYPE_GFD` / `VOICE_GFD_WFYBURG` ao ped no cliente. `setPedVoice(clerkPed, "PED_TYPE_GFD", "VOICE_GFD_WFYBURG")` garante consistência de voz em impactos físicos, mas **não dispara um grito programático sob demanda no assalto** — para o grito imediato ao render o caixa, `playSFX3D("pain_a", bank, soundId, x, y, z, false)` é o mecanismo exato.

---

## 4. Bloco C — Pedestres Agressivos, Atropelamento & NPCs Armados

### 4.1. Diagnóstico do Estado Atual
- **Causa-raiz principal:** [gtasa_peds/server/s_main.lua#L794](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_peds/server/s_main.lua#L794) escuta `onPedDamage`, que não existe no servidor no MTA:SA 1.6. Logo, `handlePedDamage` ([s_main.lua#L572-L617](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_peds/server/s_main.lua#L572-L617)) nunca é chamado em runtime.
- **Mesmo bug em `gtasa_police`:** [gtasa_police/server/s_main.lua#L1822](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/server/s_main.lua#L1822) também escuta `onPedDamage` no servidor para disparar `addCrime(player, "ped_assault")` ([s_main.lua#L1322-L1338](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/server/s_main.lua#L1322-L1338)). `onPedWasted` (linha 1823) existe no servidor e funciona para `kill_civilian`/`kill_police`, mas agressões não-fatais e atropelamentos sobrevividos nunca geravam 1★.
- **Comportamento atual de `c_peds_sync.lua`:** Suporta apenas `walk`, `flee`, `fight_melee` ([c_peds_sync.lua#L155-L163](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_peds/client/c_peds_sync.lua#L155-L163)). `clearPedControls` limpa apenas `forwards`, `walk`, `sprint`, `fire` (não limpa `aim_weapon` nem `crouch`).

### 4.2. Detecção no Cliente: `onClientPedDamage`
**Assinatura oficial MTA:SA 1.6:**
```lua
addEventHandler("onClientPedDamage", root, function(attacker, weapon, bodypart, loss) ... end)
```
*(Atenção: `source` é o ped que sofreu dano. `onClientPedDamage` dispara em **todos os clientes** que veem o ped.)*

#### Classificação e Filtro Anti-Duplicação no Coop
1. **Guardas iniciais no cliente (`c_peds_sync.lua`):**
   - `if not isElement(source) or getElementType(source) ~= "ped" or isPedDead(source) then return end`
   - Ignorar peds que claramente pertencem a outros sistemas no cliente se marcados (ex.: `getElementData(source, "gtasa:clerkStoreId")` — o servidor também valida `activePeds[ped]` autoritativamente).
   - Ignorar hits triviais se `type(loss) == "number" and loss <= 0`.
2. **Distinção exata do tipo de ataque (apenas no cliente causador!):**
   - **Caso (a) Soco / Melee:** `attacker == localPlayer` e `type(weapon) == "number"` e `weapon >= 0 and weapon <= 15` (`0` punho, `1` soco inglês, `2..9` tacos/facas/motosserra, `10..15` dildos/flores/bengala). Classificar `damageKind = "melee"`.
   - **Caso (b) Arma de fogo / Explosivo:** `attacker == localPlayer` e `type(weapon) == "number"` e `weapon >= 16` (`16..18, 39` arremessáveis, `22..38` armas de fogo, `41..42` spray/extintor, `51` explosão). Classificar `damageKind = "gunfire"` (ou `"explosion"` se `weapon == 51`).
   - **Caso (c) Atropelamento / Rammed:** `isElement(attacker) and getElementType(attacker) == "vehicle" and getVehicleOccupant(attacker, 0) == localPlayer` (onde `weapon == 49` [Rammed] ou `weapon == 50` [Runover by car], ou qualquer colisão por veículo conduzido pelo `localPlayer`). Classificar `damageKind = "runover"`.
   - Qualquer outro `attacker` (ex.: outro jogador remoto, outro NPC sem ser `localPlayer`) → `return` imediato no cliente! Assim apenas 1 cliente reporta.
3. **Rate-limit no cliente:**
   - Per-ped cooldown (ex.: `300ms` por `ped`, ou `250ms` global + `400ms` por `ped`) para evitar flood se um carro arrastar um ped ou uma SMG acertar 10 tiros em 500ms.
   - Enviar `triggerServerEvent("gtasa:peds:reportPedDamage", resourceRoot, ped, damageKind, weapon)`.

### 4.3. Validação & Fluxo no Servidor (`gtasa_peds/server/s_main.lua` + `s_peds_logic.lua`)
Ao receber `gtasa:peds:reportPedDamage(ped, damageKind, weapon)`:
1. **Anti-spoof (`validateRemoteClient`):**
   - `client` válido (`isElement(client) and getElementType(client) == "player"`) e `(source == resourceRoot or source == client)`.
   - `isElement(ped)` e `activePeds[ped] ~= nil` (pertence ao pool de civis de `gtasa_peds`!).
   - Alive check: `not isPedDead(ped)` e `(getElementHealth(ped) or 0) > 0`.
2. **Rate-limit server-side:**
   - Por `(player, ped)` (ex.: `300ms`) e/ou por `player` (`150ms`) para impedir abuso de rede.
3. **Validação de distância & estado:**
   - Mesmo `interior` e `dimension` entre `client` e `ped`.
   - Para `damageKind == "melee"`: exigir `dist3D(client, ped) <= 15.0` (folga para latência de soco em movimento).
   - Para `damageKind == "runover"`: exigir que `getPedOccupiedVehicle(client)` exista (ou `dist3D(client, ped) <= 25.0`, pois em colisões rápidas o carro pode ter avançado alguns metros no frame seguinte ao impacto!).
   - Para `damageKind == "gunfire"` / `"explosion"`: exigir `dist3D(client, ped) <= 120.0` (alcance máximo de stream/sniper).
   - Sanitizar `damageKind` em whitelist `{"melee", "gunfire", "explosion", "runover"}` e `weapon` numérico finito.
4. **Regras de Reação (Server Logic):**
   - **Agressividade corpo a corpo (`damageKind == "melee"`):**
     - Se `pedState.subtype == "armed"` e possui arma de fogo → saca e entra em `fight_gun` (ou se arma branca, `fight_melee`).
     - Se ped civil não-armado (`"angry"` ou `"calm"`): alta chance (**`80%`**, faixa `75%–85%`, configurável como constante `GtasaPedsData.MELEE_RETALIATE_CHANCE = 0.80`) de revidar com `fight_melee` contra o `client`! Os `20%` restantes fogem (`flee`). Isso resolve diretamente o feedback *"pedestres não estão reagindo a porrada com porrada"*.
     - Se o ped já está em `fight_melee` ou `fight_gun` contra `client`, atualizar `expiresAt = now + COMBAT_TIMEOUT_MS` sem resetar o estado desnecessariamente (só reenviar sync se alvo mudou ou modo mudou).
   - **Fluxo de Atropelamento (`damageKind == "runover"`):**
     - O ped atropelado (se vivo):
       - Se `subtype == "armed"`: entra em `fight_gun` (ou `fight_melee` se arma branca) mirando o motorista `client`!
       - Se `temperament == "angry"`: pode revidar (`fight_melee`, ex.: ~40–50% de chance, ou fugir se preferir) ou fugir (`flee`). Se `calm`, entra em `flee` afastando-se da posição do veículo/motorista.
     - **Pânico em volta (`~25m`):** Chamar `triggerPanicAt(px, py, pz, 25)` (ou constante `RUNOVER_PANIC_RADIUS = 25`), fazendo pedestres civis próximos entrarem em `flee` (preservando quem está em combate próximo `< 6m` ou em `fight_gun`).
     - **Crime no `gtasa_police`:**
       - Chamar `exports.gtasa_police:addCrime(client, "ped_assault")` quando `gtasa_police` estiver `"running"` (para **qualquer** dano validado: melee, tiro ou atropelamento não-fatal!).
       - **Morte por atropelamento (`onPedWasted`):** No MTA:SA 1.6, `onPedWasted(totalAmmo, killer, killerWeapon, bodypart)` dispara no servidor. Em atropelamento fatal, `killer` costuma ser o veículo ou o motorista. [gtasa_police/server/s_main.lua#L1310-L1320](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/server/s_main.lua#L1310-L1320) (`resolveEffectivePlayer`) já resolve `vehicle -> getVehicleOccupant(attacker, 0)` e chama `addCrime(player, "kill_civilian")` (`2★`). **Atenção:** caso o motorista saia do carro milissegundos antes da morte do ped atropelado ou o GTA atribua `killer = nil`, `ped_assault` já terá garantido ao menos `1★` no momento do impacto inicial via `reportPedDamage`!
   - **Reação a tiro / explosão (`damageKind == "gunfire"` / `"explosion"`):**
     - Se `subtype == "armed"`: revida imediatamente (`fight_gun` se arma de fogo, `fight_melee` se arma branca), ignorando `triggerPanicAt` em sua própria vizinhança enquanto estiver em combate armado!
     - Se não-armado: `angry` a curta distância (`<= 12m`) pode entrar em `fight_melee` ou fugir (`flee`), e `calm` entra em `flee` + `triggerPanicAt` se aplicável (`onClientPlayerWeaponFire` já dispara `reportGunfire` a cada `1500ms`).

### 4.4. Subtipo `"armed"` e Modo Client `"fight_gun"`

#### Config & Schema (`gtasa_core` + `gtasa_peds`)
- Em [g_config_schema.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_core/shared/g_config_schema.lua):
  - Adicionar `"armed_ped_chance"` em `M.KEYS` (10ª chave) e em `M.SCHEMA`:
    `{ type = "number", min = 0.0, max = 1.0, default = 0.12 }` (ou `0.15`; `0.12` dá ~4 peds armados por cluster cheio de 35 peds, ótimo equilíbrio entre zoeira e sobrevivência).
- Em [gtasa_core/meta.xml](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_core/meta.xml):
  - Adicionar `<setting name="*armed_ped_chance" value="0.12" />`.
- Em `gtasa_peds/server/s_main.lua`:
  - Ler `armed_ped_chance` em `refreshConfig()` e reagir em `handleConfigChanged()` (`gtasa:onConfigChanged`).
  - No spawn (`spawnPedAtNode`): sortear `subtype = GtasaPedsLogic.rollSubtype(cachedArmedChance)` → `"armed"` ou `"civilian"`.
  - Se `"armed"`: escolher skin de `ARMED_SKINS_BY_REGION[region]` e sortear arma da tabela `ARMED_WEAPONS`:
    - Armas de fogo: Colt 45 (`22`), Uzi (`28`), Tec-9 (`32`), Shotgun (`25`).
    - Armas brancas: Knife (`4`), Baseball Bat (`5`).
    - Chamar `giveWeapon(ped, weaponId, 999, true)` no servidor ao criar o ped.
    - Salvar `pedState.subtype = "armed"` e `pedState.weaponId = weaponId` (`pedState.isFirearm = weaponId >= 22`).
    - **Importante:** Quando o ped armado está andando (`mode == "walk"`), manter `giveWeapon(..., true)` ou só puxar/manter equipada? No GTA:SA, `giveWeapon(ped, weaponId, 999, true)` deixa o ped segurando a arma visivelmente (ou pode-se usar `setPedWeaponSlot` ao entrar em combate se quiser arma oculta antes de provocar; manter equipada ou oculta no slot 0 até provocar é uma escolha de design — se oculta com `setPedWeaponSlot(ped, 0)` no spawn e `setPedWeaponSlot(ped, slot)` ao entrar em `fight_gun`/`fight_melee`, gera um elemento surpresa bem fiel ao *"trocar tiro de repente ao serem provocados"*!).

#### Combate Armado no Cliente (`mode == "fight_gun"` em `c_peds_sync.lua`)
Seguindo e melhorando o padrão já existente em [gtasa_police/client/c_police_sync.lua#L159-L204](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua#L159-L204) e [gtasa_world/client/c_world_ui.lua#L303-L324](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_world/client/c_world_ui.lua#L303-L324):
1. **Verificação de LOS com `processLineOfSight`:**
   - Assinatura MTA:SA 1.6:
     `hit, hitX, hitY, hitZ, hitElement = processLineOfSight(startX, startY, startZ, endX, endY, endZ, checkBuildings, checkVehicles, checkPeds, checkObjects, checkDummies, seeThroughStuff, ignoreSomeObjectsForCamera, ignoredElement)`
   - Usar `startZ = pz + 0.65`, `endZ = tz + 0.55`, `checkBuildings=true`, `checkVehicles=true`, `checkPeds=false` (ou verificar se `hitElement == target`), `checkObjects=true`, `seeThroughStuff=false`, `ignoredElement=ped`.
   - `hasLOS = (not hit) or (hitElement == target)` (tratar `type(processLineOfSight) ~= "function"` graciosamente no harness de testes!).
2. **Distâncias ideais por arma (em `g_peds_data.lua`):**
   - Shotgun (`25`): alcance máximo de tiro `18m`, distância mínima de conforto `5m`.
   - Pistola/SMG (`22, 28, 32`): alcance máximo de tiro `32m` (`GUN_SHOOT_RANGE`), distância ideal `8m..24m`, recuar ou parar se `< 6m`.
3. **Máquina de controle no tick (`120ms`):**
   - Se `dist > shootRange` ou `not hasLOS`:
     - Soltar `aim_weapon` e `fire`.
     - `applyPedMovementHeading(ped, st, dx, dy, true)` (`setPedCameraRotation`) + `forwards = true`, `sprint = (dist > 10.0)`.
   - Se `dist <= shootRange` e `hasLOS`:
     - `applyPedMovementHeading(ped, st, dx, dy, false)` e `setElementRotation(ped, 0, 0, heading)` (no MTA:SA, peds mirando respondem melhor ao `setElementRotation` + `setPedCameraRotation` alinhados ao alvo).
     - `setPedAimTarget(ped, tx, ty, tz + 0.45)`
     - `setPedControlState(ped, "aim_weapon", true)`
     - **Rajadas controladas (burst fire):** alternar `fire` em ciclos (ex.: `3` ticks ON / `2` ticks OFF para SMG `28/32`, ou pulso alternado `firePhase = not firePhase` para Colt `22` / Shotgun `25` — evita que armas semiautomáticas travem no primeiro tiro com `fire=true` contínuo, e evita spray infinito!).
     - Se `dist < 5.0` (muito colado), soltar `forwards` (não atropelar o próprio alvo); se `dist > 16.0`, pode manter `forwards = true` caminhando devagar enquanto mira (`walk = false`).
4. **Limpeza de controles e morte:**
   - Atualizar `clearPedControls(ped)` para sempre resetar `forwards`, `walk`, `sprint`, `aim_weapon`, `fire`.
   - **Se o ped armado morrer:**
     - `onPedWasted` no servidor (`gtasa_peds/server/s_main.lua:619`) já remove de `activePeds`, libera slot no `gtasa_core` e agenda `destroyElement` após `10000ms` (`CORPSE_CLEANUP_MS`).
     - Não é necessário dropar pickup customizado (a menos que queiram futuramente; sem pickup nativo de script evita poluição/abuso de munição infinita de `999` balas!).
     - No cliente (`c_peds_sync.lua:151`), ao detectar `isPedDead(ped)` ou `mode == "walk"` / `"despawn"`, chamar `clearPedControls(ped)` antes de limpar `syncedPeds[ped]`.
   - **Timeout e distância máxima no servidor:**
     - Reaproveitar `shouldEndCombat` (generalizando `shouldEndMelee`) com `COMBAT_TIMEOUT_MS = 30000` (30s) e `GUN_MAX_DIST = 65` (maior que `MELEE_MAX_DIST = 45` para tiroteio de rua).
     - Em `handlePlayerQuit` ([s_main.lua#L744](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_peds/server/s_main.lua#L744)), checar `(pedState.mode == "fight_melee" or pedState.mode == "fight_gun") and pedState.target == player`!
     - Em `shouldPanicOnAlert` ([s_peds_logic.lua#L195](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_peds/server/s_peds_logic.lua#L195)), peds em `fight_gun` (ou qualquer ped `subtype == "armed"` engajado) NÃO devem entrar em pânico e fugir por tiros próximos!

---

## 5. Bloco D — Assalto a Lojas (Animação & Grito do Atendente)

### 5.1. Animação do Caixa (`gtasa_world/server/s_main.lua`)
- **Linha atual exata:** [gtasa_world/server/s_main.lua#L907](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_world/server/s_main.lua#L907) *(nota: o handoff mencionava `:849` de uma versão anterior; no `HEAD` atual é `:907`)*.
  ```lua
  -- Atual (bug: loop=true default)
  setPedAnimation(clerkPed, "ROB_BANK", "SHP_HandsUp_Scr")
  ```
- **Assinatura oficial MTA:SA 1.6:**
  `setPedAnimation(ped, block, anim, time, loop, updatePosition, interruptable, freezeLastFrame, blendTime, retainPedState)`
- **Chamada corrigida:**
  ```lua
  setPedAnimation(clerkPed, "ROB_BANK", "SHP_HandsUp_Scr", -1, false, false, false, true)
  ```
  - `time = -1`: duração padrão completa da animação.
  - `loop = false`: executa apenas uma vez.
  - `updatePosition = false`: mantém o atendente atrás do balcão sem deslocar coordenadas.
  - `interruptable = false`: impede interrupção acidental por estado idle.
  - `freezeLastFrame = true`: congela no último frame (mãos para o alto durante os 6s do assalto).
- **Pontos de reset/destravamento já existentes e verificação:**
  - Sucesso após 6s: [s_main.lua#L945](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_world/server/s_main.lua#L945) → `setPedAnimation(ped, false)` ✅
  - Saída da loja / morte do assaltante no timer: [s_main.lua#L920, #L931](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_world/server/s_main.lua#L920) → `setPedAnimation(ped, false)` ✅
  - `cancelPlayerRobberies` (saída pelo marker ou quit): [s_main.lua#L338](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_world/server/s_main.lua#L338) → `setPedAnimation(ped, false)` ✅
  - `resetClerkAfterCombat`: [s_main.lua#L787](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_world/server/s_main.lua#L787) → `setPedAnimation(ped, false)` ✅
  - **Ponto de atenção na morte do clerk (`handlePedWasted`, [s_main.lua#L1081](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_world/server/s_main.lua#L1081)):** se o jogador matar o atendente enquanto ele está congelado com `interruptable=false, freezeLastFrame=true`, chamar `setPedAnimation(ped, false)` no início de `handlePedWasted` garante que o corpo caia naturalmente no chão sem travar em pé no último frame.

### 5.2. Grito Vocal 3D & Feedback Coop (`gtasa_world/server/s_main.lua` + `client/c_world_ui.lua`)
- **Fluxo recomendado:**
  1. Ao iniciar `res.mode == "surrender"` ([s_main.lua#L906](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_world/server/s_main.lua#L906)), além do `robberyUpdate` para o assaltante, obter `local peers = getPlayersInStoreInterior(store)` (helper já existente em [s_main.lua#L619](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_world/server/s_main.lua#L619)) e garantir que `player` também esteja incluído.
  2. Emitir para cada jogador presente no interior um evento leve (ex.: `triggerClientEvent(targetP, "gtasa:world:clerkScream", resourceRoot, clerkPed, effectiveStoreId, store.interior, store.dimension or 0, store.clerk.skin)`), ou embutir os campos no payload de um evento dedicado para não confundir o HUD de `robberyUpdate` dos parceiros que não estão assaltando.
  3. Opcionalmente, emitir também quando `res.mode == "combat"` (Ammu-Nation, gritando ao sacar a shotgun — ex.: usando `spc_fa` bank `13` ou `pain_a` bank `2`).
- **Execução no cliente (`c_world_ui.lua`):**
  ```lua
  -- Escolha deterministica/aleatoria de grito verificado no sfxbrowser.zip:
  -- skin 205 (WFYBURG - Burger Shot) -> container "pain_a", bank 1, sound 88..130 (Screams of Pain)
  -- skins 155, 167, 179 (male clerks) -> container "pain_a", bank 2, sound 69..100 (Screams of Pain)
  local snd = playSFX3D("pain_a", bankId, soundId, cx, cy, cz, false)
  if isElement(snd) then
      setElementInterior(snd, interiorId)
      setElementDimension(snd, dimensionId)
      setSoundMaxDistance(snd, 30)
      setSoundVolume(snd, 1.0)
  end
  ```
  - **Cuidado com `isElement(snd)` e fallback:** Se o jogador tiver instalação de áudio modificada/sem SFX ou estiver em ambiente headless de teste (`type(playSFX3D) == "function"`), proteger a chamada com `if type(playSFX3D) == "function"`.
  - **Grito visual 3D opcional:** Armazenar `{ ped = clerkPed, text = "SOCORRO! LEVA TUDO!", untilTick = now + 2800 }` e renderizar no `renderWorldHud` via `getScreenFromWorldPosition(px, py, pz + 1.05)` quando na mesma `interior`/`dimension` e distância `<= 20m`. Zero assets externos, fortalece o feedback coop mesmo se o jogador estiver sem áudio.

---

## 6. Impactos Mapeados por Arquivo & Resource

| Resource / Arquivo | Alterações Previstas na Implementação |
| :--- | :--- |
| [gtasa_core/shared/g_config_schema.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_core/shared/g_config_schema.lua) | Adicionar `"armed_ped_chance"` em `M.KEYS` (10 chaves) e `M.SCHEMA` (`number`, `0.0..1.0`, `default = 0.12` ou `0.15`). |
| [gtasa_core/meta.xml](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_core/meta.xml) | Adicionar `<setting name="*armed_ped_chance" value="0.12" />`. |
| [gtasa_peds/shared/g_peds_data.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_peds/shared/g_peds_data.lua) | Constantes: `MELEE_RETALIATE_CHANCE = 0.80`, `RUNOVER_PANIC_RADIUS = 25`, `GUN_SHOOT_RANGE = 32`, `GUN_MAX_DIST = 65`, `COMBAT_TIMEOUT_MS = 30000`, `ARMED_SKINS_BY_REGION`, `ARMED_WEAPONS` (`{4, 5, 22, 25, 28, 32}`). |
| [gtasa_peds/server/s_peds_logic.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_peds/server/s_peds_logic.lua) | `rollSubtype`, `pickArmedWeapon`, `decideDamageReaction` evoluída para `damageKind` (`"melee"`, `"gunfire"`, `"explosion"`, `"runover"`), `shouldEndCombat` (para `fight_melee` e `fight_gun`), `shouldPanicOnAlert` preservando `fight_gun`, `buildSyncPacket` incluindo `weaponId`/`subtype` se necessário. |
| [gtasa_peds/server/s_main.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_peds/server/s_main.lua) | Cache `armed_ped_chance`; `addEvent("gtasa:peds:reportPedDamage", true)` + validação completa (`client`, distância, interior/dimensão, rate-limit); integração com `exports.gtasa_police:addCrime(player, "ped_assault")`; pânico em `25m` no atropelamento; `giveWeapon` para peds `"armed"`; `handlePlayerQuit` cobrindo `fight_gun`. Manter ou delegar `onPedDamage` apenas se necessário para compatibilidade de testes. |
| [gtasa_peds/client/c_peds_sync.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_peds/client/c_peds_sync.lua) | Listener `onClientPedDamage` (filtrando `localPlayer` a pé ou motorista de `vehicle`); modo `"fight_gun"` usando `processLineOfSight` + `setPedAimTarget` + `aim_weapon` + rajadas em `fire` + `setPedCameraRotation`; `clearPedControls` limpando `aim_weapon`. |
| [gtasa_world/server/s_main.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_world/server/s_main.lua) | Corrigir linha `907` para `setPedAnimation(clerkPed, "ROB_BANK", "SHP_HandsUp_Scr", -1, false, false, false, true)`; limpar animação em `handlePedWasted`; emitir `gtasa:world:clerkScream` para jogadores em `getPlayersInStoreInterior(store)`. |
| [gtasa_world/client/c_world_ui.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_world/client/c_world_ui.lua) | Handler `gtasa:world:clerkScream` tocando `playSFX3D("pain_a", bank, id, x, y, z, false)` com `setElementInterior`/`setElementDimension`/`setSoundMaxDistance` + fala 3D opcional. |
| *(Nota sobre `gtasa_police`)* | [gtasa_police/server/s_main.lua#L1822](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/server/s_main.lua#L1822) tem o mesmo bug de `onPedDamage` no servidor. Chamar `exports.gtasa_police:addCrime(player, "ped_assault")` a partir de `gtasa_peds` resolve para civis de `gtasa_peds`; se quiserem cobrir também peds de tráfego/policiais agredidos sem morrer, replicar `onClientPedDamage` em `gtasa_police/client/c_police_sync.lua` é recomendável em paralelo. |

---

## 7. Plano de Testes (Strict Lua 5.1.5 / Mock Harness)

### 7.1. Extensões mínimas necessárias no Mock (`tests/harness/mta_mock.lua`)
1. Atualizar `api.setPedAnimation(ped, block, anim, time, loop, updatePosition, interruptable, freezeLastFrame)` ([mta_mock.lua#L1140](file:///C:/Projetos/MTAresources/tests/harness/mta_mock.lua#L1140)) para armazenar também `time`, `loop`, `updatePosition`, `interruptable`, `freezeLastFrame` em `ped.animation` (permitindo asserção direta de `loop == false` e `freezeLastFrame == true`).
2. Stubs opcionais nos testes client (ou no harness): `_G.processLineOfSight`, `_G.setPedAimTarget`, `_G.playSFX3D`, `_G.setSoundMaxDistance`, `_G.setSoundVolume`.

### 7.2. Casos de Teste Unitários e de Integração
1. **`tests/gtasa_core/test_core.lua`:**
   - Atualizar asserção de `"all 9 runtime parameters"` → **10 parâmetros**, verificando `defaults.armed_ped_chance == 0.12` (ou `0.15`), parsing de `"0.2"`, rejeição de `< 0` / `> 1` / `NaN`.
2. **`tests/gtasa_peds/test_peds.lua`:**
   - **Pure logic (`s_peds_logic`):**
     - `rollSubtype` determinístico para `0.0`, `0.12`, `1.0`.
     - `decideDamageReaction`: melee em `"calm"` revida com ~80% (`fight_melee`), ~20% foge (`flee`); atropelamento (`runover`) em civil comum gera `flee` (ou revide se `angry`), em `"armed"` gera `fight_gun` (ou `fight_melee` se arma branca); dano fatal ou atacante `nil` retorna `nil`.
     - `shouldPanicOnAlert`: protege peds em `fight_gun` contra pânico por tiros.
     - `shouldEndCombat`: encerra `fight_gun` quando alvo morre, passa timeout (30s) ou distância `> 65m`.
   - **Server integration (`s_main`):**
     - `gtasa:peds:reportPedDamage`: rejeita ped morto/inexistente/fora do pool `gtasa_peds`; rejeita melee `> 15m`; aceita atropelamento até `25m`, coloca vítima em reação e aciona `triggerPanicAt` em raio `25m`; chama `exports.gtasa_police:addCrime(player, "ped_assault")`.
     - Spawn de ped `"armed"` com `armed_ped_chance = 1.0`: verifica `getPedWeapon(ped)` válido, entrada em `fight_gun` ao ser agredido, retorno a `walk` no `onPlayerQuit` do alvo e limpeza no `onPedWasted`.
     - *(Atenção)* Pinning `armed_ped_chance = 0.0` nos testes pré-existentes de `fight_melee` para garantir zero flakiness.
   - **Client (`c_peds_sync`):**
     - `onClientPedDamage`: envia `reportPedDamage` com `"melee"` para `attacker == localPlayer, weapon = 0`; `"gunfire"` para `weapon = 24`; `"runover"` para `attacker = veh` com `getVehicleOccupant(veh, 0) == localPlayer`; **ignora** se outro jogador for o atacante ou motorista.
     - `fight_gun`: com `processLineOfSight` retornando `false` (LOS livre), ativa `setPedAimTarget`, `aim_weapon = true`, e pulsa `fire`; com `processLineOfSight` retornando `true` (parede bloqueando), desativa `aim_weapon`/`fire` e avança (`forwards = true`).
3. **`tests/gtasa_world/test_world.lua`:**
   - Verificar que ao iniciar assalto em restaurante (`burgershot_ls`, `cluckinbell_ls`, `pizza_ls`), `clerkPed.animation` recebe `block = "ROB_BANK"`, `anim = "SHP_HandsUp_Scr"`, `loop = false`, `freezeLastFrame = true`.
   - Verificar que ao finalizar/cancelar ou matar o atendente, `clerkPed.animation == nil`.
   - Verificar emissão de `gtasa:world:clerkScream` para todos os jogadores presentes no mesmo interior (assaltante + parceiro coop) e silêncio para jogadores fora do interior.
4. **`tests/integration/test_open_world_e2e.lua`:**
   - Garantir `armed_ped_chance = 0.0` no teste #3 (`fight_melee`) e adicionar cenário E2E de atropelamento/agressão via `reportPedDamage` gerando `ped_assault` (`1★`) no `gtasa_police` + pânico em raio `25m`.

### 7.3. Portões de Verificação (após futura implementação)
```powershell
python tools/validate_meta.py
python -m unittest discover -s tests/python
docker compose --profile test run --rm lua-test sh -c "find resources tests -name '*.lua' -print0 | xargs -0 -n1 luac5.1 -p && luacheck --std lua51 resources tests && lua5.1 tests/run_tests.lua"
```
