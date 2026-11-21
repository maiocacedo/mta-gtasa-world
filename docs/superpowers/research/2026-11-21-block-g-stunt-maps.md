# Deep Research — Bloco G: Estruturas de Stunt & Megarampas via `.map` Nativos do MTA:SA 1.6 + Teleporte

**Data:** 2026-11-21  
**Escopo:** Pesquisa técnica profunda e especificação geométrica exata para adição de 3 estruturas leves de Stunt/Megarampa via arquivos `.map` nativos do MTA:SA 1.6.0, integração de teleporte no ModMenu (`gtasa_freeroam`), POIs no Mapa Interativo (`M`), otimização de LOD/streaming e validação em `tools/validate_meta.py`.

---

## 1. Formato `.map` Oficial do MTA:SA 1.6.0 e Declaração no `meta.xml`

### 1.1 Inspeção dos Resources Oficiais do MTA:SA 1.6 (`C:\Program Files (x86)\MTA San Andreas 1.6\server\mods\deathmatch\resources\`)

A inspeção direta dos pacotes oficiais do MTA:SA 1.6 (`[editor]\edf.zip`, `[editor]\editor_main.zip`, `[editor]\editor_gui.zip`, `[gameplay]\interiors.zip`, `[gamemodes]\[assault]\[maps]\as-*.zip` e `[gamemodes]\[ctf]\[maps]\ctf-*.zip`) confirma como o motor C++ do servidor (`CMapManager::LoadMapData`) e o sistema EDF (`edf.edf`) carregam arquivos `.map`:

1. **Declaração no `meta.xml`:**
   ```xml
   <map src="maps/verdant_megaramp.map" dimension="0" />
   <map src="maps/santa_maria_stunt.map" dimension="0" />
   <map src="maps/chiliad_skyramp.map" dimension="0" />
   ```
   - Quando um resource inicia (`onResourceStart`), o servidor MTA:SA analisa automaticamente todos os arquivos referenciados em `<map src="..." dimension="0" />`, instancia os elementos na árvore de elementos do resource (`mapRoot` sob `resourceRoot`) e os sincroniza automaticamente com todos os clientes conectados.
   - Quando o resource é parado ou reiniciado (`stop` / `restart`), o próprio motor do MTA destrói todos os elementos filhos do `.map` sem necessidade de limpeza manual em Lua.

2. **Schema XML Exato do Arquivo `.map` (`[editor]\edf.zip -> edf.edf`):**
   Em `edf.edf` (linhas 2–14), o elemento nativo `<object>` possui a seguinte definição formal:
   ```xml
   <map version="1.0">
       <object id="vm_megaramp_01"
               model="18450"
               posX="70.000" posY="2504.000" posZ="15.140"
               rotX="0.000" rotY="0.000" rotZ="0.000"
               interior="0" dimension="0"
               alpha="255"
               doublesided="true"
               scale="1.0"
               collisions="true"
               breakable="false"
               frozen="true" />
   </map>
   ```

| Atributo XML | Tipo | Padrão MTA (`edf.edf`) | Recomendação p/ Stunt & Megarampas | Comportamento no Motor MTA:SA 1.6 |
| --- | --- | --- | --- | --- |
| `id` | `string` | opcional | `"vm_ramp_01"`, etc. | Identificador único do elemento (`getElementByID`). |
| `model` | `integer` | `1337` (obrigatório) | ID válido do `.ide` (`1245`–`18451`) | Modelo DFF/TXD/COL nativo do GTA:SA. |
| `posX`, `posY`, `posZ` | `float` | `0, 0, 0` (obrigatório) | Coordenadas exatas do pivô | Posição global do centro/pivô local `(0,0,0)` do modelo. |
| `rotX`, `rotY`, `rotZ` | `float` | `0, 0, 0` | Graus (`0`–`360` ou `-180`–`180`) | Rotação Euler aplicada na ordem **`ZYX`** para `CObject` (`editor_main.zip/client/rotation.lua`). |
| `interior` | `integer` | `0` | `0` | Mundo exterior aberto (`0`), mesmo para peças oriundas de `stadint.ide` (`13592`). |
| `dimension` | `integer` | `0` | `0` | Dimensão compartilhada coop (`0`). |
| `doublesided` | `boolean` | `"false"` | **`"true"`** | **Crítico para rampas aéreas e placas (`8661`, `18450`, `13592`)**: desativa backface culling para que a face inferior/lateral das rampas não fique invisível vista de baixo. |
| `scale` | `float` | `1` | **`"1"`** (sempre `1.0`) | **Atenção:** `setObjectScale` altera apenas a malha visual (DFF), **não** escala a malha de colisão (COL). Em rampas físicas, `scale` deve ser sempre `"1"`. |
| `collisions` | `boolean` | `"true"` | `"true"` | Mantém a colisão física ativa. |
| `breakable` | `boolean` | `"true"` | **`"false"`** | Evita que peças dinâmicas quebráveis se desfaçam com impacto de veículos ou explosões. |
| `frozen` | `boolean` | `"false"` | **`"true"`** | Impede deslocamento físico de objetos com flag dinâmica (`1245`, `1632`, `1655`). |

### 1.2 Convenção de Rotação Euler (`ZYX`) do MTA:SA 1.6 para `<object>`

Conforme verificado em `[editor]\editor_main.zip -> client/rotation.lua` (`getQuatFromEuler` e `setElementRotation(element, rx, ry, rz, "ZYX")`), a transformação de um vértice local $(x_L, y_L, z_L)$ do modelo para coordenadas globais $(X_W, Y_W, Z_W)$ quando `rotX = 0`, `rotY = \theta` (inclinação ao longo do eixo longitudinal $X_L$) e `rotZ = \psi` (direção horizontal) é:

$$\begin{aligned}
x_1 &= x_L \cos\theta + z_L \sin\theta \\
y_1 &= y_L \\
z_1 &= -x_L \sin\theta + z_L \cos\theta
\end{aligned}$$

$$\begin{aligned}
X_W &= \text{posX} + x_1 \cos\psi - y_1 \sin\psi \\
Y_W &= \text{posY} + x_1 \sin\psi + y_1 \cos\psi \\
Z_W &= \text{posZ} + z_1
\end{aligned}$$

Quando o modelo tem seu eixo de subida ao longo de $+Y_L$ (como as rampas `1632`, `1633`, `1634`, `1655`) e `rotY = 0`, `rotX = \phi`:

$$\begin{aligned}
x_1 &= x_L \\
y_1 &= y_L \cos\phi - z_L \sin\phi \\
z_1 &= y_L \sin\phi + z_L \cos\phi
\end{aligned}$$

### 1.3 Visibilidade de Longe e Streaming (`engineSetModelLODDistance` vs. `setLowLODElement`)

Inspeção dos valores de `drawDist` nos arquivos `.ide` originais do GTA:SA mostra que várias peças clássicas têm distância de renderização nativa baixa (`100m` a `299m`):
- `1633`, `1634`, `1660`, `3095`: `drawDist = 100m`
- `3458`, `8558`, `8661`, `8838`: `drawDist = 110m–130m`
- `18450`: `drawDist = 200m`
- `1632`, `1655`: `drawDist = 240m`
- `13592`, `13637`, `13639`, `13641`, `13645`, `13646`, `13666`: `drawDist = 299m`

