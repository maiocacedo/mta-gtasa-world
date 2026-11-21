# Handoff — GTA:SA Open World Coop (Playtest v2 → Próxima Iteração)

**Data:** 2026-11-21  
**Workspace:** `C:\Projetos\MTAresources`  
**Branch / HEAD:** `master` @ `92a5e72` (`git status` limpo)  
**Servidor Docker:** `mta-gtasa-world` (`ghcr.io/luminaire1337/mtasa-docker:latest`, `7 loaded, 0 failed`, `0 warnings`, porta `22003/udp`, `22005/tcp`)  
**Grafo real extraído (gitignored):** `resources/[gtasa-world]/gtasa_nav/assets/nav_graph.dat` (`28.991` nós de veículo + `37.650` nós de pedestre extraídos de `D:\JogosSTEAM\steamapps\common\Grand Theft Auto San Andreas\models\gta3.img`)  
**Suíte atual:** `validate_meta.py` OK (`0` erros), Python `27/27`, `luac5.1` + `luacheck` `0 warnings / 0 errors` em 42 arquivos, Lua `179/179` passando.

---

## 1. O que JÁ funcionou bem no Playtest v2
- Servidor Docker com os 7 resources (`gtasa_core`, `gtasa_nav`, `gtasa_world`, `gtasa_traffic`, `gtasa_peds`, `gtasa_police`, `gtasa_freeroam`) sobe sem erros nem warnings.
- **Pay 'n' Spray:** portas abertas e funcionamento confirmado pelo usuário.
- **Lojas / Assaltos:** fluxo geral de assalto e lojas de roupa/armas funcionando (com ajuste pendente na animação + grito do atendente).
- **ModMenu Sandbox (`F1` / `LB+RB` / `F2`):** estrutura das 5 abas e navegação no controle prontas como base para expandir.

---

## 2. Lista Completa de Requisitos e Bugs do Playtest v2 (com Causa-Raiz Verificada)

### Bloco A — IA de Polícia Agressiva (Prioridade Máxima)
**Feedback do usuário:**
- Polícia está muito pacífica; não sai do carro; parece que não sabe quem é o jogador; **tanques Rhino (6★) nem atiram**.
- **Remover `Busted` completamente:** ou o jogador morre, ou foge!
- **Comportamento exato esperado:**
  1. **Alvo de carro em movimento:** viaturas perseguem agressivamente e **batem / jogam o carro em cima do jogador** (PIT / ramming), inclusive usando navegação com desvio de obstáculos.
  2. **Alvo a pé OU com carro praticamente parado (`< 8–10 km/h`):** policiais **saem do carro** (`removePedFromVehicle` no servidor ou trigger de desembarque confiável) e **atiram no jogador** agressivamente.
  3. **A partir de `3★`:** policiais **atiram de dentro da viatura** (drive-by / passageiros usando `setPedDoingGangDriveby` + `setPedAimTarget` + `fire`), sem precisar de mira perfeita (imersão).
  4. **Tanques Rhino (`6★`):** girar torreta na direção do jogador (`setVehicleTurretPosition` / `vehicle_look_*`) e **disparar o canhão** (`vehicle_fire`) quando em alcance/LOS!
  5. **Desvio de obstáculos:** viaturas policiais devem identificar objetos/muros/veículos e **fazer a volta** (com ré + esterço quando travadas).

**Causas-raiz já identificadas:**
- Em `resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua:82`: `setPedControlState(ped, "enter_exit", true)` **não desembarca confiavelmente peds criados pelo servidor no MTA:SA** — é preciso o cliente notificar o servidor (ou o servidor detectar proximidade + alvo a pé/carro parado) e chamar `removePedFromVehicle(ped)` + posicionar ao lado da viatura!
- Em `resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua:77`: condição atual `if not targetInVeh and distToTarget < 22` **nunca** desembarca se o jogador estiver em um carro parado.
- Em `resources/[gtasa-world]/gtasa_police/server/s_main.lua:1574`: `server.log` registrou vários `reportLOS rejeitado: client ~= syncer do policial` (quando o ped está dentro da viatura, o syncer pode ser o da viatura vs. do ped — validar `getElementSyncer(ped) == client or getElementSyncer(veh) == client`).
- Em `c_police_sync.lua`: não existe lógica de drive-by (`setPedDoingGangDriveby`), nem de disparo do Rhino (`vehicle_fire`), nem de desvio de obstáculos/paredes em viaturas policiais.
- Remover mecânica de `Busted` em `gtasa_police/server/s_police_logic.lua` e `s_main.lua` (e ajustar os testes correspondentes em `tests/gtasa_police/test_police.lua` e `tests/integration/test_open_world_e2e.lua`).

