# Guia de Keybindings — GTA:SA Open World Coop (MTA:SA 1.6.0)

Referência completa de atalhos de **Teclado / Mouse** e **Controle (Xbox / XInput)** para todos os menus, câmera, combate e mecânicas do servidor.

---

## 1. Mapa de Botões do Controle (Xbox / XInput → MTA:SA)

| Botão no Controle (Xbox) | Nome Interno MTA | Uso Principal no Servidor |
| --- | --- | --- |
| **A** | `joy1` | Confirmar opção nos menus / Marcar Waypoint GPS no Mapa / Saquear caixa no assalto |
| **B** | `joy2` | Fechar ModMenu / Mapa / Menu de Loja |
| **X** | `joy3` | Limpar Waypoint GPS (com o Mapa aberto) |
| **LB** | `joy5` | Toque curto (`< 400ms`) no carro = **Drive-By** · Com menu aberto = **Aba anterior** · Combos (`LB+RB`, `LB+Back`) |
| **RB** | `joy6` | Com menu aberto = **Próxima aba** · Combo `LB+RB` |
| **Back / View** | `joy7` | Combo `LB+Back` = **Abrir/Fechar Mapa + GPS** |
| **L3** (clique analógico esq.) | `joy9` | Combo `L3+R3` = **Abrir/Fechar ModMenu do Controle** |
| **R3** (clique analógico dir.) | `joy10` | Combo `L3+R3` = **Abrir/Fechar ModMenu do Controle** |
| **D-Pad Cima / Baixo** | `pov_up` / `pov_down` | Navegar itens nos menus (ModMenu, Lojas, Safehouse) e mover mira no Mapa |
| **D-Pad Esq. / Dir.** | `pov_left` / `pov_right` | Trocar arma no Drive-By e mover mira no Mapa |
| **Analógico Esquerdo** | `forwards/backwards/left/right` | Navegar no ModMenu do controle (a pé) e mover mira no Mapa (a pé; personagem fica travado para não sair andando) |
| **Analógico Direito** | `special_control_*` | Olhar em **1ª Pessoa** (`F3`) e mover mira no Mapa dentro de veículos |

---

## 2. Como Usar o ModMenu Sandbox no Controle (`LB + RB`)

O servidor possui uma **interface dedicada para controle** (sem precisar de mouse!), que também pode ser testada pelo teclado com `F2`:

1. **Abrir / Fechar:** pressione **`LB + RB`** ao mesmo tempo (alternativa: **`L3 + R3`**, ou `F2` no teclado).
2. **Trocar de Aba:** pressione **`LB`** (aba anterior) ou **`RB`** (próxima aba). São **7 abas**:
   - `1. Veiculos` — Spawnar carros/motos/aviões, reparar, desvirar, indestrutível, remover meus veículos.
   - `2. Oficina` — Cores RGB rápidas, rodas, Nitro `2x/5x/10x`, Hidráulica, Paintjobs `0–3`, Farol, Motor, Trancar, Limpar upgrades.
   - `3. Jogador & CJ` — Vida+Colete, Pacote de Armas, Jetpack, Skins rápidas, roupas do CJ.
   - `4. Stats` — 4 presets instantâneos (`CJ Bombado 200 HP`, `CJ Gordo`, `CJ Magro`, `Hitman / Max`).
   - `5. Teleporte` — Cidades, pontos clássicos e as **3 Arenas Stunt / Megarampas** (além de abrir o Mapa).
   - `6. Mundo & Policia` — Estrelas `0★–6★`, clima, horário, parâmetros ao vivo.
   - `7. Caos / Extras` — **Superman** (Decolar/Parar + toggle Duplo Pulo), **Câmera 1ª Pessoa (`F3`)**, **Física Knockback**, **Cones Policiais no Radar** (`police_radar_cones`), Godmode, Gravidade e Velocidade do Jogo.
3. **Navegar nos Itens:** use o **D-Pad (`Cima` / `Baixo`)** ou o **Analógico Esquerdo** (a pé, o CJ fica travado no lugar; no carro, o volante fica travado enquanto o menu está aberto para não bater no poste).
4. **Confirmar / Ativar:** pressione **`A`** (`joy1`).
5. **Fechar:** pressione **`B`** (`joy2`) ou **`LB + RB`** novamente.

> **Dica (Teclado/Mouse):** pressione **`F1`** (ou `/menu`) para o ModMenu completo com busca por texto nas **311 skins**, **20 stats individuais**, paleta RGB personalizada, placa customizada e lista completa de peças compatíveis.

---

## 3. Tabela Geral de Atalhos (Teclado / Mouse vs. Controle)

### Menus e Interface
| Ação | Teclado / Mouse | Controle (Xbox) | Comando de Chat |
| --- | --- | --- | --- |
| ModMenu Completo (Mouse) | `F1` | *(use o ModMenu Controle)* | `/menu` |
| ModMenu Dedicado Controle | `F2` | `LB + RB` ou `L3 + R3` | — |
| Navegar no ModMenu Controle | `Setas ↑ / ↓` | `D-Pad ↑ / ↓` ou Analógico Esq. | — |
| Trocar Aba no ModMenu Controle | `Setas ← / →` | `LB` / `RB` | — |
| Confirmar no ModMenu Controle | `Enter` | `A` (`joy1`) | — |
| Fechar ModMenu Controle | `Backspace` ou `F2` | `B` (`joy2`) ou `LB + RB` | — |
| Ajuda rápida no chat | — | — | `/ajuda` |
| Salvar progresso (na Safehouse) | — | — | `/salvar` |