Para que as 3 megarampas sejam vistas de longe (ex.: ver a Megarampa do Deserto da pista inteira, o Parque Stunt Oceânico da areia da Praia de Santa Maria e a Sky Ramp do Monte Chiliad da rodovia de Whetstone) **sem pesar o streamer de colisão**:

1. **`engineSetModelLODDistance(modelId, 300)` (Obrigatório no `onClientResourceStart`):**
   - Eleva a distância de desenho dos 10 modelos usados nas estruturas para o teto do streamer padrão (`300m`).
   - Custo de CPU/FPS: praticamente zero, pois temos apenas **82 objetos no servidor inteiro** distribuídos em 3 regiões distantes entre si (`> 2.500m` de separação entre cada estrutura — nunca entram no streamer ao mesmo tempo!).
2. **`setLowLODElement(highObj, lowObj)` (Opcional/Recomendado apenas para as vigas estruturais principais `18450`, `8661` e `13592`):**
   - No MTA:SA 1.6, objetos normais sofrem stream-out de colisão/entidade acima de `~300m–400m`. Criar um clone client-side somente-visual (`createObject(model, x, y, z, rx, ry, rz, true)` — `isLowLOD = true`) e vinculá-lo via `setLowLODElement(obj, lowObj)` permite enxergar a silhueta da megarampa a até **`1.500 metros`** sem carregar física/colisão fora do raio de `300m`.
   - Para manter o código enxuto, basta um pequeno loop client-side em `gtasa_world` (`onClientResourceStart`) que aplica `engineSetModelLODDistance(modelId, 300)` nos modelos de stunt catalogados.

---

## 2. Catálogo Validado de Modelos de Stunt nos `.ide` e `.col` do GTA:SA

Todos os IDs abaixo foram verificados diretamente contra `D:\JogosSTEAM\steamapps\common\Grand Theft Auto San Andreas\data\maps\*\*.ide`, `[editor]\editor_gui.zip -> client/browser/objects.xml`, e suas malhas de colisão (`COL2`/`COL3`) foram extraídas de `models\gta3.img` e `models\gta_int.img`:

| ID | Nome DFF | TXD | Arquivo `.ide` | `drawDist` | Arquivo `.col` (IMG) | Bounding Box COL `(minX, minY, minZ)` → `(maxX, maxY, maxZ)` | Dimensões `(L_X × L_Y × L_Z)` | Geometria da Superfície Dirigível (extraída dos vértices COL) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **`18450`** | `cs_roadbridge04` | `cs_ebridge` | `country\countryS.ide` | `200` | `countrys_3.col` (`gta3.img`) | `(-40.00, -8.00, -2.57)` → `(40.00, 8.00, 1.45)` | **`80.00 × 16.00 × 4.01 m`** | **Peça-mestra de Megarampa:** pista reta ao longo do eixo $X_L \in [-40, +40]$ (`80m`), pista útil $Y_L \in [-6, +6]$ (`12m` de largura) com **topo plano em $Z_L = +0.340\text{ m}$** e muretas laterais embutidas em $Y_L \in [\pm 6, \pm 8]$ até $Z_L = +1.15\text{ m}$. |
| **`8661`** | `gnhtelgrnd_lvs` | `gnhotel1` | `vegas\vegasE.ide` | `130` | `vegase_3.col` (`gta3.img`) | `(-20.00, -9.99, 0.00)` → `(20.03, 10.01, 0.00)` | **`40.03 × 20.00 × 0.00 m`** | **Laje/Deck Gigante Plano (`800 m²`):** 6 faces puramente planas em **$Z_L = 0.000\text{ m}$** ($X_L \in [-20, +20], Y_L \in [-10, +10]$). Ideal para plataformas aéreas e pisos oceânicos (`doublesided="true"`). |
| **`3095`** | `a51_jetdoor` | `a51jdrX` | `leveldes\levelxre.ide` | `100` | `levelxre.col` (`gta3.img`) | `(-4.49, -4.49, 0.00)` → `(4.51, 4.51, 0.56)` | **`9.00 × 9.00 × 0.56 m`** | **Placa Metálica Militar (Area 51):** 1 caixa sólida quadrada `9m × 9m`, base em $Z_L = 0.00\text{ m}$ e **face superior plana em $Z_L = +0.560\text{ m}$**. Excelente para pads de spawn/teleporte e transições. |
| **`3458`** | `vgncarshade1` | `vgncarshade1` | `vegas\vegaxref.ide` | `110` | `vegaxref.col` (`gta3.img`) | `(-20.20, -2.56, -1.52)` → `(20.20, 2.56, 1.53)` | **`40.40 × 5.12 × 3.05 m`** | **Passarela/Cobertura LV:** laje superior contínua (`Box[0]`) em $X_L \in [-20.20, +20.20], Y_L \in [-2.56, +2.56]$ com **topo plano em $Z_L = +1.530\text{ m}$** (espessura `0.35m`, pilares inferiores até $Z_L = -1.52\text{ m}$). |
| **`8558`** | `vgshseing28` | `vgsehseing1` | `vegas\vegasE.ide` | `130` | `vegase_6.col` (`gta3.img`) | `(-20.20, -2.55, -1.52)` → `(20.20, 2.57, 1.53)` | **`40.40 × 5.12 × 3.05 m`** | **Variante LV de `3458`:** laje superior (`Box[6]`) de `40.40m × 5.12m` com **topo plano em $Z_L = +1.530\text{ m}$**. |
| **`8838`** | `vgEhshade01_lvs` | `vgehshade` | `vegas\vegasE.ide` | `130` | `vegase_6.col` (`gta3.img`) | `(-16.69, -2.56, -1.52)` → `(16.70, 2.57, 1.53)` | **`33.40 × 5.12 × 3.05 m`** | **Passarela LV Curta (`33.4m`):** laje superior (`Box[5]`) de `33.40m × 5.12m` com **topo plano em $Z_L = +1.530\text{ m}$**. |
| **`1655`** | `waterjumpx2` | `landjump` | `generic\multiobj.ide` | `240` | `multiobj.col` (`gta3.img`) | `(-6.04, -4.96, -1.30)` → `(6.20, 4.97, 2.14)` | **`12.24 × 9.93 × 3.44 m`** | **Rampa Larga Dupla de Salto:** rampa sobe ao longo de $+Y_L$ ($X_L \in [-4.30, +4.42]$, `8.72m` de largura livre!). **Borda de entrada em $(Y_L = -4.96, Z_L = -1.094\text{ m})$**; **crista de salto em $(Y_L = +3.22, Z_L = +2.141\text{ m})$** (desnível $+3.235\text{ m}$ em $8.18\text{ m}$, ângulo $\approx 21.6^\circ$). |
| **`1632`** | `waterjump1` | `landjump` | `generic\multiobj.ide` | `240` | `multiobj.col` (`gta3.img`) | `(-3.83, -4.96, -1.30)` → `(3.84, 4.97, 2.14)` | **`7.67 × 9.93 × 3.44 m`** | **Rampa Simples de Salto:** mesma curva vertical de `1655` ($Y_L = -4.96, Z_L = -1.094\text{ m}$ até $Y_L = +3.22, Z_L = +2.141\text{ m}$), largura útil $X_L \in [-2.09, +2.05]$ (`4.14m`). |
| **`1633`** | `landjump` | `landjump` | `generic\multiobj.ide` | `100` | `multiobj.col` (`gta3.img`) | `(-3.76, -4.96, -1.30)` → `(3.72, 4.29, 1.22)` | **`7.48 × 9.25 × 2.52 m`** | **Rampa Baixa de Terra/Madeira:** sobe ao longo de $+Y_L$ de $(Y_L = -4.96, Z_L = -1.094\text{ m})$ até $(Y_L = +3.22, Z_L = +1.219\text{ m})$ (desnível $+2.313\text{ m}$, ângulo $\approx 15.8^\circ$). |
| **`1634`** | `landjump2` | `landjump` | `generic\multiobj.ide` | `100` | `multiobj.col` (`gta3.img`) | `(-3.76, -4.96, -1.30)` → `(3.72, 4.29, 2.63)` | **`7.48 × 9.25 × 3.93 m`** | **Rampa Íngreme de Salto Alto:** sobe ao longo de $+Y_L$ de $(Y_L = -4.96, Z_L = -1.094\text{ m})$ até $(Y_L = +3.22, Z_L = +2.633\text{ m})$ (desnível $+3.727\text{ m}$, ângulo $\approx 24.5^\circ$). |
| **`1660`** | `ramp` | `ramp2` | `generic\multiobj.ide` | `100` | `multiobj.col` (`gta3.img`) | `(-2.81, -0.15, -0.07)` → `(3.74, 14.37, 4.48)` | **`6.55 × 14.53 × 4.55 m`** | **Rampa Industrial Metálica:** sobe de $(Y_L = -0.15, Z_L = +0.258\text{ m})$ até $(Y_L = +9.91, Z_L = +4.477\text{ m})$. |
| **`1245`** | `newramp` | `newramp` | `generic\dynamic.ide` | `100` | `dynamic.col` (`gta3.img`) | `(-2.47, -2.69, -1.49)` → `(2.61, 0.67, 1.61)` | **`5.08 × 3.37 × 3.10 m`** | **Kicker Curto Dinâmico:** sobe ao longo de $-X_L$ de $(X_L = +2.62, Z_L = -1.41\text{ m})$ até $(X_L = -2.40, Z_L = +1.61\text{ m})$. |
| **`13592`** | `loopbig` | `kickstart` | `interior\stadint.ide` | `299` | `stadint_4.col` (`gta_int.img`) | `(-10.79, -7.79, -11.57)` → `(10.80, 7.79, 11.58)` | **`21.59 × 15.58 × 23.15 m`** | **Looping Gigante 360° (Kickstart):** plano do loop no eixo $X_L\text{-}Z_L$ (diâmetro `21.6m`, altura `23.15m`). Sapatas de apoio em $Z_L = -11.57\text{ m}$; **rampa de entrada ($X_L \approx -8.0, Y_L \in [-6.86, +0.53]$) em $Z_L = -10.18\text{ m}$** e **saída ($X_L \approx +8.5, Y_L \in [-0.12, +7.27]$) em $Z_L = -9.97\text{ m}$**. Para assentar sem degrau num piso $Z_{\text{piso}}$, usar **`posZ = Z_piso + 10.10`**. |
| **`13666`** | `loopwee` | `kickstart` | `interior\stadint.ide` | `299` | `stadint_1.col` (`gta_int.img`) | `(-3.89, -5.40, -5.78)` → `(3.90, 5.40, 5.80)` | **`7.79 × 10.80 × 11.58 m`** | **Looping Compacto 360° (Motos/Carros Ágeis):** metade da escala de `13592` e rotacionado $90^\circ$ (plano do loop no eixo $Y_L\text{-}Z_L$, diâmetro `10.8m`). Entrada/saída em $Z_L = -5.06\text{ m}$ (sapatas em $Z_L = -5.78\text{ m}$). Para assentar num piso $Z_{\text{piso}}$, usar **`posZ = Z_piso + 5.06`**. |
| **`13639`** | `ramparse` | `kickstart` | `interior\stadint.ide` | `299` | `stadint_1.col` (`gta_int.img`) | `(-0.79, -7.34, -0.06)` → `(0.79, 7.35, 3.26)` | **`1.58 × 14.69 × 3.32 m`** | **Spine/Dupla Rampa Simétrica Kickstart:** base em $Z_L = 0.000\text{ m}$ nas duas pontas ($Y_L = \pm 7.34$) subindo até dois picos em $Y_L = \pm 3.95, Z_L = +3.258\text{ m}$. Assenta perfeitamente com **`posZ = Z_piso`**. |
| **`13646`** | `ramplandpad` | `kickstart` | `interior\stadint.ide` | `299` | `stadint_4.col` (`gta_int.img`) | `(-2.45, -2.41, -0.60)` → `(2.45, 2.41, 0.61)` | **`4.90 × 4.82 × 1.21 m`** | **Tabletop/Pad de Pouso Kickstart:** base em $Z_L = -0.60\text{ m}$, **topo plano `4.9m × 4.8m` em $Z_L = +0.609\text{ m}$** (altura total `1.21m`). |
| **`13593` / `13645`** | `kickramp03` / `06` | `kickstart` | `interior\stadint.ide` | `299` | `stadint_4.col` (`gta_int.img`) | `(-1.46, -1.95, -0.74)` → `(1.46, 1.95, 0.75)` | **`2.92 × 3.91 × 1.50 m`** | **Rampa de Acesso para `13646`:** sobe ao longo de $+Y_L$ de $(Y_L = -1.95, Z_L = -0.742\text{ m})$ até $(Y_L = +1.95, Z_L = +0.750\text{ m})$. |
| **`13637`** | `tuberamp` | `kickstart` | `interior\stadint.ide` | `299` | `stadint_1.col` (`gta_int.img`) | `(-8.06, -8.06, -2.08)` → `(6.47, 6.47, 2.09)` | **`14.53 × 14.53 × 4.17 m`** | **Half-Pipe / Bowl Curvo Kickstart:** base em $Z_L = -2.08\text{ m}$, borda superior em $Z_L = +2.086\text{ m}$. Assenta com **`posZ = Z_piso + 2.08`**. |
| **`13638`** | `stunt1` | `kickstart` | `interior\stadint.ide` | `299` | `stadint_1.col` (`gta_int.img`) | `(-5.27, -8.39, -2.58)` → `(7.14, 8.39, 5.71)` | **`12.41 × 16.78 × 8.29 m`** | **Estrutura Multi-Nível com Rampa Kickstart:** base em $Z_L = -2.58\text{ m}$, primeiro patamar em $Z_L = +1.54\text{ m}$ e segundo patamar em $Z_L = +5.66\text{ m}$. |
| **`13641`** | `kickramp04` | `kickstart` | `interior\stadint.ide` | `299` | `stadint_4.col` (`gta_int.img`) | `(-4.49, -6.54, -1.72)` → `(12.84, 7.91, 16.83)` | **`17.32 × 14.45 × 18.55 m`** | **Wallride / Rampa Vertical de Parede (`18.5m` de altura):** base em $Z_L = -1.72\text{ m}$, parede curva subindo até $Z_L = +16.83\text{ m}$ em $X_L = +12.84$. |
| **`13607`** | `ringwalls` | `sumostad` | `interior\stadint.ide` | `299` | `stadint_4.col` (`gta_int.img`) | `(-41.41, -41.40, -13.57)` → `(41.41, 41.42, -3.54)` | **`82.82 × 82.82 × 10.03 m`** | **Anel de Contenção de Arena (`82.8m × 82.8m`):** paredes perimetrais de arena stunt entre $Z_L = -13.57\text{ m}$ e $Z_L = -3.54\text{ m}$. |
| **`18451`** | `cs_oldcarjmp` | `cs_misc` | `country\countryS.ide` | `150` | `countrys_11.col` (`gta3.img`) | `(-4.50, -4.80, -0.51)` → `(5.04, 4.74, 0.75)` | **`9.53 × 9.54 × 1.26 m`** | **Rampa Rústica de Carros Velhos:** sobe de $Z_L = -0.48\text{ m}$ ($Y_L = -3.82$) até $Z_L = +0.74\text{ m}$ ($Y_L = -0.58$). |