---

### Bloco B — IA de Tráfego: Leis de Trânsito, Mão Única em Rodovias, Faixas de Ida/Volta & Desvio de Paredes
**Feedback do usuário (+ 2 conjuntos de prints anexados):**
- Carros NPC batendo de frente e ficando acelerando um contra o outro (ou fazendo burnout contra mureta/poste/fachada na calçada — vistos nos prints).
- **Rodovias com carros nos dois sentidos na mesma pista/faixa** (trafegando na contramão em pistas divididas!).
- **NPCs não respeitam leis de trânsito** (furam semáforos vermelhos e não respeitam fila em cruzamentos).
- Carros deveriam trafegar em **mão correta (ida e volta separadas / faixa direita)**, respeitar **sentido único das rodovias** e **semáforos**, e contornar obstáculos sem subir na calçada.

**Causas-raiz já identificadas (confirmadas pelos 2 conjuntos de prints):**
1. **Colisão invisível com muretas/postes/prédios (`c_traffic_sync.lua:106`):** `processLineOfSight` estava com `checkBuildings = false`, então muretas de ponte, postes fixos e fachadas de prédios são 100% invisíveis ao raycast! Pior: quando dois carros se encontravam de frente na linha central, o `computeObstacleAvoidance` mandava ambos esterçarem `±0.85` **para cima da calçada**, onde empilhavam 4 carros fazendo burnout contra a parede da loja (visto no 2º print).
   - **Solução:**
     - Habilitar `checkBuildings = true` nos raycasts frontais/laterais **com vetor elevado paralelo à matriz do carro (`z + 1.0`, inclinado pelo pitch `fwdZ`, alcance curto `10–12m`)** para detectar muros/muretas/fachadas/postes sem falso positivo em ladeiras de SF.
     - **Nunca jogar carro na calçada:** quando houver carro à frente na mesma mão, **frear e manter distância (fila)** em vez de esterçar `±0.85` cegamente para a calçada; só contornar se o obstáculo estiver parado há `> 2.5s` e o sensor lateral (com `checkBuildings = true`) estiver 100% livre na pista!
2. **Rodovias nos dois sentidos e tráfego na contramão (`tools/extract_nodes.py` + `gtasa_nav` + `gtasa_traffic`):**
   - `extract_nodes.py` hoje extrai apenas a linha central dos `CPathNode` e ignora os `CNaviNode` (14 bytes cada) e `navi_links` (2 bytes cada) presentes no `nodes*.dat`, tratando toda aresta como bidirecional sem faixa! Por isso em rodovias divididas (onde cada pista é mão única com `leftLanes == 0` ou `rightLanes == 0`), carros nascem e trafegam nos dois sentidos na mesma faixa!
   - **Solução recomendada:**
     - Decodificar `CNaviNode` + `navi_links` em `tools/extract_nodes.py` para emitir **arestas direcionadas reais** (só emitir `A -> B` se houver faixa no sentido `A -> B` no `CNaviNode`, com contagem de faixas e flag de semáforo `trafficLightBehavior`), e re-extrair `nav_graph.dat`.
     - Deslocar os waypoints do carro para a **faixa direita** relativa à direção de viagem (`+2.2m` a `+3.0m` perpendicular à direita do vetor `node -> nextNode`, escalando conforme o número de faixas daquela pista).
3. **Leis de Trânsito / Semáforos (`gtasa_traffic/client/c_traffic_sync.lua`):**
   - Consultar `getTrafficLightState()` nativo do MTA:SA quando o veículo se aproxima de um nó/link marcado com semáforo (`trafficLightBehavior` ou cruzamento com `>= 3` vizinhos):
     - Estados `0` (N-S verde, E-W vermelho), `1` (N-S amarelo, E-W vermelho), `3` (E-W verde, N-S vermelho), `4` (E-W amarelo, N-S vermelho), `2` (todos vermelhos).
     - Se o eixo de deslocamento do carro estiver no vermelho/amarelo a `6–18m` da linha de parada do cruzamento, frear suavemente e aguardar abrir o verde (com `handbrake` quando parado); se já entrou no cruzamento (`< 6m`), terminar a travessia para não travar o meio da rua!
     - Melhorar o unstuck no `c_traffic_sync.lua`: se ficar preso em 2 ciclos seguidos, virar forte em ré (`1.8s`) + pular/recalcular próximo waypoint livre, ou despawnar se continuar preso > `10s`.

