# GTA:SA Open World Coop — Sandbox ModMenu, Lojas de Roupa e Correções de IA/Pay 'n' Spray

**Data:** 2026-11-21
**Status:** Aprovado pelo usuário
**Escopo:** Correção de 3 bugs observados em playtest real + Lojas de Roupa do CJ / Ammu-Nations extras + novo resource `gtasa_freeroam` (ModMenu Sandbox `F1` liberado para todos os jogadores).

---

## 1. Contexto e Problemas Observados em Playtest

No primeiro teste real no servidor MTA:SA 1.6.0, o núcleo funcionou sem erros no servidor e a polícia respondeu conforme esperado, mas foram identificados 3 bugs e 2 grandes melhorias desejadas para consolidar o servidor como um **sandbox coop estilo Freeroam com mundo vivo**:

1. **Pedestres girando enquanto andam:** `gtasa_peds/client/c_peds_sync.lua` (e os modos a pé de `gtasa_traffic` e `gtasa_police`) aplicava `setElementRotation(ped, 0, 0, heading)` a cada 120 ms enquanto mantinha `setPedControlState(ped, "forwards", true)`. No motor do GTA:SA/MTA:SA, o controle `"forwards"` caminha na direção de `setPedCameraRotation` (padrão `0°` = Norte), fazendo o ped girar continuamente entre o heading forçado e a rotação da câmera.
2. **Carros NPC não desviam de obstáculos:** `gtasa_traffic/client/c_traffic_sync.lua` disparava apenas um raycast frontal único e, ao detectar obstáculo, apenas freava até parar indefinidamente — sem sensores laterais para desviar/ultrapassar nem manobra de ré quando travado.
3. **Pay 'n' Spray fechado:** `gtasa_world/server/s_main.lua` criava os marcadores e blips dentro das garagens de Pay 'n' Spray, porém nunca abria fisicamente as portas com `setGarageOpen(garageId, true)`.
4. **ModMenu Sandbox (`F1`):** Necessidade de uma interface estilo Freeroam clássico do MTA reunindo spawn de veículos, reparo/pintura/upgrades, troca de skins, roupas do CJ, armas, Jetpack, teleporte (locais, amigos e mapa interativo), controles do mundo/polícia (`/gtasa` na UI) e extras de caos (gravidade, velocidade, godmode, carro indestrutível) — **tudo liberado para todos os jogadores** (servidor privado entre amigos), mantendo limites de segurança anti-lag.
5. **Lojas de Roupa e Ammu-Nations:** Adicionar as 6 redes de lojas de roupa do GTA:SA (Binco, Sub Urban, ProLaps, ZIP, Victim e Didier Sachs) com customização de roupas exclusiva para a skin do CJ (`ID 0`) e persistência no SQLite, além de expandir as unidades de Ammu-Nation no mapa.

---

## 2. Decisão Arquitetural

**Abordagem escolhida:** Criar o 7º resource dedicado `gtasa_freeroam` em `resources/[gtasa-world]/gtasa_freeroam/` e aplicar correções/extensões cirúrgicas nos resources existentes (`gtasa_core`, `gtasa_world`, `gtasa_traffic`, `gtasa_peds`, `gtasa_police`).

- Mantém `gtasa_world` enxuto e desacoplado do ModMenu.
- Permite reiniciar `gtasa_freeroam` em tempo real sem resetar tráfego, pedestres, polícia ou lojas.
- Reutiliza exports existentes (`gtasa_core`, `gtasa_police`, `gtasa_nav`) e segue estritamente Lua 5.1.5, `<oop>false</oop>`, `cache="false"` em client/shared e cobertura automatizada na suíte `tests/run_tests.lua`.

---

## 3. Especificação Técnica por Módulo