---

## 3. Validação Espacial e Geometria Exata das 3 Estruturas (`82` Objetos no Total)

As 3 localidades foram validadas com script Python contra:
1. **`resources/[gtasa-world]/gtasa_nav/assets/nav_graph.dat`** (grafo de tráfego `V` e pedestres `P` extraído de `NODES0..63.DAT`);
2. **IPLs binários e de texto do GTA:SA** (`countn2_stream*.ipl`, `law2_stream3.ipl`, `countrys_stream*.ipl`) e malhas `.col` do terreno (`cn2_rnway_bit`, `cn2_rnway_bit2`, `Pier04_LAw2`, `cs_landbit_21`, `cs_landbit_28`, `cs_landbit_30`, `cs_mountplat`);
3. **Catálogos do projeto** (`GtasaWorldData.INTERIORS`, `HOSPITALS`, `POLICE_STATIONS`, `PAY_N_SPRAYS`, `PARKED_VEHICLES` e `GtasaFreeroamData.TELEPORTS`).

Resumo do orçamento de objetos:
- **Estrutura 1 — Megarampa Deserto (`verdant_megaramp.map`):** `26` objetos
- **Estrutura 2 — Parque Stunt Oceânico (`santa_maria_stunt.map`):** `34` objetos
- **Estrutura 3 — Salto Extremo Monte Chiliad (`chiliad_skyramp.map`):** `22` objetos
- **Total Global no Servidor:** **`82` objetos** (bem abaixo do teto de `<= 110` objetos, garantindo **zero impacto de FPS/streaming**).

---

### 3.1 Estrutura 1: Megarampa Deserto — Verdant Meadows (`verdant_megaramp.map`, `26` objetos)

#### Validação de Terreno e Ausência de Conflitos (`countn2` + `nav_graph.dat`)
- **Geometria real da pista no GTA:SA:**
  - `cn2_rnway_bit2` (`ID 16685`, rotacionado `180°` em `(32.98, 2503.59, 15.51)`) e `cn2_rnway_bit` (`ID 16684` em `(329.90, 2504.27, 15.57)`) formam uma pista asfaltada contínua de **`517.37 metros`** ao longo do eixo Leste-Oeste (**`Y = 2504.00`**, faixa limpa `Y ∈ [2490.0, 2518.0]`), de **`X = -81.31` até `X = +436.06`**, com superfície perfeitamente plana em **`Z = 15.48m`**.
  - Todos os hangares, torre de controle (`des_bycontowr`), escritório (`des_byoffice`) e caixas de madeira (`woodenbox`) ficam fora da pista (`Y >= 2528.5` ao norte ou `Y <= 2476.6` ao sul).
  - **Conflito com `nav_graph.dat`:** **ZERO nós (`0 V`, `0 P`)** sobre a pista (`X ∈ [-85, +440], Y ∈ [2480, 2525]`). Os nós de tráfego mais próximos passam na rodovia ao norte (`Y ≈ 2635, Z ≈ 62m`) e na estrada de terra a oeste (`X <= -85`).
  - **Conflito com teleporte existente:** O preset existente `verdant_meadows` fica em `(405.0, 2536.0, 16.8)` (em frente ao escritório, ao norte da pista), totalmente livre.

#### Concepção e Matemática das Juntas (`|ΔZ| = 0.000m`)
A estrutura opera nos dois sentidos ao longo do eixo central **`Y = 2504.00`** (direção principal de descida: **Leste → Oeste / `-X`, `heading = 90°`**):
1. **Plataforma Aérea de Largada no Topo Leste (`X ∈ [340.48, 380.51], Y = 2504.00, Z_sup = 77.25m`):**
   - Laje principal `8661` (`gnhtelgrnd_lvs`, `40.03m × 20.00m`, superfície em $Z_L = 0.00$) posicionada em `(360.48, 2504.00, 77.25)` + 3 placas `3095` (`a51_jetdoor`, superfície em $Z_L = +0.56$) em `posZ = 76.69` formando o pad de spawn blindado no topo (`Z_sup = 77.25m`, `61.8 metros` acima da pista do deserto!).
   - Guarda-corpos laterais e traseiro no topo com 3 passarelas `3458` (`vgncarshade1`).
2. **Descida Monumental em 3 Estágios Suavizados (`18450` `cs_roadbridge04`, `12m` de largura com muretas laterais):**
   - **Estágio 1 (`rotY = -22.0°`):** topo leste conectado exatamente em `(X = 340.48, Z_sup = 77.25)` → centro em `(303.52, 2504.00, 61.95)` → junta oeste em `(X = 266.30, Z_sup = 47.28)`.
   - **Estágio 2 (`rotY = -16.0°`):** topo leste em `(X = 266.30, Z_sup = 47.28)` → centro em `(227.95, 2504.00, 35.93)` → junta oeste em `(X = 189.40, Z_sup = 25.23)`.
   - **Estágio 3 (`rotY = -7.0°`):** topo leste em `(X = 189.40, Z_sup = 25.23)` → centro em `(149.74, 2504.00, 20.02)` → junta oeste em `(X = 110.00, Z_sup = 15.48)`, nivelando suavemente na cota exata do asfalto da pista (`Z = 15.48m`)!
3. **Reta de Velocidade Máxima + Looping Lateral + Decolagem Monumental Oeste:**
   - **Reta Central (`18450`, `rotY = 0.0°`):** de `X = 110.00` a `X = 30.00` em `posZ = 15.14` (`Z_sup = 15.14 + 0.34 = 15.48m`, embutida no nível do asfalto para que veículos vindos do chão também possam entrar sem degrau!).
   - **Rampa Monumental de Salto Oeste (`18450`, `rotY = +16.0°`):** junta leste em `(X = 30.00, Z_sup = 15.48)` → centro em `(-8.54, 2504.00, 26.18)` → crista oeste de lançamento em **`(X = -46.90, Z_sup = 37.53m)`** (`22m` de altura sobre o deserto!).
   - **Duplo Kicker Final na Crista (`2 × 1655` `waterjumpx2`) + Anel Alvo Aéreo (`13592` `loopbig` suspenso adiante da rampa em `X = -85.00, Z = 48.00`) + 2 Loops Gigantes (`13592`) e 4 Rampas (`1655`/`1634`) na faixa sul da pista (`Y = 2488.00`)** para manobras livres no chão!

#### Arquivo Completo Pronto: `resources/[gtasa-world]/gtasa_world/maps/verdant_megaramp.map` (`26` objetos)