---

### Bloco C — Pedestres Agressivos (Porrada, Atropelamento e NPCs Armados!)
**Feedback do usuário:**
- Pedestres **não estão reagindo a porrada com porrada** e **não reagem ao atropelamento**.
- Tornar NPCs agressivos no corpo a corpo quando agredidos, fazer reagirem ao atropelamento (quem sobrevive revida/foge + pedestres em volta entram em pânico e correm), e fazer **uma porcentagem dos pedestres possuir armas** (ex.: pistola/SMG/taco/faca) e **trocar tiro de repente** ao serem provocados/agredidos!

**Causa-raiz CRÍTICA já identificada:**
- Em MTA:SA 1.6, **`onPedDamage` NÃO EXISTE NO SERVIDOR** — existe apenas `onClientPedDamage` no cliente!
- Por isso `addEventHandler("onPedDamage", ...)` em `resources/[gtasa-world]/gtasa_peds/server/s_main.lua` **nunca dispara no jogo real** (nem para soco, nem para tiro, nem para atropelamento)!
- **Solução:**
  1. Em `resources/[gtasa-world]/gtasa_peds/client/c_peds_sync.lua`, escutar `onClientPedDamage` cobrindo **dois casos**:
     - `attacker == localPlayer` (soco, arma branca, arma de fogo)
     - `getElementType(attacker) == "vehicle" and getVehicleOccupant(attacker, 0) == localPlayer` (**atropelamento!** `weapon == 49` Rammed)
     e enviar evento remoto rate-limited `gtasa:peds:reportPedDamage` ao servidor (validando distância e `client`).
  2. No servidor, ao receber atropelamento: o ped atropelado (se vivo) foge ou revida (se armado/bravo), **pedestres num raio de ~25m entram em pânico**, e pode acionar crime (`ped_assault` / `kill_civilian` se morrer).
  3. Aumentar a agressividade em resposta a dano corpo a corpo (armas `0..15` → alta chance `75%–85%` de revidar `fight_melee` em vez de fugir).
  4. Adicionar subtipo `"armed"` em `gtasa_peds` (ex.: `10%–15%` dos pedestres ou configurável via `armed_ped_chance` no `gtasa_core`), equipando pistola/SMG/shotgun (`giveWeapon`) e novo modo client `"fight_gun"` (mira com `setPedAimTarget` + `aim_weapon` + `fire` + avança se sem LOS).

---

### Bloco D — Assalto a Lojas (Animação & Grito do Atendente)
**Feedback do usuário:**
- Atendente entra em loop na animação de levantar as mãos, em vez de **ficar com as mãos para o alto**.
- Fazer o atendente **gritar** ao ser rendido.

**Causa-raiz já identificada:**
- Em `resources/[gtasa-world]/gtasa_world/server/s_main.lua:849`:
  `setPedAnimation(clerkPed, "ROB_BANK", "SHP_HandsUp_Scr")` usa `loop = true` por padrão no MTA!
- **Solução:**
  - Usar `setPedAnimation(clerkPed, "ROB_BANK", "SHP_HandsUp_Scr", -1, false, false, false, true)` (`loop = false`, `freezeLastFrame = true`) — levanta as mãos uma vez e **congela com as mãos pro alto**!
  - Adicionar reação vocal no cliente (`playSFX("spc_pa", ...)` ou `setPedVoice` + `playSFX3D` de grito/pânico do GTA:SA nativo — zero arquivos externos!) e texto/fala 3D acima da cabeça se desejado.

---

### Bloco E — ModMenu Sandbox (`gtasa_freeroam`), Teleporte, Mapa, Personalização, Stats & Voo "Superman"
**Feedback do usuário:**
1. **Teleporte não está funcionando:**
   - **Causa-raiz identificada:** Em `resources/[gtasa-world]/gtasa_freeroam/server/s_main.lua:129`, `teleportPlayerSafely` chamou apenas `setElementInterior(player, targetInt, x, y, z)`. No MTA:SA, quando o jogador já está no interior `0`, `setElementInterior(player, 0, x, y, z)` pode ignorar o reposicionamento! **Fix:** sempre chamar `setElementInterior(player, targetInt)` **e** `setElementPosition(player, x, y, z)` explicitamente (tanto a pé quanto em veículo), além de verificar `onClientGUIDoubleClick`/botão e o ground-snap.