### 3.1. Correção de Locomoção de Pedestres (`gtasa_peds`, `gtasa_traffic`, `gtasa_police`)
- Adicionar função pura `computePedCameraRotation(dx, dy)` nos módulos `g_*_data.lua`:
  - Convenção MTA: `heading = computeHeadingMTA(dx, dy)` é anti-horário a partir do Norte (`0°=N, 90°=W, 180°=S, 270°=E`).
  - `setPedCameraRotation` usa graus **horários** a partir do Norte (`0°=N, 90°=E, 180°=S, 270°=W`), ou seja `camRot = (360 - heading) % 360`.
- Durante deslocamento (`forwards = true` em `walk`, `flee`, perseguição `fight_melee` e `updateFootPursuit` correndo):
  - Chamar `setPedCameraRotation(ped, camRot)` em vez de forçar `setElementRotation` a cada tick.
  - Chamar `setElementRotation(ped, 0, 0, heading)` apenas na inicialização do estado ou quando o ped estiver parado/atacando no lugar (`forwards = false`), eliminando qualquer giro/oscilação.
  - Fallback seguro para `setElementRotation` caso `setPedCameraRotation` não exista em ambiente de teste legado.

### 3.2. Desvio de Obstáculos e Recuperação de Tráfego (`gtasa_traffic`)
- Em `g_traffic_data.lua`, adicionar função pura `computeObstacleAvoidance(baseSteer, baseTargetKmh, centerHit, leftHit, rightHit, speedKmh, stuckMs, isReversing, reverseSteer)`:
  - Em `c_traffic_sync.lua`, lançar **3 raycasts** à frente do veículo (`checkBuildings = false`, `checkVehicles = true`, `checkPeds = true`, `checkObjects = true`):
    - **Centro:** direção frontal (`3.2m` → `14.0m`).
    - **Esquerda:** rotacionado `+24°` no plano XY (esquerda no eixo MTA, `3.2m` → `12.5m`).
    - **Direita:** rotacionado `-24°` no plano XY (direita no eixo MTA, `3.2m` → `12.5m`).
  - Regras de decisão:
    - **Sem obstáculo no centro:** segue rota normal; se apenas um sensor lateral detectar obstáculo próximo, aplica correção suave (`±0.35`) para afastar.
    - **Centro bloqueado + esquerda livre (ou ambos laterais livres):** esterça para esquerda (`+0.85`), limita velocidade a `min(baseTargetKmh, 28)` km/h e contorna o obstáculo sem travar.
    - **Centro bloqueado + direita livre:** esterça para direita (`-0.85`), limita velocidade a `min(baseTargetKmh, 28)` km/h.
    - **Todos os 3 bloqueados:** freia (`brake_reverse = 1.0` se `speedKmh > 3`, senão `handbrake = true`). Se permanecer travado (`speedKmh < 3`) por `>= 2200ms`, inicia manobra de **ré + esterço** por `1200ms` e depois retoma o trajeto.
    - **Detector de travamento físico:** se tentando acelerar (`accelerate > 0.2`) mas `speedKmh < 2.0` por `>= 3000ms` (ex.: preso em poste/muro), aciona a mesma manobra de ré + esterço por `1200ms`.

### 3.3. Pay 'n' Spray (`gtasa_world`)
- Associar `garageId` oficial do GTA:SA a cada unidade em `GtasaWorldData.PAY_N_SPRAYS`:
  - Idlewood (`8`), Temple (`11`), Santa Maria (`12`), San Fierro Downtown (`19`), Las Venturas Redsands (`36`), El Quebrados (`40`), Fort Carson (`41`).
- Em `gtasa_world/server/s_main.lua` (`initWorld`), chamar `setGarageOpen(pns.garageId, true)` para todas as garagens listadas (e manter também `24` aberta).
- Aumentar o raio do marcador para `4.0` metros e garantir que Pay 'n' Spray continue funcionando normalmente com ou sem estrelas de procurado (bloqueando apenas veículos de emergência ou saldo insuficiente, conforme design original).