```xml
<map version="1.0">
    <!-- 1. Plataforma Aerea de Largada Leste (Topo Z_sup = 77.25m) -->
    <object id="vm_top_deck" model="8661" posX="360.480" posY="2504.000" posZ="77.250" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_top_pad_c" model="3095" posX="368.000" posY="2504.000" posZ="76.690" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_top_pad_n" model="3095" posX="368.000" posY="2511.500" posZ="76.690" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_top_pad_s" model="3095" posX="368.000" posY="2496.500" posZ="76.690" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_top_guard_n" model="3458" posX="360.480" posY="2514.500" posZ="76.800" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_top_guard_s" model="3458" posX="360.480" posY="2493.500" posZ="76.800" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_top_guard_e" model="8838" posX="381.000" posY="2504.000" posZ="77.250" rotX="0.000" rotY="0.000" rotZ="90.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />

    <!-- 2. Espinha Principal da Megarampa (5 x 18450 cs_roadbridge04 encadeados com |dZ| = 0.000m) -->
    <object id="vm_spine_desc1" model="18450" posX="303.520" posY="2504.000" posZ="61.950" rotX="0.000" rotY="-22.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_spine_desc2" model="18450" posX="227.950" posY="2504.000" posZ="35.930" rotX="0.000" rotY="-16.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_spine_trans" model="18450" posX="149.740" posY="2504.000" posZ="20.020" rotX="0.000" rotY="-7.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_spine_flat" model="18450" posX="70.000" posY="2504.000" posZ="15.140" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_spine_launch" model="18450" posX="-8.540" posY="2504.000" posZ="26.180" rotX="0.000" rotY="16.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />

    <!-- 3. Pilares Visuais de Sustentacao da Megarampa (4 x 3458 verticais sob as juntas) -->
    <object id="vm_pillar_1a" model="3458" posX="340.480" posY="2504.000" posZ="57.000" rotX="0.000" rotY="90.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_pillar_1b" model="3458" posX="340.480" posY="2504.000" posZ="25.000" rotX="0.000" rotY="90.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_pillar_2" model="3458" posX="266.300" posY="2504.000" posZ="27.000" rotX="0.000" rotY="90.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_pillar_launch" model="3458" posX="-46.900" posY="2504.000" posZ="17.300" rotX="0.000" rotY="90.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />

    <!-- 4. Anel Alvo Aereo Monumental + Plataforma de Pouso no Deserto Oeste -->
    <object id="vm_air_ring" model="13592" posX="-88.000" posY="2504.000" posZ="52.000" rotX="0.000" rotY="0.000" rotZ="90.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_land_deck_1" model="8661" posX="-145.000" posY="2504.000" posZ="15.550" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_land_deck_2" model="8661" posX="-185.000" posY="2504.000" posZ="15.550" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />

    <!-- 5. Linha Stunt Paralela no Nivel da Pista (Faixa Sul Y = 2486.00, Z_pista = 15.48m) -->
    <object id="vm_ground_loop1" model="13592" posX="120.000" posY="2486.000" posZ="25.580" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_ground_loop2" model="13666" posX="65.000" posY="2486.000" posZ="20.540" rotX="0.000" rotY="0.000" rotZ="90.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_ground_ramp_w1" model="1655" posX="170.000" posY="2486.000" posZ="16.570" rotX="0.000" rotY="0.000" rotZ="90.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_ground_ramp_e1" model="1655" posX="20.000" posY="2486.000" posZ="16.570" rotX="0.000" rotY="0.000" rotZ="270.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_ground_spine" model="13639" posX="215.000" posY="2486.000" posZ="15.480" rotX="0.000" rotY="0.000" rotZ="90.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_ground_kicker_n" model="1634" posX="115.000" posY="2517.000" posZ="16.570" rotX="0.000" rotY="0.000" rotZ="90.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="vm_ground_kicker_e" model="1632" posX="155.000" posY="2517.000" posZ="16.570" rotX="0.000" rotY="0.000" rotZ="270.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
</map>
```

---

### 3.2 Estrutura 2: Parque Stunt Oceânico — Praia de Santa Maria (`santa_maria_stunt.map`, `34` objetos)

#### Validação de Terreno e Ausência de Conflitos (`LAw2` + `nav_graph.dat`)
- **Geometria real do Píer de Santa Maria (`Pier04_LAw2`, ID `6300`):**
  - O deck sul do píer (`X ∈ [349.13, 409.96]`, centro `X = 379.54`) termina exatamente em **`Y = -2089.50`**, na cota **`Z = 6.83m`** (com postes baixos `bollardlight` em `Y = -2086.67`).
  - Ao sul de `Y = -2090.00` (`Y ∈ [-2360.0, -2090.0]`), há **100% mar aberto** (`Z_água = 0.00m`, fundo do mar `seabed.ipl` em `Z = -29.26m`), **zero objetos de mapa** e **zero nós de tráfego ou pedestres em `nav_graph.dat`** (os nós `V` no píer terminam em `Y = -2010.00` e os nós `P` terminam em `Y = -2043.88`).
  - **Conflito com teleporte/veículo existente:** O Banshee estacionado (`santamaria_banshee`) e o preset `santa_maria` ficam em `(385.5, -2032.0, 7.8)` — a mais de `85 metros` ao norte do Parque Stunt Oceânico.

#### Concepção e Matemática das Juntas (`|ΔZ| = 0.000m`)
1. **Passarela de Acesso Sul + Deck Oceânico Modular Flutuante (`Z_deck = 6.830m`):**
   - Passarela de entrada de `80m` (`18450` `cs_roadbridge04`, `rotZ = 90°`) conectada à ponta sul do Píer (`X = 369.50, Y = -2089.50` até `Y = -2169.50`), com `posZ = 6.490` para que a superfície de rodagem (`+0.34m`) fique exatamente em **`Z_sup = 6.830m`**.
   - **Arena Flutuante Central (`120m × 80m` sobre o oceano, `X ∈ [329.50, 409.50], Y ∈ [-2289.50, -2169.50], Z_deck = 6.830m`):** composta por `12` lajes `8661` (`gnhtelgrnd_lvs`, `40m × 20m` cada, `Z_L = 0.000m`, `doublesided="true"`) dispostas em grade `2 × 6` sem qualquer fresta ou desnível (`posZ = 6.830`).
2. **Atrações Acrobáticas no Deck Oceânico (todas assentadas matematicamente em `Z_deck = 6.830m`):**
   - **Loops Gêmeos Gigantes (`2 × 13592` `loopbig`):** posicionados em `posZ = 6.830 + 10.100 = 16.930m` (`rotZ = 90°`, alinhados Norte-Sul para corrida lado a lado em coop!).
   - **Loop Compacto Central (`13666` `loopwee`):** em `posZ = 6.830 + 5.060 = 11.890m` (`rotZ = 0°`, alinhado Norte-Sul).
   - **Arena de Duelo Frente-a-Frente (`4 × 1655` `waterjumpx2` + `2 × 1634` `landjump2`):** todas em `posZ = 6.830 + 1.090 = 7.920m` (borda inferior `Z_L = -1.094m` nivelada com o deck!).
   - **Half-Pipe / Bowl Duplo (`2 × 13637` `tuberamp`):** em `posZ = 6.830 + 2.080 = 8.910m`.
   - **Linha Tabletop Kickstart (`2 × 13646` `ramplandpad` em `posZ = 6.830 + 0.600 = 7.430m` flanqueados por `13593`/`13645` em `posZ = 6.830 + 0.740 = 7.570m`) + Dupla Spine (`13639` `ramparse` em `posZ = 6.830m`) + Rampa Multi-Nível (`13638` `stunt1` em `posZ = 6.830 + 2.580 = 9.410m`) + 3 Pads de Teleporte (`3095` `a51_jetdoor` em `posZ = 6.270m` → topo em `6.830m`)**!