2. **Mapa (`M` / `LB+Back`) deve ser para LOCALIZAÇÃO (não teleporte!):**
   - Remover teleporte ao clicar no mapa.
   - Mostrar no mapa os **ícones/legendas de todas as lojas e serviços** (Pay 'n' Sprays, Ammu-Nations, Lojas de Roupa, Fast-Foods, Safehouses, Hospitais, Delegacias) + **todos os jogadores online com nomes**.
   - Permitir **marcar / remover Waypoint (GPS)** clicando no mapa (ou pressionando `A` no controle): cria um `blip` de destino (ícone `41` / bandeira vermelha) visível no mapa e no minimapa/radar, com distância em metros no HUD e remoção automática ao chegar (`< 20m`) ou botão direito/`X` para limpar!
3. **Personalização completa de veículos no ModMenu:**
   - **Seletor de cor do carro** (paleta de cores prontas + sliders/inputs RGB para Cor Primária e Cor Secundária, e cor dos faróis `setVehicleHeadLightColor`).
   - **Mais opções de tunagem / customização:** Rodas (escolher modelo), Spoiler, Nitro (`2x`/`5x`/`10x`), Hidráulica, Escapamento, Saia lateral, Paintjob (`0..3`), Placa personalizada (`setVehiclePlateText`), Faróis ON/OFF, Motor ON/OFF, Trancar/Destrancar portas, Suspensão/limpar upgrades.
4. **Mais Skins no ModMenu:**
   - Expandir o catálogo `GtasaFreeroamData.SKINS` com praticamente todas as skins válidas do GTA:SA organizadas por categoria (Personagens da História, Gangues, Polícia/Exército, Serviços/Trabalhos, Civis Masculinos, Civis Femininos, Especiais) — referência completa já existe em `C:\Program Files (x86)\MTA San Andreas 1.6\server\mods\deathmatch\resources\[gameplay]\freeroam.zip` (`data/skins.xml`)!
5. **Stats do Jogador no ModMenu (com persistência opcional no SQLite):**
   - Permitir ajustar via `setPedStat`: **Muscle (23)**, **Fat (21)**, **Stamina (22)**, **Max Health (24)**, **Lung Capacity (225)**, **Weapon Skills (69–79 — Hitman em todas!)**, **Driving/Bike/Flying/Cycling Skills (160, 229, 230, 223)** — com botões rápidos (ex.: "CJ Bombado", "CJ Gordo", "CJ Magro", "Todas Skills Hitman / Max").
6. **Modo Voar "Superman" (voar nadando no ar!):**
   - Toggle na aba **Caos / Extras** (e no menu do controle `LB+RB` + atalho opcional no ar pulando novamente).
   - Referência nativa já disponível em `C:\Program Files (x86)\MTA San Andreas 1.6\server\mods\deathmatch\resources\[gameplay]\superman.zip`!
   - Implementação limpa em `gtasa_freeroam/client/` + sync leve de estado (`elementData "gtasa:superman"`): usa animação de nado (`SWIM` / `Swim_crawl` / `SWIM_glide`), inclina o ped na direção da câmera (`getCameraMatrix`), controla aceleração com `forwards`/`sprint`/`jump`/`crouch`, e cancela dano de queda enquanto ativo!
7. **Gravidade não se altera no jogador:**
   - **Causa-raiz:** Em MTA:SA, `setGravity(g)` no servidor altera apenas a gravidade global padrão de veículos/objetos, mas **não altera automaticamente a gravidade de jogadores já spawnados** (`setPedGravity` é separado por ped/jogador!).
   - **Fix:** Em `gtasa_freeroam/server/s_main.lua`, ao alterar gravidade (`handleSetChaos`), chamar `setGravity(g)` **E** `setPedGravity(p, g)` em todos os jogadores conectados (e reaplicar `setPedGravity` em `onPlayerJoin` / `onPlayerSpawn` + sincronizar `setGravity(g)` no cliente se necessário).

---

### Bloco F — Qualidade de Vida em Veículos e Jogador (Velocímetro, Primeira Pessoa e Drive-By)
**Feedback do usuário:**
1. **Velocímetro minimalista:**
   - Exibido no canto inferior direito apenas quando o jogador estiver dentro de um veículo: velocidade em **`KM/H`** (`math.floor(speed * 180)`), nome do veículo (`getVehicleName`) e barrinha discreta de integridade/saúde do carro.