### 3.4. Lojas de Roupa do CJ, Persistência SQLite e Ammu-Nations Extras (`gtasa_core` + `gtasa_world`)
- **Persistência em `gtasa_core`:**
  - Adicionar coluna `clothes_json TEXT DEFAULT '{}'` na tabela `players` em `s_profile_logic.lua` (`CREATE_TABLE_SQL`, `UPSERT_PLAYER_SQL` com 18 parâmetros, `encodeClothesJson`/`decodeClothesJson`).
  - Migração automática segura em `initDatabase()` (`ALTER TABLE players ADD COLUMN clothes_json TEXT DEFAULT '{}'` somente se a coluna ainda não existir via `PRAGMA table_info(players)`), preservando bancos existentes.
  - Em `syncProfileFromElement`: quando `getElementModel(player) == 0`, ler slots `0..17` via `getPedClothes(player, slot)` e salvar no perfil; quando em outra skin, preservar `profile.clothes` anterior.
  - Em `applyProfileToPlayer`: quando `profile.skin == 0`, reaplicar cada slot salvo via `addPedClothes(player, entry.tex, entry.mod, slot)`.
- **Lojas de Roupa em `gtasa_world`:**
  - Adicionar 15 pontos de entrada distribuídos por LS, SF e LV cobrindo todas as 6 redes em interiores compartilhados (`dimension = 0`, blip ícone `45`):
    - **Binco** (interior `15`), **Sub Urban** (interior `1`), **ProLaps** (interior `3`), **ZIP** (interior `18`), **Victim** (interior `5`), **Didier Sachs** (interior `14`).
  - Catálogo `GtasaWorldData.CJ_CLOTHES_CATALOG` organizado por slots nativos (`0` Camisas, `1` Cabelo/Barba, `2` Calças, `3` Tênis, `13` Correntes, `14` Relógios, `15` Óculos, `16` Chapéus, `17` Trajes Especiais), resolvendo `(texture, model)` via `getClothesByTypeIndex(slot, index)` e suportando remoção de slot (`removePedClothes`).
  - **Regra da Skin do CJ:** servidor valida `getElementModel(player) == 0` antes de aplicar/remover roupas; caso o jogador esteja com outra skin, retorna aviso amigável e a UI oferece o botão rápido **"Trocar para CJ (Skin 0)"**.
- **Ammu-Nations adicionais:**
  - Expandir de 3 para 9 unidades (adicionando Willowfield LS, Blueberry, Palomino Creek, Fort Carson, Angel Pine e Old Venturas Strip LV) com coordenadas oficiais do `interiors.map` do MTA 1.6.