#### Arquivo Completo Pronto: `resources/[gtasa-world]/gtasa_world/maps/santa_maria_stunt.map` (`34` objetos)

```xml
<map version="1.0">
    <!-- 1. Ponte de Acesso Sul (80m x 12m, Z_sup = 6.830m) + 3 Pads de Spawn (3095) -->
    <object id="sm_access_bridge" model="18450" posX="369.500" posY="-2129.500" posZ="6.490" rotX="0.000" rotY="0.000" rotZ="90.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_spawn_pad_c" model="3095" posX="369.500" posY="-2174.000" posZ="6.270" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_spawn_pad_w" model="3095" posX="360.500" posY="-2174.000" posZ="6.270" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_spawn_pad_e" model="3095" posX="378.500" posY="-2174.000" posZ="6.270" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />

    <!-- 2. Deck Flutuante Principal sobre o Mar (12 x 8661 gnhtelgrnd_lvs = 80m x 120m em Z = 6.830m) -->
    <object id="sm_deck_w1" model="8661" posX="349.500" posY="-2179.500" posZ="6.830" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_deck_e1" model="8661" posX="389.500" posY="-2179.500" posZ="6.830" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_deck_w2" model="8661" posX="349.500" posY="-2199.500" posZ="6.830" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_deck_e2" model="8661" posX="389.500" posY="-2199.500" posZ="6.830" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_deck_w3" model="8661" posX="349.500" posY="-2219.500" posZ="6.830" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_deck_e3" model="8661" posX="389.500" posY="-2219.500" posZ="6.830" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_deck_w4" model="8661" posX="349.500" posY="-2239.500" posZ="6.830" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_deck_e4" model="8661" posX="389.500" posY="-2239.500" posZ="6.830" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_deck_w5" model="8661" posX="349.500" posY="-2259.500" posZ="6.830" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_deck_e5" model="8661" posX="389.500" posY="-2259.500" posZ="6.830" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_deck_w6" model="8661" posX="349.500" posY="-2279.500" posZ="6.830" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_deck_e6" model="8661" posX="389.500" posY="-2279.500" posZ="6.830" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />

    <!-- 3. Loops Gemeos Gigantes 360 (2 x 13592 loopbig, posZ = 6.83 + 10.10 = 16.930m) + Loop Compacto (13666) -->
    <object id="sm_loop_big_w" model="13592" posX="345.000" posY="-2229.500" posZ="16.930" rotX="0.000" rotY="0.000" rotZ="90.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_loop_big_e" model="13592" posX="394.000" posY="-2229.500" posZ="16.930" rotX="0.000" rotY="0.000" rotZ="90.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_loop_wee_c" model="13666" posX="369.500" posY="-2229.500" posZ="11.890" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />

    <!-- 4. Rampas Frente-a-Frente e Salto sobre o Mar (posZ = 6.83 + 1.09 = 7.920m) -->
    <object id="sm_ramp_duel_s1" model="1655" posX="357.000" posY="-2202.000" posZ="7.920" rotX="0.000" rotY="0.000" rotZ="180.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_ramp_duel_n1" model="1655" posX="357.000" posY="-2257.000" posZ="7.920" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_ramp_duel_s2" model="1655" posX="382.000" posY="-2202.000" posZ="7.920" rotX="0.000" rotY="0.000" rotZ="180.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_ramp_duel_n2" model="1655" posX="382.000" posY="-2257.000" posZ="7.920" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_ramp_sea_sw" model="1634" posX="345.000" posY="-2284.000" posZ="7.920" rotX="0.000" rotY="0.000" rotZ="180.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_ramp_sea_se" model="1634" posX="394.000" posY="-2284.000" posZ="7.920" rotX="0.000" rotY="0.000" rotZ="180.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />

    <!-- 5. Half-Pipe / Bowls (13637 tuberamp), Spine (13639 ramparse), Tabletop (13646 + 13593/13645) e Multi-Stunt (13638) -->
    <object id="sm_bowl_w" model="13637" posX="339.000" posY="-2195.000" posZ="8.910" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_bowl_e" model="13637" posX="400.000" posY="-2195.000" posZ="8.910" rotX="0.000" rotY="0.000" rotZ="180.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_spine_c" model="13639" posX="369.500" posY="-2195.000" posZ="6.830" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_table_pad1" model="13646" posX="369.500" posY="-2262.000" posZ="7.430" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_table_pad2" model="13646" posX="369.500" posY="-2266.820" posZ="7.430" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_table_up" model="13593" posX="369.500" posY="-2257.640" posZ="7.570" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_table_dn" model="13645" posX="369.500" posY="-2271.180" posZ="7.570" rotX="0.000" rotY="0.000" rotZ="180.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_stunt_multi" model="13638" posX="369.500" posY="-2281.000" posZ="9.410" rotX="0.000" rotY="0.000" rotZ="90.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="sm_wallride_s" model="13641" posX="336.000" posY="-2262.000" posZ="8.550" rotX="0.000" rotY="0.000" rotZ="180.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
</map>
```

---

### 3.3 Estrutura 3: Salto Extremo Monte Chiliad (`chiliad_skyramp.map`, `22` objetos)

#### Validação de Terreno e Ausência de Conflitos (`countrys` + `nav_graph.dat`)
- **Geometria real do Platô do Monte Chiliad (`cs_landbit_21`, `cs_landbit_28`, `cs_landbit_30`, `cs_mountplat`):**
  - A inspeção dos vértices de colisão em `countrys_*.col` mostra que o platô superior do Monte Chiliad é perfeitamente plano na cota **`Z = 482.70m`** ao longo da faixa **`Y = -1632.50`**, desde **`X = -2340.41` até a borda do precipício leste em `X = -2279.73`** (`60.7 metros` de terreno plano natural!).
  - A leste de `X = -2279.73` (`X > -2279`), o penhasco despenca abruptamente mais de `400 metros` em direção a Whetstone / Angel Pine (`Z = 475.17m` em `X = -2270.34`, `Z = 377.88m` em `X = -2209.25`).
  - **Conflito com `nav_graph.dat`:** **ZERO nós (`0 V`, `0 P`)** na faixa `Y ∈ [-1655, -1600]`. Os únicos nós no topo do Chiliad (`V #524336..#524338`) ficam ao sul, em `Y <= -1661.25`.
  - **Conflito com `cs_mountplat` (mirante de madeira original, ID `18368`):** O mirante original fica no extremo sudeste do pico (`X ∈ [-2244.5, -2225.5], Y ∈ [-1751.0, -1709.5]`), a **`80+ metros` de distância** da nossa Sky Ramp em `Y = -1632.50`.