2. **Câmera em Primeira Pessoa (a pé e dirigindo):**
   - Toggle por atalho dedicado (ex.: **`F3`** ou ciclo de câmera / botão no ModMenu + controle) ativando visão dos olhos do personagem (`getPedBonePosition(localPlayer, 8)` + rotação do mouse/analógico com `setCameraMatrix` em `onClientPreRender`), restaurando suavemente com `setCameraTarget(localPlayer)` ao desligar ou ao morrer/entrar em menus.
3. **Atirar de dentro do carro (Drive-By para jogadores — motorista e passageiros):**
   - Permitir acionar drive-by (`setPedDoingGangDriveby`) para **motorista** (SMGs/pistolas, ex.: `22, 23, 24, 28, 29, 32`) e **passageiros** (pistolas, SMGs, shotguns, rifles `22..33`), alternando com botão direito do mouse / tecla dedicada (ex.: **`X`** ou **`L1/LB`** no carro) e troca de arma com scroll/teclas.
   - Referência técnica nativa já disponível em `C:\Program Files (x86)\MTA San Andreas 1.6\server\mods\deathmatch\resources\[gameplay]\realdriveby.zip`!

---

## 3. Regras e Restrições do Projeto (NÃO QUEBRAR)
- **Strict Lua 5.1.5** (`<oop>false</oop>`, `cache="false"` em todos os scripts `client` e `shared`, sem `goto`, sem `//`, sem `table.unpack`, sem `bit32`).
- **Windows PowerShell 5.1:** nunca usar `&&` (usar `;` ou `; if ($?) { ... }`) nem redireção `>`.
- **Docker `mtasa-docker`:** sempre parar o container (`docker compose stop mta-server`) antes de editar `config/mtaserver.conf`, senão o trap de shutdown sobrescreve o arquivo!
- **Portões de verificação obrigatórios após mudanças:**
  ```powershell
  python tools/validate_meta.py
  python -m unittest discover -s tests/python
  docker compose --profile test run --rm lua-test sh -c "find resources tests -name '*.lua' -print0 | xargs -0 -n1 luac5.1 -p && luacheck --std lua51 resources tests && lua5.1 tests/run_tests.lua"
  ```
- **Verificar log real do servidor após restart:** `docker exec mta-gtasa-world tail -n 30 /src/server/mods/deathmatch/logs/server.log` (exigir `7 loaded, 0 failed`, zero erros e zero deprecation warnings).

---

## 4. Ordem Sugerida de Execução na Próxima Sessão
1. **Wave 1 (Quick Wins & Bugs Críticos):**
   - Fix teleporte (`setElementPosition` explícito em `gtasa_freeroam/server/s_main.lua`).
   - Fix animação + grito do caixa no assalto (`gtasa_world/server/s_main.lua` + `c_world_ui.lua`).
   - Mapa de localização com POIs + jogadores + **Waypoints (GPS)** (substituindo teleporte no mapa em `gtasa_freeroam/client/c_freeroam_ui.lua`).
2. **Wave 2 (IA Viva: Polícia + Tráfego + Pedestres):**
   - **Polícia agressiva:** remover `Busted`, desembarque real no servidor (`removePedFromVehicle`) quando alvo a pé ou carro parado, ramming em movimento, drive-by em `3★+`, canhão do **Rhino** em `6★`, desvio de obstáculos/prédios, e fix do `reportLOS` syncer check.
   - **Tráfego:** `CNaviNode` / offset de mão direita nas vias + `checkBuildings = true` com pitch elevado nos 3 raycasts + unstuck robusto.
   - **Pedestres:** `onClientPedDamage` → `gtasa:peds:reportPedDamage` (revidar corpo a corpo!) + NPCs armados (`fight_gun`) que trocam tiro.
3. **Wave 3 (Sandbox ModMenu Expansão + QoL):**
   - Seletor de cores (primária/secundária/faróis) + tunagem completa (rodas, spoiler, nitro, hidráulica, placa, paintjob).
   - Catálogo expandido de Skins + painel de Stats do Jogador (Muscle, Fat, Max Health, Stamina, Hitman Skills).
   - Modo **Voar Superman** (voando como se estivesse nadando, sincronizado no coop).
   - **Velocímetro minimalista**, **Câmera em Primeira Pessoa** e **Drive-By (atirar de dentro do carro)** para jogadores.
4. **Wave 4 (Verificação + Restart Live Docker + Commit).**