### 3.5. Novo Resource `gtasa_freeroam` — ModMenu Sandbox (`F1` / `/menu`)
- **Política de acesso:** Todas as 5 abas liberadas para todos os jogadores (modo sandbox entre amigos), protegidas por validação estrita de `client`, rate-limit (`250ms` por ação), clamp de valores seguros e limite de **3 veículos spawnados simultâneos por jogador** (ao spawnar o 4º, o mais antigo do jogador é destruído automaticamente; todos são limpos no `onPlayerQuit` e `onResourceStop`).
- **Interface CEGUI (`client/c_freeroam_ui.lua`):**
  - Tecla `F1` e comando `/menu` abrem/fecham o painel, ativam cursor do mouse (`showCursor`) e `guiSetInputMode("no_binds_when_editing")`.
  - **Aba 1 — Veículos:** Filtro por categoria + barra de busca por nome/ID + lista de ~95 veículos icônicos + spawnar (já entra no volante) + Reparar, Desvirar, Pintar Cor Aleatória, Nitro 10x, Hidráulica & Rodas, Alternar Carro Indestrutível, Limpar Meus Carros.
  - **Aba 2 — Jogador:** Busca e seleção de Skin + campo ID (`0–312`) + botão rápido "Skin CJ (0)" + painel **Roupas do CJ** (por categoria, com opção de remover peça/limpar tudo) + Vida & Colete 100% + Jetpack (ON/OFF) + Lista de Armas / Pacote Completo / Remover Armas + Dinheiro (`+$10.000`, `+$100.000`, `Zerar`) + Salvar Perfil.
  - **Aba 3 — Teleporte:** ~22 locais icônicos de San Andreas + Lista de Jogadores Online (**Ir até Amigo**, levando o veículo se for motorista) + **Mapa Interativo de San Andreas** (atalho dedicado tecla **`M`** e botão na aba Teleporte, renderizando a textura real `img/map.png` de San Andreas com marcadores de jogadores online e pontos de interesse; clique esquerdo em qualquer lugar teleporta imediatamente com o veículo e resolução automática de altura do solo via `getGroundPosition`; `F11` radar nativo do MTA mantido sempre habilitado).
  - **Aba 4 — Mundo & Polícia:** Botões `0★` a `6★` (via `exports.gtasa_police:setWantedLevel`), Clima (presets), Horário (Manhã/Meio-dia/Tarde/Noite + hora manual), Toggles ao vivo de configuração do `gtasa_core` (Tráfego `0.0 / 1.0`, Pedestres `0.0 / 1.0`, Friendly Fire, Manter Armas ao Morrer, Exército/Rhino) e quadro de **Status do Servidor** (pools ativos, clusters e estatísticas do `gtasa_nav`).
  - **Aba 5 — Caos / Extras:** Gravidade (`0.002` Lua, `0.004` Baixa, `0.008` Normal, `0.016` Pesada), Velocidade do Jogo (`0.5x`, `1.0x`, `1.5x`, `2.0x`), Checkbox **Modo Imortal / Godmode** (por jogador, via elementData + cancelamento de dano) e Checkbox **Carro Indestrutível** (`setVehicleDamageProof`).

---

## 4. Estratégia de Verificação e Testes
- **Harness (`tests/harness/mta_mock.lua`):** Adicionar mocks para `setPedCameraRotation`, `getPedCameraRotation`, `setGarageOpen`, `isGarageOpen`, `addPedClothes`, `removePedClothes`, `getPedClothes`, `getClothesByTypeIndex`, `givePedJetPack`, `removePedJetPack`, `doesPedHaveJetPack`, `addVehicleUpgrade`, `setGravity`, `getGravity`, `setGameSpeed`, `getGameSpeed`, `isVehicleDamageProof`.
- **Testes unitários novos/atualizados:**
  - `tests/gtasa_peds/test_peds.lua`: `computePedCameraRotation` nas 4 direções cardinais e garantia de que `c_peds_sync.lua` chama `setPedCameraRotation` sem sobrescrever `setElementRotation` durante caminhada.
  - `tests/gtasa_traffic/test_traffic.lua`: `computeObstacleAvoidance` (desvio esquerda, direita, bloqueio total, ré anti-travamento) + integração em `c_traffic_sync.lua`.
  - `tests/gtasa_core/test_core.lua`: `encodeClothesJson`/`decodeClothesJson`, migração de schema e persistência de roupas do CJ.
  - `tests/gtasa_world/test_world.lua`: `setGarageOpen` em todos os Pay 'n' Sprays, lojas de roupa, bloqueio de roupas fora da skin `0` (CJ) e aplicação válida na skin `0`.
  - `tests/gtasa_freeroam/test_freeroam.lua`: validações de modelo/skin/arma/gravidade/velocidade, limite FIFO de 3 veículos por jogador, teleporte, mundo/polícia, godmode, carro indestrutível e roupas do CJ.
- **Portões finais:** `python tools/validate_meta.py`, `python -m unittest discover -s tests/python`, `luac5.1 -p`, `luacheck --std lua51 resources tests`, `lua5.1 tests/run_tests.lua` e boot real do container Docker `mta-gtasa-world` com `7 loaded, 0 failed`.