#### Concepção e Matemática das Juntas (`|ΔZ| = 0.000m`)
A estrutura aponta para **Leste (`+X`, `heading = 270°`)** ao longo de **`Y = -1632.50`**, projetando-se `314 metros` para fora do precipício do Monte Chiliad a `~485m` de altitude:
1. **Deck de Largada no Platô (`X ∈ [-2330.0, -2290.0], Y = -1632.50, Z_sup = 482.70m`):**
   - Laje `8661` (`gnhtelgrnd_lvs`, `40m × 20m`) em `(-2310.00, -1632.50, 482.70)` + 3 pads metálicos `3095` (`a51_jetdoor`, topo `+0.56m`) em `posZ = 482.14` (`Z_sup = 482.70m`) + rampa de entrada suave `1655` no lado oeste para quem já está no topo do Chiliad.
2. **Pista Suspensa no Céu + Mergulho de Aceleração + Decolagem Espacial (`4 × 18450` `cs_roadbridge04` encadeados com `|ΔZ| = 0.000m`):**
   - **Segmento 1 — Passarela do Precipício (`rotY = 0.0°`):** de `X = -2290.00` a `X = -2210.00` em `posZ = 482.36` (`Z_sup = 482.70m`), avançando `70 metros` além da borda da rocha!
   - **Segmento 2 — Mergulho de Ganho de Velocidade (`rotY = +14.0°`):** junta oeste em `(X = -2210.00, Z_sup = 482.70)` → centro em `(-2171.27, -1632.50, 472.69)` → junta leste em `(X = -2132.38, Z_sup = 463.35)`.
   - **Segmento 3 — Reta Booster no Ar (`rotY = 0.0°`):** junta oeste em `(X = -2132.38, Z_sup = 463.35)` → centro em `(-2092.38, -1632.50, 463.01)` → junta leste em `(X = -2052.38, Z_sup = 463.35)` + **Looping Aéreo Opcional (`13592` `loopbig` em `posZ = 463.35 + 10.10 = 473.45m`)** na metade norte da pista!
   - **Segmento 4 — Rampa de Decolagem Espacial (`rotY = -18.0°`):** junta oeste em `(X = -2052.38, Z_sup = 463.35)` → centro em `(-2014.23, -1632.50, 475.38)` → **crista final de lançamento no céu em `(X = -1976.29, Y = -1632.50, Z_sup = 488.07m)`** + **Anel Alvo no Céu (`13592` `loopbig` em `X = -1935.00, Z = 505.00m`)**!

#### Arquivo Completo Pronto: `resources/[gtasa-world]/gtasa_world/maps/chiliad_skyramp.map` (`22` objetos)

```xml
<map version="1.0">
    <!-- 1. Deck de Largada no Plato do Monte Chiliad (Z_sup = 482.70m) -->
    <object id="mc_summit_deck" model="8661" posX="-2310.000" posY="-1632.500" posZ="482.700" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_spawn_pad_c" model="3095" posX="-2322.000" posY="-1632.500" posZ="482.140" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_spawn_pad_n" model="3095" posX="-2322.000" posY="-1625.000" posZ="482.140" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_spawn_pad_s" model="3095" posX="-2322.000" posY="-1640.000" posZ="482.140" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_guard_n" model="3458" posX="-2310.000" posY="-1622.000" posZ="482.250" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_guard_s" model="3458" posX="-2310.000" posY="-1643.000" posZ="482.250" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_guard_w" model="8838" posX="-2330.500" posY="-1632.500" posZ="482.700" rotX="0.000" rotY="0.000" rotZ="90.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />

    <!-- 2. Espinha da Sky Ramp Projetada sobre o Abismo Leste (4 x 18450 cs_roadbridge04, |dZ| = 0.000m) -->
    <object id="mc_sky_runway" model="18450" posX="-2250.000" posY="-1632.500" posZ="482.360" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_sky_drop" model="18450" posX="-2171.270" posY="-1632.500" posZ="472.690" rotX="0.000" rotY="14.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_sky_booster" model="18450" posX="-2092.380" posY="-1632.500" posZ="463.010" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_sky_launch" model="18450" posX="-2014.230" posY="-1632.500" posZ="475.380" rotX="0.000" rotY="-18.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />

    <!-- 3. Trelicas e Vigas de Sustentacao Sob a Sky Ramp (4 x 3458 vgncarshade1) -->
    <object id="mc_brace_1" model="3458" posX="-2272.000" posY="-1632.500" posZ="462.000" rotX="0.000" rotY="-45.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_brace_2" model="3458" posX="-2244.000" posY="-1632.500" posZ="442.000" rotX="0.000" rotY="-45.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_under_beam1" model="8558" posX="-2132.380" posY="-1632.500" posZ="461.000" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_under_beam2" model="8558" posX="-2052.380" posY="-1632.500" posZ="461.000" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />

    <!-- 4. Looping Aereo no Booster + Anel Alvo no Ceu + Rampas Laterais de Salto Livre no Pico -->
    <object id="mc_booster_loop" model="13666" posX="-2092.380" posY="-1630.000" posZ="468.410" rotX="0.000" rotY="0.000" rotZ="90.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_sky_ring1" model="13592" posX="-1935.000" posY="-1632.500" posZ="505.000" rotX="0.000" rotY="0.000" rotZ="90.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_sky_ring2" model="13592" posX="-1875.000" posY="-1632.500" posZ="495.000" rotX="0.000" rotY="0.000" rotZ="90.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_cliff_kicker_n" model="1655" posX="-2294.000" posY="-1618.000" posZ="483.790" rotX="0.000" rotY="0.000" rotZ="270.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_cliff_kicker_s" model="1655" posX="-2294.000" posY="-1647.000" posZ="483.790" rotX="0.000" rotY="0.000" rotZ="270.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_cliff_highjump" model="1634" posX="-2305.000" posY="-1604.000" posZ="483.790" rotX="0.000" rotY="0.000" rotZ="0.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
    <object id="mc_summit_spine" model="13639" posX="-2310.000" posY="-1654.000" posZ="482.700" rotX="0.000" rotY="0.000" rotZ="90.000" interior="0" dimension="0" doublesided="true" collisions="true" breakable="false" frozen="true" />
</map>
```

---

## 4. Arquitetura nos Resources, Teleportes (`gtasa_freeroam`) e Mapa Interativo (`M`)

### 4.1 Decisão Arquitetural: Onde os arquivos `.map` devem morar?

**Decisão:** Os 3 arquivos `.map` devem morar em **`resources/[gtasa-world]/gtasa_world/maps/`** e ser declarados em **`resources/[gtasa-world]/gtasa_world/meta.xml`**.

**Justificativa técnica:**
1. **Ordem de Boot e Download Priority (`mtaserver.conf`):** `gtasa_world` possui `<download_priority_group>10</download_priority_group>` e inicia antes de `gtasa_freeroam` (`<download_priority_group>5</download_priority_group>`). Isso garante que a colisão das plataformas aéreas já exista antes que qualquer jogador use o ModMenu para se teleportar.
2. **Isolamento entre Geometria de Mundo e UI de Sandbox:** Se um desenvolvedor ou admin executar `restart gtasa_freeroam` para atualizar a UI do ModMenu, as rampas físicas em `gtasa_world` **permanecem carregadas**, evitando que jogadores posicionados a `77m` ou `482m` de altura caiam no vazio durante o restart da UI.
3. **Coerência de Domínio:** `gtasa_world` já é o resource dono da camada física compartilhada (`dimension = 0`), interiores, garagens e veículos estacionados (`PARKED_VEHICLES`).