### Mapa de Localização + Waypoint GPS
| Ação | Teclado / Mouse | Controle (Xbox) | Observação |
| --- | --- | --- | --- |
| Abrir / Fechar Mapa | `M` | `LB + Back` (`joy5 + joy7`) | Também `/mapa`. `F11` abre o radar nativo do MTA |
| Mover Mira / Escolher Ponto | **Mouse** (ou `Setas` a pé) | **D-Pad** / Analógico Esq. (a pé) / Analógico Dir. (no carro) | No carro você continua dirigindo normalmente! |
| Marcar Destino GPS (Bandeira) | **Clique Esquerdo** ou `Enter` | `A` (`joy1`) | Não teleporta; remove automaticamente ao chegar a `< 20m` |
| Limpar Waypoint GPS | **Clique Direito**, botão `Limpar GPS` ou `Delete` (a pé) | `X` (`joy3`) | — |
| Filtrar Categorias de POI | Clique nas 8 categorias da legenda | — | 53 POIs (Pay 'n' Spray, Ammu, Roupas, Fast-Food, Safehouses, Hospitais, Delegacias, Arenas Stunt) |
| Overlay Tático da Polícia | Automático (quando procurado `>= 1★`) | Automático (quando procurado `>= 1★`) | Espelha **blips policiais piscando** (até `250m` no radar nativo), círculo pulsante da **Zona de Busca** (`SEARCH`) e **cones de visão `120°`** (toggle `Cones Policiais no Radar` em `Caos / Extras`) |
| Fechar Mapa | `M` ou `Backspace` | `B` (`joy2`) ou `LB + Back` | — |

### Câmera em Primeira Pessoa
| Ação | Teclado / Mouse | Controle (Xbox) | Observação |
| --- | --- | --- | --- |
| Ativar / Desativar 1ª Pessoa | `F3` | Menu `LB+RB` → `Caos / Extras` | Também `/fp`. Em carros, a câmera fica elevada/avançada sobre painel e capô (motos usam offset menor) |
| Olhar ao Redor | **Mouse** | **Analógico Direito** (`special_control_*`) | No carro, centraliza suavemente após `1.5s` acima de `12 km/h` |
| Mirar / Atirar em 1ª Pessoa | **Botão Dir. (Mirar)** + **Botão Esq. (Atirar)** | **LT (Mirar)** + **RT (Atirar)** | Permanece em 1ª pessoa com zoom suave (`72° → 54°`), personagem alinhado ao yaw da câmera e reticle projetado no ponto real de impacto (fallback central); só usa câmera nativa em Sniper/RPG/Câmera e Drive-By (modo 0) |
| Distorção de Velocidade no Carro | Automática | Automática | FOV dinâmico (`78° → 100°`) + Motion Blur proporcional à velocidade |

### Drive-By (Atirar de Dentro do Veículo — Motorista e Passageiros)
| Ação | Teclado / Mouse | Controle (Xbox) | Observação |
| --- | --- | --- | --- |
| Ativar / Desativar Drive-By | `X` (tecla do teclado) ou `Botão Direito` | **Toque curto em `LB`** (`joy5`, `< 400ms`) | *Atenção:* não confundir a tecla `X` do teclado com o botão `X` (`joy3`) do controle |
| Atirar no Drive-By | `Botão Esquerdo` | `RT` / `A` (controle nativo `vehicle_fire`) | Funciona também em **1ª Pessoa (`F3`)**! |
| Trocar Arma no Drive-By | `Q` / `E` ou **Scroll do Mouse** | **D-Pad `←` / `→`** (`pov_left` / `pov_right`) | A rádio fica travada durante o Drive-By para o scroll não mudar de estação |

### Modo Voar "Superman" (Exterior, a pé)
| Ação | Teclado / Mouse | Controle (Xbox) | Observação |
| --- | --- | --- | --- |
| Decolar / Parar Voo | `/superman` ou botão no `F1` (`Caos / Extras`) | Menu `LB+RB` → `Caos / Extras` | Não altera gravidade do servidor (NPCs/amigos não flutuam!) |
| Duplo-Pulo no Ar (opcional) | `Pulo` no ar em queda (`> 350ms`) | `Pulo` no ar em queda (`> 350ms`) | **Desligado por padrão**; ative no menu (`Caos / Extras`) |
| Voar / Direcionar | `W / A / S / D` + Mouse | Analógico Esq. + Câmera | — |
| Subir / Descer na Vertical | Controle `jump` (sobe) / `crouch` (desce) | Botão de Pulo / Agachar | — |
| Acelerar / Voo Lento | `Sprint` (rápido) / `Walk` (lento) | Sprint / Walk | Pouso suave automático perto do chão (`< 3.2m`) |

### Lojas, Guarda-Roupa (Safehouse) e Assaltos
| Ação | Teclado / Mouse | Controle (Xbox) | Observação |
| --- | --- | --- | --- |
| Navegar no Menu da Loja / Safehouse | `Setas ↑ / ↓` | `D-Pad ↑ / ↓` | Menu fecha sozinho ao sair do balcão/interior (`> 6m`) |
| Comprar / Equipar Item | `Enter` | `A` (`joy1`) | `enter_exit` fica travado enquanto o menu está aberto |
| Fechar Menu da Loja | `Backspace` | `B` (`joy2`) | — |
| Iniciar Assalto | Mirar / atirar no atendente com arma de fogo | Mirar / atirar no atendente | Restaurantes (`2★`) ou Ammu-Nation (`3★`, atendente revida!) |
| Saquear Caixa Registradora (Ammu-Nation) | `E` (perto do balcão) | `A` (`joy1`, perto do balcão) | Após neutralizar o atendente (janela de `20s`) |