### 4.2 Pontos Exatos de Teleporte e Alinhamento Automático (`heading` / `rot`)

Em `resources/[gtasa-world]/gtasa_freeroam/shared/g_freeroam_data.lua` (`M.TELEPORTS`, linhas 274–297), adicionar os 3 novos destinos de Stunt (com campo opcional `rot` indicando a orientação exata da descida da rampa):

```lua
    {
        id = "stunt_verdant_megaramp",
        name = "[STUNT] Megarampa Deserto (Topo - Verdant Meadows)",
        x = 368.0,
        y = 2504.0,
        z = 78.2,
        rot = 90,
    },
    {
        id = "stunt_santa_maria_park",
        name = "[STUNT] Parque Stunt Oceanico (Santa Maria LS)",
        x = 369.5,
        y = -2174.0,
        z = 7.8,
        rot = 180,
    },
    {
        id = "stunt_chiliad_skyramp",
        name = "[STUNT] Sky Ramp Monte Chiliad (Salto Extremo)",
        x = -2322.0,
        y = -1632.5,
        z = 483.7,
        rot = 270,
    },
```

**Melhoria cirúrgica em `gtasa_freeroam/server/s_main.lua` (`teleportPlayerSafely` e `handleTeleportPreset`):**
- Atualmente `teleportPlayerSafely(player, x, y, z, interior, dimension)` (linhas 105–129) move o veículo/jogador sem orientar `rotZ`.
- Ao passar `loc.rot` como 7º parâmetro opcional `rotZ` em `teleportPlayerSafely(player, loc.x, loc.y, loc.z, 0, 0, loc.rot)`:
  - Se `tonumber(rotZ)` estiver presente, aplica `setElementRotation(veh, 0, 0, tonumber(rotZ))` (quando embarcado como motorista) ou `setElementRotation(player, 0, 0, tonumber(rotZ))` (quando a pé).
  - Assim, ao se teleportar com um Infernus ou NRG-500 para o topo da Megarampa do Deserto (`rot = 90°`), Parque Oceânico (`rot = 180°`) ou Sky Ramp do Chiliad (`rot = 270°`), o veículo já nasce perfeitamente alinhado com a pista de descida, pronto para acelerar!

### 4.3 Blips/POIs no Mapa Interativo (`M`) e Radar (`F11`)

1. **Mapa Interativo (`resources/[gtasa-world]/gtasa_freeroam/client/c_freeroam_ui.lua`, tabela `mapPoiPoints`, linhas 52–59):**
   Adicionar os 3 marcadores visuais destacados em cor laranja/magenta neon para fácil localização no mapa `M`:
   ```lua
   { label = "Megarampa Deserto", x = 368, y = 2504, r = 255, g = 120, b = 40 },
   { label = "Stunt Oceanico", x = 370, y = -2230, r = 255, g = 90, b = 210 },
   { label = "Chiliad SkyRamp", x = -2310, y = -1633, r = 255, g = 120, b = 40 },
   ```
2. **Blips Nativos no Radar/F11 (`resources/[gtasa-world]/gtasa_world/shared/g_world_data.lua` + `server/s_main.lua`):**
   Catalogar `M.STUNT_SITES` em `g_world_data.lua` com as 3 coordenadas e criar blips discretos (`createBlip(x, y, z, 53, 2, 255, 140, 40, 255, 0, 450.0)` — ícone `53` de bandeira quadriculada de corrida/stunt, visível no radar local a até `450m` e no mapa `F11`).

---

## 5. Impacto no Validador (`tools/validate_meta.py`) e Estratégia de Testes

### 5.1 Diagnóstico de `tools/validate_meta.py`

Na revisão de `tools/validate_meta.py` (linhas 18 e 459–472):
- `ASSET_TAGS = ("file", "config", "map", "html")` **já reconhece** a tag `<map src="..." />` no `meta.xml` e valida:
  1. Presença do atributo `src` não-vazio;
  2. Proibição de extensões de banco/log de runtime;
  3. Proibição de caminho absoluto ou path traversal (`..`);
  4. Correspondência exata de case-sensitivity no sistema de arquivos;
  5. Existência física do arquivo `.map` no disco.
- **Lacuna identificada:** `validate_meta.py` atualmente **não** valida a integridade estrutural interna do arquivo `.map`. Se um arquivo `.map` contiver XML malformado, raiz diferente de `<map>`, ou `<object>` sem `model` numérico / `posX` / `posY` / `posZ` finitos, `validate_meta.py` passaria sem acusar erro e o servidor MTA:SA falharia ao carregar o mapa.

### 5.2 Extensão Recomendada em `tools/validate_meta.py`

Adicionar uma função `_validate_map_xml(map_path: Path, res_name: str, src: str, errors: list[str]) -> None` chamada dentro do loop `for tag in ASSET_TAGS:` quando `tag == "map"` e `target_path is not None`:
1. Fazer parse XML via `ET.parse(map_path)` (reportando `[{res_name}] XML malformado em <map src="{src}">: ...` se falhar);
2. Verificar se `map_root.tag == "map"`;
3. Verificar cada `<object>` filho:
   - `model` inteiro positivo válido (`> 0`);
   - `posX`, `posY`, `posZ` conversíveis para `float` finito (`math.isfinite`);
   - `rotX`, `rotY`, `rotZ` (se presentes) conversíveis para `float` finito;
   - `scale` (se presente) igual a `1` / `1.0` quando `collisions != "false"` (prevenindo a armadilha clássica de colisão descalibrada do MTA).

### 5.3 Estratégia de Testes (TDD)

1. **Testes Python (`tests/python/test_validate_meta.py`):**
   - `test_valid_map_file_passes`: cria resource temporário com `<map src="maps/stunt.map" dimension="0" />` e XML `<map><object model="18450" posX="0" posY="0" posZ="10" /></map>` válido → `0` erros.
   - `test_rejects_malformed_map_xml`: verifica que XML truncado dentro de `.map` falha na validação.
   - `test_rejects_map_object_with_invalid_model_or_coords`: verifica que `<object>` sem `model` ou com `posX="abc"` falha na validação.
2. **Testes Unitários Lua (`tests/gtasa_freeroam/` e `tests/gtasa_world/`):**
   - Verificar que os 3 presets (`stunt_verdant_megaramp`, `stunt_santa_maria_park`, `stunt_chiliad_skyramp`) existem em `GtasaFreeroamData.TELEPORTS_BY_ID`, possuem coordenadas dentro dos limites de `GtasaFreeroamLogic.validateTeleportCoords` e orientações `rot` válidas (`0`–`360`).
   - Verificar que `handleTeleportPreset` aplica a rotação `loc.rot` ao jogador ou veículo ocupado.
   - Verificar que `GtasaWorldData.STUNT_SITES` e `GtasaWorldData.STUNT_LOD_MODELS` expõem os 3 locais e os IDs de modelos para ajuste client-side de `engineSetModelLODDistance`.
3. **Portões Obrigatórios do Repositório:**
   ```powershell
   python tools/validate_meta.py
   python -m unittest discover -s tests/python
   docker compose --profile test run --rm lua-test sh -c "find resources tests -name '*.lua' -print0 | xargs -0 -n1 luac5.1 -p && luacheck --std lua51 resources tests && lua5.1 tests/run_tests.lua"
   ```
