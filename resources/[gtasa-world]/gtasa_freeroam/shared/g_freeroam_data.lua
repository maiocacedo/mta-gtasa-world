-- luacheck: globals GtasaFreeroamData
-- Shared catalogs and constants for gtasa_freeroam Sandbox ModMenu (Lua 5.1.5)
GtasaFreeroamData = GtasaFreeroamData or {}
local M = GtasaFreeroamData

M.MAX_VEHICLES_PER_PLAYER = 3
M.RATE_LIMIT_MS = 250
M.MIN_VEHICLE_MODEL = 400
M.MAX_VEHICLE_MODEL = 611
M.MIN_GRAVITY = 0.001
M.MAX_GRAVITY = 0.05
M.DEFAULT_GRAVITY = 0.008
M.MIN_GAME_SPEED = 0.25
M.MAX_GAME_SPEED = 3.0
M.DEFAULT_GAME_SPEED = 1.0
M.MAX_MONEY_GRANT = 1000000

-- Invalid GTA:SA / MTA 1.6 skin IDs (only 74 and 208 are invalid in 0..312)
M.INVALID_SKINS = {
    [74] = true,
    [208] = true,
}

M.SKIN_CATEGORIES = {
    "Todas",
    "Historia e Especiais",
    "Gangues",
    "Policia e Emergencia",
    "Servicos e Trabalhos",
    "Civis Masculinos",
    "Civis Femininos",
    "Curiosos e Variados",
}

M.VEHICLE_CATEGORIES = {
    "Todos",
    "Esportivos",
    "Muscle",
    "Sedans e SUVs",
    "Motos e Bikes",
    "Off-Road e Caminhoes",
    "Helicopteros",
    "Avioes",
    "Barcos",
    "Emergencia e Militar",
}

M.VEHICLES = {
    -- Esportivos
    { id = 411, name = "Infernus", cat = "Esportivos" },
    { id = 415, name = "Cheetah", cat = "Esportivos" },
    { id = 429, name = "Banshee", cat = "Esportivos" },
    { id = 451, name = "Turismo", cat = "Esportivos" },
    { id = 477, name = "ZR-350", cat = "Esportivos" },
    { id = 480, name = "Comet", cat = "Esportivos" },
    { id = 506, name = "Super GT", cat = "Esportivos" },
    { id = 541, name = "Bullet", cat = "Esportivos" },
    { id = 558, name = "Uranus", cat = "Esportivos" },
    { id = 559, name = "Jester", cat = "Esportivos" },
    { id = 560, name = "Sultan", cat = "Esportivos" },
    { id = 562, name = "Elegy", cat = "Esportivos" },
    { id = 565, name = "Flash", cat = "Esportivos" },
    { id = 587, name = "Euros", cat = "Esportivos" },
    { id = 602, name = "Alpha", cat = "Esportivos" },
    { id = 603, name = "Phoenix", cat = "Esportivos" },
    -- Muscle
    { id = 402, name = "Buffalo", cat = "Muscle" },
    { id = 412, name = "Voodoo", cat = "Muscle" },
    { id = 475, name = "Sabre", cat = "Muscle" },
    { id = 534, name = "Remington", cat = "Muscle" },
    { id = 535, name = "Slamvan", cat = "Muscle" },
    { id = 536, name = "Blade", cat = "Muscle" },
    { id = 567, name = "Savanna", cat = "Muscle" },
    { id = 575, name = "Broadway", cat = "Muscle" },
    { id = 576, name = "Tornado", cat = "Muscle" },
    { id = 439, name = "Stallion", cat = "Muscle" },
    -- Sedans e SUVs
    { id = 400, name = "Landstalker", cat = "Sedans e SUVs" },
    { id = 405, name = "Sentinel", cat = "Sedans e SUVs" },
    { id = 409, name = "Stretch (Limousine)", cat = "Sedans e SUVs" },
    { id = 420, name = "Taxi", cat = "Sedans e SUVs" },
    { id = 426, name = "Premier", cat = "Sedans e SUVs" },
    { id = 445, name = "Admiral", cat = "Sedans e SUVs" },
    { id = 492, name = "Greenwood", cat = "Sedans e SUVs" },
    { id = 507, name = "Elegant", cat = "Sedans e SUVs" },
    { id = 540, name = "Vincent", cat = "Sedans e SUVs" },
    { id = 561, name = "Stratum", cat = "Sedans e SUVs" },
    { id = 579, name = "Huntley", cat = "Sedans e SUVs" },
    { id = 580, name = "Stafford", cat = "Sedans e SUVs" },
    -- Motos e Bikes
    { id = 522, name = "NRG-500", cat = "Motos e Bikes" },
    { id = 461, name = "PCJ-600", cat = "Motos e Bikes" },
    { id = 468, name = "Sanchez", cat = "Motos e Bikes" },
    { id = 463, name = "Freeway", cat = "Motos e Bikes" },
    { id = 521, name = "FCR-900", cat = "Motos e Bikes" },
    { id = 581, name = "BF-400", cat = "Motos e Bikes" },
    { id = 462, name = "Faggio", cat = "Motos e Bikes" },
    { id = 471, name = "Quadbike", cat = "Motos e Bikes" },
    { id = 481, name = "BMX", cat = "Motos e Bikes" },
    { id = 510, name = "Mountain Bike", cat = "Motos e Bikes" },
    -- Off-Road e Caminhoes
    { id = 444, name = "Monster", cat = "Off-Road e Caminhoes" },
    { id = 556, name = "Monster A", cat = "Off-Road e Caminhoes" },
    { id = 495, name = "Sandking", cat = "Off-Road e Caminhoes" },
    { id = 489, name = "Rancher", cat = "Off-Road e Caminhoes" },
    { id = 500, name = "Mesa", cat = "Off-Road e Caminhoes" },
    { id = 424, name = "BF Injection", cat = "Off-Road e Caminhoes" },
    { id = 568, name = "Bandito", cat = "Off-Road e Caminhoes" },
    { id = 406, name = "Dumper", cat = "Off-Road e Caminhoes" },
    { id = 403, name = "Linerunner", cat = "Off-Road e Caminhoes" },
    { id = 515, name = "Roadtrain", cat = "Off-Road e Caminhoes" },
    { id = 431, name = "Bus", cat = "Off-Road e Caminhoes" },
    { id = 571, name = "Kart", cat = "Off-Road e Caminhoes" },
    { id = 539, name = "Vortex (Hovercraft)", cat = "Off-Road e Caminhoes" },
    -- Helicopteros
    { id = 487, name = "Maverick", cat = "Helicopteros" },
    { id = 497, name = "Police Maverick", cat = "Helicopteros" },
    { id = 425, name = "Hunter", cat = "Helicopteros" },
    { id = 447, name = "Seasparrow", cat = "Helicopteros" },
    { id = 469, name = "Sparrow", cat = "Helicopteros" },
    { id = 548, name = "Cargobob", cat = "Helicopteros" },
    { id = 417, name = "Leviathan", cat = "Helicopteros" },
    -- Avioes
    { id = 520, name = "Hydra", cat = "Avioes" },
    { id = 519, name = "Shamal", cat = "Avioes" },
    { id = 513, name = "Stuntplane", cat = "Avioes" },
    { id = 476, name = "Rustler", cat = "Avioes" },
    { id = 593, name = "Dodo", cat = "Avioes" },
    { id = 511, name = "Beagle", cat = "Avioes" },
    { id = 577, name = "AT-400", cat = "Avioes" },
    { id = 592, name = "Andromada", cat = "Avioes" },
    -- Barcos
    { id = 452, name = "Speeder", cat = "Barcos" },
    { id = 446, name = "Squalo", cat = "Barcos" },
    { id = 493, name = "Jetmax", cat = "Barcos" },
    { id = 473, name = "Dinghy", cat = "Barcos" },
    { id = 430, name = "Predator (Policia)", cat = "Barcos" },
    -- Emergencia e Militar
    { id = 596, name = "Police LS (LSPD)", cat = "Emergencia e Militar" },
    { id = 597, name = "Police SF (SFPD)", cat = "Emergencia e Militar" },
    { id = 598, name = "Police LV (LVPD)", cat = "Emergencia e Militar" },
    { id = 599, name = "Police Ranger", cat = "Emergencia e Militar" },
    { id = 523, name = "HPV1000 (Moto Policia)", cat = "Emergencia e Militar" },
    { id = 427, name = "Enforcer (SWAT)", cat = "Emergencia e Militar" },
    { id = 601, name = "S.W.A.T. Tank", cat = "Emergencia e Militar" },
    { id = 490, name = "FBI Rancher", cat = "Emergencia e Militar" },
    { id = 470, name = "Patriot (Exercito)", cat = "Emergencia e Militar" },
    { id = 433, name = "Barracks (Exercito)", cat = "Emergencia e Militar" },
    { id = 432, name = "Rhino (Tanque)", cat = "Emergencia e Militar" },
    { id = 416, name = "Ambulance", cat = "Emergencia e Militar" },
    { id = 407, name = "Firetruck", cat = "Emergencia e Militar" },
}

M.SKINS = {
    { id = 0, name = "CJ (Carl Johnson - Roupas Custom)", cat = "Historia e Especiais" },
    { id = 1, name = "The Truth", cat = "Historia e Especiais" },
    { id = 2, name = "Maccer", cat = "Historia e Especiais" },
    { id = 3, name = "Deputy Officer", cat = "Policia e Emergencia" },
    { id = 4, name = "Sheriff", cat = "Policia e Emergencia" },
    { id = 5, name = "Big Bear(Large)", cat = "Historia e Especiais" },
    { id = 6, name = "White Croupier", cat = "Servicos e Trabalhos" },
    { id = 7, name = "Casual Jeanjacket", cat = "Civis Masculinos" },
    { id = 8, name = "Cab Driver", cat = "Servicos e Trabalhos" },
    { id = 9, name = "Business Lady", cat = "Civis Femininos" },
    { id = 10, name = "Old Fat Lady", cat = "Civis Femininos" },
    { id = 11, name = "Card Dealer 1", cat = "Servicos e Trabalhos" },
    { id = 12, name = "Classy Gold Hooker", cat = "Civis Femininos" },
    { id = 13, name = "Homegirl", cat = "Gangues" },
    { id = 14, name = "Floral Shirt", cat = "Civis Masculinos" },
    { id = 15, name = "Plaid Baldy", cat = "Civis Masculinos" },
    { id = 16, name = "Earmuff Worker", cat = "Servicos e Trabalhos" },
    { id = 17, name = "Black suit", cat = "Civis Masculinos" },
    { id = 18, name = "Black Beachguy", cat = "Civis Masculinos" },
    { id = 19, name = "Beach Gangsta", cat = "Gangues" },
    { id = 20, name = "Fresh Prince", cat = "Civis Masculinos" },
    { id = 21, name = "Striped Gangsta", cat = "Gangues" },
    { id = 22, name = "Orange Sportsman", cat = "Gangues" },
    { id = 23, name = "Skater Kid", cat = "Civis Masculinos" },
    { id = 24, name = "LS Coach", cat = "Servicos e Trabalhos" },
    { id = 25, name = "Varsity jacket", cat = "Civis Masculinos" },
    { id = 26, name = "Hiker", cat = "Civis Masculinos" },
    { id = 27, name = "Construction 1", cat = "Servicos e Trabalhos" },
    { id = 28, name = "Black Dealer", cat = "Gangues" },
    { id = 29, name = "White Dealer", cat = "Gangues" },
    { id = 30, name = "Religious Essey", cat = "Gangues" },
    { id = 31, name = "Fat Cowgirl", cat = "Civis Femininos" },
    { id = 32, name = "Eyepatch", cat = "Civis Masculinos" },
    { id = 33, name = "Bounty Hunter", cat = "Civis Masculinos" },
    { id = 34, name = "Marlboro Man", cat = "Civis Masculinos" },
    { id = 35, name = "Fisherman", cat = "Civis Masculinos" },
    { id = 36, name = "Mailman", cat = "Servicos e Trabalhos" },
    { id = 37, name = "Baseball Dad", cat = "Civis Masculinos" },
    { id = 38, name = "Old Golf Lady", cat = "Civis Femininos" },
    { id = 39, name = "Old Maid", cat = "Civis Femininos" },
    { id = 40, name = "Classy Dark Hooker", cat = "Civis Femininos" },
    { id = 41, name = "Tracksuit Girl", cat = "Civis Femininos" },
    { id = 42, name = "Suzie", cat = "Historia e Especiais" },
    { id = 43, name = "Porn Producer", cat = "Civis Masculinos" },
    { id = 44, name = "Tatooed Plaid", cat = "Civis Masculinos" },
    { id = 45, name = "Beach Mustache", cat = "Civis Masculinos" },
    { id = 46, name = "Dark Romeo", cat = "Civis Masculinos" },
    { id = 47, name = "Top Button Essey", cat = "Gangues" },
    { id = 48, name = "Hippy Maley", cat = "Gangues" },
    { id = 49, name = "Ninja Sensei", cat = "Curiosos e Variados" },
    { id = 50, name = "Mechanic", cat = "Servicos e Trabalhos" },
    { id = 51, name = "Black Bicyclist", cat = "Civis Masculinos" },
    { id = 52, name = "White Bicyclist", cat = "Civis Masculinos" },
    { id = 53, name = "Golf Lady", cat = "Civis Femininos" },
    { id = 54, name = "Hispanic Woman", cat = "Civis Femininos" },
    { id = 55, name = "Rich Bitch", cat = "Civis Femininos" },
    { id = 56, name = "Legwarmers 1", cat = "Civis Femininos" },
    { id = 57, name = "Chinese Businessman", cat = "Civis Masculinos" },
    { id = 58, name = "Chinese Plaid", cat = "Civis Masculinos" },
    { id = 59, name = "Chinese Romeo", cat = "Civis Masculinos" },
    { id = 60, name = "Chinese Casual", cat = "Civis Masculinos" },
    { id = 61, name = "Pilot", cat = "Servicos e Trabalhos" },
    { id = 62, name = "Pajama Man 1", cat = "Civis Masculinos" },
    { id = 63, name = "Trashy Hooker", cat = "Civis Femininos" },
    { id = 64, name = "Transvestite", cat = "Civis Femininos" },
    { id = 65, name = "Air Traffic Controller (1)", cat = "Servicos e Trabalhos" },
    { id = 66, name = "Varsity Bandits", cat = "Civis Masculinos" },
    { id = 67, name = "Red Bandana", cat = "Gangues" },
    { id = 68, name = "Priest", cat = "Servicos e Trabalhos" },
    { id = 69, name = "Denim Girl", cat = "Civis Femininos" },
    { id = 70, name = "Scientist", cat = "Servicos e Trabalhos" },
    { id = 71, name = "Security Guard", cat = "Policia e Emergencia" },
    { id = 72, name = "Bearded Hippie", cat = "Civis Masculinos" },
    { id = 73, name = "Flag Bandana", cat = "Policia e Emergencia" },
    { id = 75, name = "Skanky Hooker", cat = "Civis Femininos" },
    { id = 76, name = "Businesswoman 1", cat = "Civis Femininos" },
    { id = 77, name = "Bag Lady", cat = "Curiosos e Variados" },
    { id = 78, name = "Homeless Scarf", cat = "Curiosos e Variados" },
    { id = 79, name = "Fat Homeless", cat = "Curiosos e Variados" },
    { id = 80, name = "Red Boxer", cat = "Curiosos e Variados" },
    { id = 81, name = "Blue Boxer", cat = "Curiosos e Variados" },
    { id = 82, name = "Fatty Elvis", cat = "Servicos e Trabalhos" },
    { id = 83, name = "Whitesuit Elvis", cat = "Servicos e Trabalhos" },
    { id = 84, name = "Bluesuit Elvis", cat = "Servicos e Trabalhos" },
    { id = 85, name = "Furcoat Hooker", cat = "Civis Femininos" },
    { id = 86, name = "Tracksuit Girl (Pink)", cat = "Historia e Especiais" },
    { id = 87, name = "Firecrotch", cat = "Civis Femininos" },
    { id = 88, name = "Casual Old Lady", cat = "Civis Femininos" },
    { id = 89, name = "Cleaning Lady", cat = "Civis Femininos" },
    { id = 90, name = "Barely Covered", cat = "Civis Femininos" },
    { id = 91, name = "Sharon Stone", cat = "Civis Femininos" },
    { id = 92, name = "Rollergirl", cat = "Civis Femininos" },
    { id = 93, name = "Hoop Earrings 1", cat = "Civis Femininos" },
    { id = 94, name = "Andy Capp", cat = "Civis Masculinos" },
    { id = 95, name = "Poor Old Man", cat = "Curiosos e Variados" },
    { id = 96, name = "Soccer Player", cat = "Civis Masculinos" },
    { id = 97, name = "Baywatch Dude", cat = "Civis Masculinos" },
    { id = 98, name = "Worker Male", cat = "Civis Masculinos" },
    { id = 99, name = "Rollerguy", cat = "Civis Masculinos" },
    { id = 100, name = "Biker Blackshirt", cat = "Gangues" },
    { id = 101, name = "Jacket Hippie", cat = "Civis Masculinos" },
    { id = 102, name = "Baller Shirt", cat = "Gangues" },
    { id = 103, name = "Baller Jacket", cat = "Gangues" },
    { id = 104, name = "Baller Sweater", cat = "Gangues" },
    { id = 105, name = "Grove Sweater", cat = "Gangues" },
    { id = 106, name = "Grove Topbutton", cat = "Gangues" },
    { id = 107, name = "Grove Jersey", cat = "Gangues" },
    { id = 108, name = "Vagos Topless", cat = "Gangues" },
    { id = 109, name = "Vagos Pants", cat = "Gangues" },
    { id = 110, name = "Vagos Shorts", cat = "Gangues" },
    { id = 111, name = "Russian Muscle", cat = "Gangues" },
    { id = 112, name = "Russian Hitman", cat = "Gangues" },
    { id = 113, name = "Russian Boss", cat = "Gangues" },
    { id = 114, name = "Aztecas Stripes", cat = "Gangues" },
    { id = 115, name = "Aztecas Jacket", cat = "Gangues" },
    { id = 116, name = "Aztecas Shorts", cat = "Gangues" },
    { id = 117, name = "Triad 1", cat = "Gangues" },
    { id = 118, name = "Triad 2", cat = "Gangues" },
    { id = 119, name = "Triad 3", cat = "Gangues" },
    { id = 120, name = "Sindacco Suit", cat = "Gangues" },
    { id = 121, name = "Da Nang Army", cat = "Gangues" },
    { id = 122, name = "Da Nang Bandana", cat = "Gangues" },
    { id = 123, name = "Da Nang Shades", cat = "Gangues" },
    { id = 124, name = "Sindacco Muscle", cat = "Gangues" },
    { id = 125, name = "Mafia Enforcer", cat = "Gangues" },
    { id = 126, name = "Mafia Wiseguy", cat = "Gangues" },
    { id = 127, name = "Mafia Hitman", cat = "Gangues" },
    { id = 128, name = "Native Rancher", cat = "Servicos e Trabalhos" },
    { id = 129, name = "Native Librarian", cat = "Civis Femininos" },
    { id = 130, name = "Native Ugly", cat = "Civis Femininos" },
    { id = 131, name = "Native Sexy", cat = "Civis Femininos" },
    { id = 132, name = "Native Geezer", cat = "Civis Masculinos" },
    { id = 133, name = "Furys Trucker", cat = "Servicos e Trabalhos" },
    { id = 134, name = "Homeless Smoker", cat = "Curiosos e Variados" },
    { id = 135, name = "Skullcap Hobo", cat = "Curiosos e Variados" },
    { id = 136, name = "Old Rasta", cat = "Curiosos e Variados" },
    { id = 137, name = "Boxhead", cat = "Curiosos e Variados" },
    { id = 138, name = "Bikini Tattoo", cat = "Civis Femininos" },
    { id = 139, name = "Yellow Bikini", cat = "Civis Femininos" },
    { id = 140, name = "Buxom Bikini", cat = "Civis Femininos" },
    { id = 141, name = "Cute Librarian", cat = "Civis Femininos" },
    { id = 142, name = "African 1", cat = "Civis Masculinos" },
    { id = 143, name = "Sam Jackson", cat = "Civis Masculinos" },
    { id = 144, name = "Drug Worker 1", cat = "Servicos e Trabalhos" },
    { id = 145, name = "Drug Worker 2", cat = "Servicos e Trabalhos" },
    { id = 146, name = "Drug Worker 3", cat = "Servicos e Trabalhos" },
    { id = 147, name = "Sigmund Freud", cat = "Civis Masculinos" },
    { id = 148, name = "Businesswoman 2", cat = "Civis Femininos" },
    { id = 149, name = "Businesswoman 2 b", cat = "Civis Femininos" },
    { id = 150, name = "Businesswoman 3", cat = "Civis Femininos" },
    { id = 151, name = "Melanie", cat = "Civis Femininos" },
    { id = 152, name = "Schoolgirl 1", cat = "Civis Femininos" },
    { id = 153, name = "Foreman", cat = "Servicos e Trabalhos" },
    { id = 154, name = "Beach Blonde", cat = "Civis Masculinos" },
    { id = 155, name = "Pizza Guy", cat = "Servicos e Trabalhos" },
    { id = 156, name = "Old Reece", cat = "Servicos e Trabalhos" },
    { id = 157, name = "Farmer Girl", cat = "Civis Femininos" },
    { id = 158, name = "Farmer", cat = "Civis Masculinos" },
    { id = 159, name = "Farmer Redneck", cat = "Civis Masculinos" },
    { id = 160, name = "Bald Redneck", cat = "Civis Masculinos" },
    { id = 161, name = "Smoking Cowboy", cat = "Civis Masculinos" },
    { id = 162, name = "Inbred", cat = "Civis Masculinos" },
    { id = 163, name = "Casino Bouncer 1", cat = "Policia e Emergencia" },
    { id = 164, name = "Casino Bouncer 2", cat = "Policia e Emergencia" },
    { id = 165, name = "Agent Kay", cat = "Policia e Emergencia" },
    { id = 166, name = "Agent Jay", cat = "Policia e Emergencia" },
    { id = 167, name = "Chicken", cat = "Curiosos e Variados" },
    { id = 168, name = "Hotdog Vendor", cat = "Servicos e Trabalhos" },
    { id = 169, name = "Asian Escort", cat = "Civis Femininos" },
    { id = 170, name = "PubeStache Tshirt", cat = "Civis Masculinos" },
    { id = 171, name = "Card Dealer 2", cat = "Servicos e Trabalhos" },
    { id = 172, name = "Card Dealer 3", cat = "Servicos e Trabalhos" },
    { id = 173, name = "Rifa Hat", cat = "Gangues" },
    { id = 174, name = "Rifa Vest", cat = "Gangues" },
    { id = 175, name = "Rifa Suspenders", cat = "Gangues" },
    { id = 176, name = "Style Barber", cat = "Servicos e Trabalhos" },
    { id = 177, name = "Vanilla Ice Barber", cat = "Servicos e Trabalhos" },
    { id = 178, name = "Masked Stripper", cat = "Civis Femininos" },
    { id = 179, name = "War Vet", cat = "Policia e Emergencia" },
    { id = 180, name = "Bball Player", cat = "Civis Masculinos" },
    { id = 181, name = "Punk", cat = "Curiosos e Variados" },
    { id = 182, name = "Pajama Man 2", cat = "Civis Masculinos" },
    { id = 183, name = "Klingon", cat = "Curiosos e Variados" },
    { id = 184, name = "Neckbeard", cat = "Civis Masculinos" },
    { id = 185, name = "Nervous Guy", cat = "Civis Masculinos" },
    { id = 186, name = "Teacher", cat = "Servicos e Trabalhos" },
    { id = 187, name = "Japanese Businessman 1", cat = "Civis Masculinos" },
    { id = 188, name = "Green Shirt", cat = "Civis Masculinos" },
    { id = 189, name = "Valet", cat = "Servicos e Trabalhos" },
    { id = 190, name = "Barbara Schternvart", cat = "Historia e Especiais" },
    { id = 191, name = "Helena Wankstein", cat = "Historia e Especiais" },
    { id = 192, name = "Michelle Cannes", cat = "Historia e Especiais" },
    { id = 193, name = "Katie Zhan", cat = "Historia e Especiais" },
    { id = 194, name = "Millie Perkins", cat = "Historia e Especiais" },
    { id = 195, name = "Denise Robinson", cat = "Historia e Especiais" },
    { id = 196, name = "Aunt May", cat = "Civis Femininos" },
    { id = 197, name = "Smoking Maid", cat = "Civis Femininos" },
    { id = 198, name = "Ranch Cowgirl", cat = "Civis Femininos" },
    { id = 199, name = "Heidi", cat = "Civis Femininos" },
    { id = 200, name = "Hairy Redneck", cat = "Civis Masculinos" },
    { id = 201, name = "Trucker Girl", cat = "Servicos e Trabalhos" },
    { id = 202, name = "Beer Trucker", cat = "Servicos e Trabalhos" },
    { id = 203, name = "Ninja 1", cat = "Curiosos e Variados" },
    { id = 204, name = "Ninja 2", cat = "Curiosos e Variados" },
    { id = 205, name = "Burger Girl", cat = "Servicos e Trabalhos" },
    { id = 206, name = "Money Trucker", cat = "Servicos e Trabalhos" },
    { id = 207, name = "Grove Booty", cat = "Civis Femininos" },
    { id = 209, name = "Noodle Vendor", cat = "Servicos e Trabalhos" },
    { id = 210, name = "Sloppy Tourist", cat = "Civis Masculinos" },
    { id = 211, name = "Staff Girl", cat = "Servicos e Trabalhos" },
    { id = 212, name = "Tin Foil Hat", cat = "Curiosos e Variados" },
    { id = 213, name = "Hobo Elvis", cat = "Curiosos e Variados" },
    { id = 214, name = "Caligula Waitress", cat = "Servicos e Trabalhos" },
    { id = 215, name = "Explorer", cat = "Civis Masculinos" },
    { id = 216, name = "Turtleneck", cat = "Civis Femininos" },
    { id = 217, name = "Staff Guy", cat = "Curiosos e Variados" },
    { id = 218, name = "Old Woman", cat = "Civis Femininos" },
    { id = 219, name = "Lady In Red", cat = "Civis Femininos" },
    { id = 220, name = "African 2", cat = "Civis Masculinos" },
    { id = 221, name = "Beardo Casual", cat = "Civis Masculinos" },
    { id = 222, name = "Beardo Clubbing", cat = "Civis Masculinos" },
    { id = 223, name = "Greasy Nightclubber", cat = "Civis Masculinos" },
    { id = 224, name = "Elderly Asian 1", cat = "Civis Femininos" },
    { id = 225, name = "Elderly Asian 2", cat = "Civis Femininos" },
    { id = 226, name = "Legwarmers 2", cat = "Civis Femininos" },
    { id = 227, name = "Japanese Businessman 2", cat = "Civis Masculinos" },
    { id = 228, name = "Japanese Businessman 3", cat = "Civis Masculinos" },
    { id = 229, name = "Asian Tourist", cat = "Civis Masculinos" },
    { id = 230, name = "Hooded Hobo", cat = "Curiosos e Variados" },
    { id = 231, name = "Grannie", cat = "Civis Femininos" },
    { id = 232, name = "Grouchy lady", cat = "Civis Femininos" },
    { id = 233, name = "Hoop Earrings 2", cat = "Civis Femininos" },
    { id = 234, name = "Buzzcut", cat = "Civis Masculinos" },
    { id = 235, name = "Retired Tourist", cat = "Civis Masculinos" },
    { id = 236, name = "Happy Old Man", cat = "Civis Masculinos" },
    { id = 237, name = "Leopard Hooker", cat = "Civis Femininos" },
    { id = 238, name = "Amazon", cat = "Civis Femininos" },
    { id = 239, name = "Homeless Bob", cat = "Curiosos e Variados" },
    { id = 240, name = "Hugh Grant", cat = "Civis Masculinos" },
    { id = 241, name = "Afro Brother", cat = "Gangues" },
    { id = 242, name = "Dreadlock Brother", cat = "Gangues" },
    { id = 243, name = "Ghetto Booty", cat = "Gangues" },
    { id = 244, name = "Lace Stripper", cat = "Civis Femininos" },
    { id = 245, name = "Ghetto Ho", cat = "Civis Femininos" },
    { id = 246, name = "Cop Stripper", cat = "Policia e Emergencia" },
    { id = 247, name = "Biker Vest", cat = "Gangues" },
    { id = 248, name = "Biker Headband", cat = "Gangues" },
    { id = 249, name = "Pimp", cat = "Civis Masculinos" },
    { id = 250, name = "Green Tshirt", cat = "Civis Masculinos" },
    { id = 251, name = "Lifeguard", cat = "Servicos e Trabalhos" },
    { id = 252, name = "Naked Freak", cat = "Curiosos e Variados" },
    { id = 253, name = "Bus Driver", cat = "Servicos e Trabalhos" },
    { id = 254, name = "Biker Vest b", cat = "Gangues" },
    { id = 255, name = "Limo Driver", cat = "Servicos e Trabalhos" },
    { id = 256, name = "Schoolgirl 2", cat = "Civis Femininos" },
    { id = 257, name = "Bondage Girl", cat = "Civis Femininos" },
    { id = 258, name = "Joe Pesci", cat = "Civis Masculinos" },
    { id = 259, name = "Chris Penn", cat = "Civis Masculinos" },
    { id = 260, name = "Construction 2", cat = "Servicos e Trabalhos" },
    { id = 261, name = "Southerner", cat = "Civis Masculinos" },
    { id = 262, name = "Pajama Man 2 b", cat = "Civis Masculinos" },
    { id = 263, name = "Asian Hostess", cat = "Servicos e Trabalhos" },
    { id = 264, name = "Whoopee the Clown", cat = "Curiosos e Variados" },
    { id = 265, name = "Officer Tenpenny", cat = "Historia e Especiais" },
    { id = 266, name = "Officer Pulaski", cat = "Historia e Especiais" },
    { id = 267, name = "Officer Hernandez", cat = "Historia e Especiais" },
    { id = 268, name = "Dwaine", cat = "Historia e Especiais" },
    { id = 269, name = "Big Smoke", cat = "Historia e Especiais" },
    { id = 270, name = "Sweet", cat = "Historia e Especiais" },
    { id = 271, name = "Ryder", cat = "Historia e Especiais" },
    { id = 272, name = "Forelli Mobster", cat = "Historia e Especiais" },
    { id = 273, name = "Reporter", cat = "Servicos e Trabalhos" },
    { id = 274, name = "Paramedic 1", cat = "Policia e Emergencia" },
    { id = 275, name = "Paramedic 2", cat = "Policia e Emergencia" },
    { id = 276, name = "Paramedic 3", cat = "Policia e Emergencia" },
    { id = 277, name = "Fireman LS", cat = "Policia e Emergencia" },
    { id = 278, name = "Fireman LV", cat = "Policia e Emergencia" },
    { id = 279, name = "Fireman SF", cat = "Policia e Emergencia" },
    { id = 280, name = "Policial LSPD", cat = "Policia e Emergencia" },
    { id = 281, name = "Policial SFPD", cat = "Policia e Emergencia" },
    { id = 282, name = "Policial LVPD", cat = "Policia e Emergencia" },
    { id = 283, name = "Policial Sheriff", cat = "Policia e Emergencia" },
    { id = 284, name = "Policial Moto", cat = "Policia e Emergencia" },
    { id = 285, name = "SWAT", cat = "Policia e Emergencia" },
    { id = 286, name = "Agente FBI", cat = "Policia e Emergencia" },
    { id = 287, name = "Soldado Exercito", cat = "Policia e Emergencia" },
    { id = 288, name = "Desert Sheriff", cat = "Policia e Emergencia" },
    { id = 289, name = "Air Traffic Controller (2)", cat = "Servicos e Trabalhos" },
    { id = 290, name = "Ken Rosenberg", cat = "Historia e Especiais" },
    { id = 291, name = "Kent Paul", cat = "Historia e Especiais" },
    { id = 292, name = "Cesar Vialpando", cat = "Historia e Especiais" },
    { id = 293, name = "OG Loc", cat = "Historia e Especiais" },
    { id = 294, name = "Woozie (Wu Zi Mu)", cat = "Historia e Especiais" },
    { id = 295, name = "Mike Toreno", cat = "Historia e Especiais" },
    { id = 296, name = "Jizzy", cat = "Historia e Especiais" },
    { id = 297, name = "Madd Dogg", cat = "Historia e Especiais" },
    { id = 298, name = "Catalina", cat = "Historia e Especiais" },
    { id = 299, name = "Claude (GTA III)", cat = "Historia e Especiais" },
    { id = 300, name = "Ryder (Original)", cat = "Historia e Especiais" },
    { id = 301, name = "Ryder Robber", cat = "Historia e Especiais" },
    { id = 302, name = "Emmet", cat = "Historia e Especiais" },
    { id = 303, name = "Andre", cat = "Historia e Especiais" },
    { id = 304, name = "Kendl", cat = "Historia e Especiais" },
    { id = 305, name = "Jethro", cat = "Historia e Especiais" },
    { id = 306, name = "Zero", cat = "Historia e Especiais" },
    { id = 307, name = "T-bone Mendez", cat = "Historia e Especiais" },
    { id = 308, name = "Sindacco Guy", cat = "Historia e Especiais" },
    { id = 309, name = "Janitor", cat = "Historia e Especiais" },
    { id = 310, name = "Big Bear", cat = "Historia e Especiais" },
    { id = 311, name = "Big Smoke Vest", cat = "Historia e Especiais" },
    { id = 312, name = "Psycho", cat = "Historia e Especiais" },
}

M.SKINS_BY_ID = {}
for i = 1, #M.SKINS do
    M.SKINS_BY_ID[M.SKINS[i].id] = M.SKINS[i]
end

M.WEAPONS = {
    { id = 4, name = "Faca", ammo = 1 },
    { id = 5, name = "Taco de Baseball", ammo = 1 },
    { id = 8, name = "Katana", ammo = 1 },
    { id = 9, name = "Motosserra", ammo = 1 },
    { id = 22, name = "Pistola 9mm", ammo = 200 },
    { id = 23, name = "Pistola Silenciada", ammo = 200 },
    { id = 24, name = "Desert Eagle", ammo = 150 },
    { id = 25, name = "Shotgun", ammo = 100 },
    { id = 26, name = "Sawn-off Shotgun", ammo = 100 },
    { id = 27, name = "Combat Shotgun (SPAZ-12)", ammo = 120 },
    { id = 28, name = "Micro Uzi", ammo = 400 },
    { id = 29, name = "MP5", ammo = 400 },
    { id = 30, name = "AK-47", ammo = 400 },
    { id = 31, name = "M4", ammo = 500 },
    { id = 32, name = "Tec-9", ammo = 400 },
    { id = 33, name = "Country Rifle", ammo = 100 },
    { id = 34, name = "Sniper Rifle", ammo = 80 },
    { id = 35, name = "RPG (Lanca-Foguetes)", ammo = 30 },
    { id = 36, name = "HS Rocket (Teleguiado)", ammo = 30 },
    { id = 37, name = "Lanca-Chamas", ammo = 400 },
    { id = 38, name = "Minigun", ammo = 1000 },
    { id = 16, name = "Granadas", ammo = 30 },
    { id = 18, name = "Coquetel Molotov", ammo = 30 },
    { id = 39, name = "Satchel Charges (C4)", ammo = 30 },
    { id = 46, name = "Paraquedas", ammo = 1 },
}

M.WEAPONS_BY_ID = {}
for i = 1, #M.WEAPONS do
    M.WEAPONS_BY_ID[M.WEAPONS[i].id] = M.WEAPONS[i]
end

M.FULL_WEAPON_PACK = {
    { id = 8, ammo = 1 },
    { id = 24, ammo = 200 },
    { id = 27, ammo = 150 },
    { id = 29, ammo = 500 },
    { id = 31, ammo = 600 },
    { id = 34, ammo = 100 },
    { id = 35, ammo = 30 },
    { id = 16, ammo = 30 },
    { id = 46, ammo = 1 },
}

M.CJ_CLOTHES_ITEMS = {
    { id = "shirt_tank_white", name = "Camisa: Regata Branca", slot = 0, index = 0 },
    { id = "shirt_grove_green", name = "Camisa: Polo Verde Grove", slot = 0, index = 12 },
    { id = "shirt_hoodie_black", name = "Camisa: Moletom Preto", slot = 0, index = 23 },
    { id = "shirt_leather_jacket", name = "Camisa: Jaqueta de Couro", slot = 0, index = 31 },
    { id = "shirt_tuxedo", name = "Camisa: Terno Preto Luxo", slot = 0, index = 45 },
    { id = "shirt_remove", name = "Camisa: Remover (Sem Camisa)", slot = 0, remove = true },
    { id = "hair_cesar", name = "Cabelo: Corte Cesar", slot = 1, index = 0 },
    { id = "hair_afro", name = "Cabelo: Black Power / Afro", slot = 1, index = 3 },
    { id = "hair_cornrow", name = "Cabelo: Trancas Cornrow", slot = 1, index = 6 },
    { id = "hair_mohawk", name = "Cabelo: Moicano", slot = 1, index = 10 },
    { id = "legs_jeans", name = "Calca: Jeans Classico", slot = 2, index = 0 },
    { id = "legs_camo", name = "Calca: Camuflada", slot = 2, index = 7 },
    { id = "legs_track_green", name = "Calca: Moletom Verde", slot = 2, index = 14 },
    { id = "legs_suit_black", name = "Calca: Social Preta", slot = 2, index = 28 },
    { id = "shoes_sneakers", name = "Tenis: Esportivo Branco", slot = 3, index = 0 },
    { id = "shoes_high_black", name = "Tenis: Cano Alto Preto", slot = 3, index = 8 },
    { id = "shoes_boots", name = "Tenis: Bota Militar", slot = 3, index = 15 },
    { id = "chain_gold", name = "Corrente: Ouro Grosso", slot = 13, index = 5 },
    { id = "chain_remove", name = "Corrente: Remover", slot = 13, remove = true },
    { id = "watch_gold", name = "Relogio: Dourado Luxo", slot = 14, index = 4 },
    { id = "watch_remove", name = "Relogio: Remover", slot = 14, remove = true },
    { id = "glasses_shades", name = "Oculos: Escuros Aviador", slot = 15, index = 3 },
    { id = "glasses_remove", name = "Oculos: Remover", slot = 15, remove = true },
    { id = "hat_cap_green", name = "Chapeu: Bone Verde Grove", slot = 16, index = 8 },
    { id = "hat_bandana_green", name = "Chapeu: Bandana Verde", slot = 16, index = 20 },
    { id = "hat_cowboy", name = "Chapeu: Cowboy", slot = 16, index = 35 },
    { id = "hat_remove", name = "Chapeu: Remover", slot = 16, remove = true },
    { id = "special_cop", name = "Traje Especial: Policial", slot = 17, index = 3 },
    { id = "special_medic", name = "Traje Especial: Medico", slot = 17, index = 2 },
    { id = "special_remove", name = "Traje Especial: Remover", slot = 17, remove = true },
}

M.CJ_CLOTHES_BY_ID = {}
for i = 1, #M.CJ_CLOTHES_ITEMS do
    M.CJ_CLOTHES_BY_ID[M.CJ_CLOTHES_ITEMS[i].id] = M.CJ_CLOTHES_ITEMS[i]
end

M.TELEPORTS = {
    {
        id = "stunt_verdant_megaramp",
        name = "[STUNT] Megarampa Deserto (Topo - Verdant Meadows)",
        x = 368.0,
        y = 2504.0,
        z = 78.2,
        deckZ = 77.27,
        rot = 90,
        awaitGround = true,
        pads = {
            { 368.0, 2504.0, 78.2 },
            { 368.0, 2511.5, 78.2 },
            { 368.0, 2496.5, 78.2 },
        },
    },
    {
        id = "stunt_santa_maria_park",
        name = "[STUNT] Parque Stunt Oceanico (Santa Maria LS)",
        x = 369.5,
        y = -2174.0,
        z = 7.8,
        deckZ = 6.85,
        rot = 180,
        awaitGround = true,
        pads = {
            { 369.5, -2174.0, 7.8 },
            { 360.5, -2174.0, 7.8 },
            { 378.5, -2174.0, 7.8 },
        },
    },
    {
        id = "stunt_chiliad_skyramp",
        name = "[STUNT] Sky Ramp Monte Chiliad (NRG/Infernus)",
        x = -2322.0,
        y = -1632.5,
        z = 483.7,
        deckZ = 482.72,
        rot = 270,
        awaitGround = true,
        pads = {
            { -2322.0, -1632.5, 483.7 },
            { -2322.0, -1625.0, 483.7 },
            { -2322.0, -1640.0, 483.7 },
        },
    },
    { id = "grove", name = "Grove Street (Casa do CJ - LS)", x = 2495.3, y = -1686.0, z = 13.8 },
    { id = "ls_airport", name = "Aeroporto de Los Santos", x = 1958.0, y = -2183.5, z = 13.8 },
    { id = "santa_maria", name = "Praia / Pier Santa Maria (LS)", x = 385.5, y = -2032.0, z = 8.0 },
    { id = "vinewood", name = "Letreiro de Vinewood (LS)", x = 1416.0, y = -808.0, z = 85.0 },
    { id = "pns_idlewood", name = "Pay 'n' Spray Idlewood (LS)", x = 2075.0, y = -1831.5, z = 13.6 },
    { id = "binco_ls", name = "Loja de Roupas Binco (LS)", x = 2244.5, y = -1661.0, z = 15.5 },
    { id = "ammu_ls", name = "Ammu-Nation Market (LS)", x = 1363.0, y = -1279.8, z = 13.6 },
    { id = "lspd", name = "Delegacia LSPD (LS)", x = 1545.0, y = -1675.6, z = 13.6 },
    { id = "mount_chiliad", name = "Topo do Mount Chiliad", x = -2315.0, y = -1637.0, z = 484.0 },
    { id = "sf_airport", name = "Aeroporto de San Fierro", x = -1545.0, y = -441.5, z = 6.2 },
    { id = "sf_garage", name = "Garagem Doherty (SF)", x = -2026.0, y = 156.5, z = 29.0 },
    { id = "sf_bridge", name = "Ponte Gant / Golden Gate (SF)", x = -2680.0, y = 1595.0, z = 66.0 },
    { id = "sf_center", name = "Centro de San Fierro", x = -1982.0, y = 883.0, z = 45.5 },
    { id = "bayside", name = "Bayside Marina", x = -2256.0, y = 2324.0, z = 5.0 },
    { id = "area_69", name = "Area 69 (Base Militar)", x = 213.0, y = 1866.0, z = 13.5 },
    { id = "verdant_meadows", name = "Aeroporto Abandonado (Deserto)", x = 405.0, y = 2536.0, z = 16.8 },
    { id = "sherman_dam", name = "Represa Sherman Dam", x = -691.0, y = 1899.0, z = 41.5 },
    { id = "lv_strip", name = "The Strip / Four Dragons (LV)", x = 2032.0, y = 1007.0, z = 11.0 },
    { id = "lv_airport", name = "Aeroporto de Las Venturas", x = 1677.0, y = 1612.0, z = 11.0 },
    { id = "lv_pirate", name = "Navio Pirata / Caligula's (LV)", x = 2127.0, y = 1682.0, z = 11.0 },
    { id = "fort_carson", name = "Fort Carson (Deserto)", x = -140.0, y = 1118.0, z = 20.0 },
    { id = "angel_pine", name = "Angel Pine (Interior)", x = -2162.0, y = -2385.0, z = 30.8 },
}

M.TELEPORTS_BY_ID = {}
for i = 1, #M.TELEPORTS do
    M.TELEPORTS_BY_ID[M.TELEPORTS[i].id] = M.TELEPORTS[i]
end

M.MAP_POI_CATEGORIES = {
    { id = "pay_n_spray", label = "Pay 'n' Spray", tag = "P", r = 255, g = 135, b = 45 },
    { id = "ammu_nation", label = "Ammu-Nation", tag = "A", r = 240, g = 75, b = 75 },
    { id = "clothes", label = "Roupas CJ", tag = "R", r = 195, g = 115, b = 255 },
    { id = "restaurant", label = "Fast-Food", tag = "F", r = 255, g = 210, b = 60 },
    { id = "safehouse", label = "Safehouses", tag = "S", r = 75, g = 230, b = 105 },
    { id = "hospital", label = "Hospitais", tag = "H", r = 255, g = 115, b = 155 },
    { id = "police_station", label = "Delegacias", tag = "D", r = 75, g = 160, b = 255 },
    { id = "stunt", label = "Arenas Stunt", tag = "T", r = 255, g = 165, b = 30 },
}

M.MAP_POI_CATEGORY_BY_ID = {}
for i = 1, #M.MAP_POI_CATEGORIES do
    local cat = M.MAP_POI_CATEGORIES[i]
    M.MAP_POI_CATEGORY_BY_ID[cat.id] = cat
end

M.FALLBACK_MAP_POIS = {
    {
        id = "stunt_verdant_megaramp",
        name = "Megarampa Deserto (Verdant Meadows)",
        category = "stunt",
        x = 368.0,
        y = 2504.0,
        z = 78.2,
    },
    {
        id = "stunt_santa_maria_park",
        name = "Parque Stunt Oceanico (Santa Maria LS)",
        category = "stunt",
        x = 369.5,
        y = -2174.0,
        z = 7.8,
    },
    {
        id = "stunt_chiliad_skyramp",
        name = "Sky Ramp Monte Chiliad",
        category = "stunt",
        x = -2322.0,
        y = -1632.5,
        z = 483.7,
    },
    {
        id = "safehouse_ls",
        name = "Grove Street CJ House (LS)",
        category = "safehouse",
        x = 2495.3,
        y = -1690.7,
        z = 14.8,
    },
    {
        id = "pns_idlewood",
        name = "Pay 'n' Spray Idlewood",
        category = "pay_n_spray",
        x = 2063.4,
        y = -1831.5,
        z = 13.5,
    },
    {
        id = "ammu_ls",
        name = "Ammu-Nation Market (LS)",
        category = "ammu_nation",
        x = 1368.3,
        y = -1279.8,
        z = 13.5,
    },
    {
        id = "binco_ls",
        name = "Binco Ganton (LS)",
        category = "clothes",
        x = 2244.5,
        y = -1665.4,
        z = 15.5,
    },
    {
        id = "burgershot_ls",
        name = "Burger Shot Temple (LS)",
        category = "restaurant",
        x = 1199.2,
        y = -918.1,
        z = 43.1,
    },
    {
        id = "ls_all_saints",
        name = "All Saints General Hospital",
        category = "hospital",
        x = 1178.7,
        y = -1323.8,
        z = 14.1,
    },
    {
        id = "lspd_pershing",
        name = "LSPD Pershing Square",
        category = "police_station",
        x = 1552.5,
        y = -1675.6,
        z = 16.2,
    },
}

M.WEATHER_PRESETS = {
    { id = 0, name = "0 - Ensolarado (LS)" },
    { id = 1, name = "1 - Sol com Nuvens" },
    { id = 4, name = "4 - Nublado" },
    { id = 7, name = "7 - Muito Nublado" },
    { id = 8, name = "8 - Tempestade / Chuva Forte" },
    { id = 9, name = "9 - Neblina Densa (SF)" },
    { id = 11, name = "11 - Calor Intenso (LV)" },
    { id = 16, name = "16 - Chuva Leve" },
    { id = 19, name = "19 - Tempestade de Areia" },
}

M.TIME_PRESETS = {
    { label = "Manha (07:00)", hour = 7, minute = 0 },
    { label = "Meio-dia (12:00)", hour = 12, minute = 0 },
    { label = "Por do Sol (18:30)", hour = 18, minute = 30 },
    { label = "Noite (23:00)", hour = 23, minute = 0 },
}

M.GRAVITY_PRESETS = {
    { label = "Lua (0.002)", value = 0.002 },
    { label = "Baixa (0.004)", value = 0.004 },
    { label = "Normal (0.008)", value = 0.008 },
    { label = "Pesada (0.016)", value = 0.016 },
}

M.SPEED_PRESETS = {
    { label = "Camera Lenta (0.5x)", value = 0.5 },
    { label = "Normal (1.0x)", value = 1.0 },
    { label = "Rapido (1.5x)", value = 1.5 },
    { label = "Turbo (2.0x)", value = 2.0 },
}

M.ALLOWED_CONFIG_KEYS = {
    traffic_density = true,
    ped_density = true,
    friendly_fire = true,
    keep_weapons_on_wasted = true,
    enable_army_rhino = true,
    minute_duration_ms = true,
    angry_ped_chance = true,
    angry_driver_chance = true,
    robbery_cooldown_sec = true,
    armed_ped_chance = true,
    ragdoll_knockback = true,
    police_radar_cones = true,
}


M.VEHICLE_COLORS = {
    { id = "black", name = "Preto", r = 15, g = 15, b = 18 },
    { id = "white", name = "Branco", r = 255, g = 255, b = 255 },
    { id = "silver", name = "Prata", r = 192, g = 192, b = 200 },
    { id = "red", name = "Vermelho", r = 220, g = 25, b = 25 },
    { id = "blue", name = "Azul", r = 25, g = 90, b = 230 },
    { id = "grove_green", name = "Verde Grove", r = 35, g = 165, b = 55 },
    { id = "yellow", name = "Amarelo", r = 245, g = 215, b = 30 },
    { id = "orange", name = "Laranja", r = 245, g = 125, b = 20 },
    { id = "purple", name = "Roxo", r = 145, g = 45, b = 215 },
    { id = "pink", name = "Rosa", r = 245, g = 90, b = 180 },
    { id = "gold", name = "Dourado", r = 215, g = 175, b = 55 },
    { id = "police_blue", name = "Azul Policia", r = 20, g = 60, b = 150 },
}

M.UNIVERSAL_WHEELS = {
    { id = 1025, name = "Offroad" },
    { id = 1073, name = "Shadow" },
    { id = 1074, name = "Mega" },
    { id = 1075, name = "Rimshine" },
    { id = 1076, name = "Wires" },
    { id = 1077, name = "Classic" },
    { id = 1078, name = "Twist" },
    { id = 1079, name = "Cutter" },
    { id = 1080, name = "Switch" },
    { id = 1081, name = "Grove" },
    { id = 1082, name = "Import" },
    { id = 1083, name = "Dollar" },
    { id = 1084, name = "Trance" },
    { id = 1085, name = "Atomic" },
    { id = 1096, name = "Ahab" },
    { id = 1097, name = "Virtual" },
    { id = 1098, name = "Access" },
}

M.UNIVERSAL_WHEELS_BY_ID = {}
for i = 1, #M.UNIVERSAL_WHEELS do
    M.UNIVERSAL_WHEELS_BY_ID[M.UNIVERSAL_WHEELS[i].id] = M.UNIVERSAL_WHEELS[i]
end

M.NITRO_UPGRADES = {
    { id = 1009, name = "Nitro 2x" },
    { id = 1008, name = "Nitro 5x" },
    { id = 1010, name = "Nitro 10x" },
}

M.UTILITY_UPGRADES = {
    { id = 1087, name = "Hidraulica" },
    { id = 1086, name = "Stereo / Som" },
}

M.UPGRADE_NAMES_BY_ID = {}
for i = 1, #M.UNIVERSAL_WHEELS do
    M.UPGRADE_NAMES_BY_ID[M.UNIVERSAL_WHEELS[i].id] = "Roda: " .. M.UNIVERSAL_WHEELS[i].name
end
for i = 1, #M.NITRO_UPGRADES do
    M.UPGRADE_NAMES_BY_ID[M.NITRO_UPGRADES[i].id] = M.NITRO_UPGRADES[i].name
end
for i = 1, #M.UTILITY_UPGRADES do
    M.UPGRADE_NAMES_BY_ID[M.UTILITY_UPGRADES[i].id] = M.UTILITY_UPGRADES[i].name
end

M.PLAYER_STATS = {
    { id = 21, name = "Gordura (Fat)", min = 0, max = 1000, default = 0 },
    { id = 22, name = "Folego (Stamina)", min = 0, max = 1000, default = 0 },
    { id = 23, name = "Musculo (Muscle)", min = 0, max = 1000, default = 0 },
    { id = 24, name = "Vida Maxima (Max Health)", min = 569, max = 1000, default = 569 },
    { id = 225, name = "Capacidade Pulmonar (Lung)", min = 0, max = 1000, default = 0 },
    { id = 69, name = "Skill: Pistola 9mm", min = 0, max = 1000, default = 0 },
    { id = 70, name = "Skill: Pistola Silenciada", min = 0, max = 1000, default = 0 },
    { id = 71, name = "Skill: Desert Eagle", min = 0, max = 1000, default = 0 },
    { id = 72, name = "Skill: Shotgun", min = 0, max = 1000, default = 0 },
    { id = 73, name = "Skill: Sawn-off Shotgun", min = 0, max = 1000, default = 0 },
    { id = 74, name = "Skill: Combat Shotgun", min = 0, max = 1000, default = 0 },
    { id = 75, name = "Skill: Micro Uzi / Tec-9", min = 0, max = 1000, default = 0 },
    { id = 76, name = "Skill: MP5", min = 0, max = 1000, default = 0 },
    { id = 77, name = "Skill: AK-47", min = 0, max = 1000, default = 0 },
    { id = 78, name = "Skill: M4", min = 0, max = 1000, default = 0 },
    { id = 79, name = "Skill: Sniper Rifle", min = 0, max = 1000, default = 0 },
    { id = 160, name = "Skill: Direcao (Carro)", min = 0, max = 1000, default = 0 },
    { id = 223, name = "Skill: Pilotagem (Aereo)", min = 0, max = 1000, default = 0 },
    { id = 229, name = "Skill: Moto (Bike)", min = 0, max = 1000, default = 0 },
    { id = 230, name = "Skill: Bicicleta (Cycling)", min = 0, max = 1000, default = 0 },
}

M.PLAYER_STATS_BY_ID = {}
for i = 1, #M.PLAYER_STATS do
    M.PLAYER_STATS_BY_ID[M.PLAYER_STATS[i].id] = M.PLAYER_STATS[i]
end

M.STAT_PRESETS = {
    {
        id = "cj_muscular",
        name = "CJ Bombado",
        stats = { [23] = 1000, [21] = 0, [22] = 1000, [24] = 1000 },
        heal = true,
    },
    {
        id = "cj_fat",
        name = "CJ Gordo",
        stats = { [21] = 1000, [23] = 0 },
        heal = false,
    },
    {
        id = "cj_skinny",
        name = "CJ Magro",
        stats = { [21] = 0, [23] = 0, [22] = 500 },
        heal = false,
    },
    {
        id = "all_hitman",
        name = "Todas Skills Hitman / Max",
        stats = {
            [22] = 1000, [24] = 1000, [225] = 1000,
            [69] = 1000, [70] = 1000, [71] = 1000, [72] = 1000,
            [73] = 1000, [74] = 1000, [75] = 1000, [76] = 1000,
            [77] = 1000, [78] = 1000, [79] = 1000,
            [160] = 1000, [223] = 1000, [229] = 1000, [230] = 1000,
        },
        heal = true,
    },
}

M.STAT_PRESETS_BY_ID = {}
for i = 1, #M.STAT_PRESETS do
    M.STAT_PRESETS_BY_ID[M.STAT_PRESETS[i].id] = M.STAT_PRESETS[i]
end

-- ============================================================================
-- Drive-By, Speedometer & First-Person Camera Catalogs + Pure Helpers (T9)
-- ============================================================================

M.DRIVEBY_DRIVER_WEAPONS = {
    [22] = true,
    [23] = true,
    [24] = true,
    [28] = true,
    [29] = true,
    [32] = true,
}

-- Excludes 27 (SPAZ-12) matching official MTA realdriveby.zip
M.DRIVEBY_PASSENGER_WEAPONS = {
    [22] = true,
    [23] = true,
    [24] = true,
    [25] = true,
    [26] = true,
    [28] = true,
    [29] = true,
    [30] = true,
    [31] = true,
    [32] = true,
    [33] = true,
}

M.DRIVEBY_SHOT_DELAY_MS = {
    [22] = 300,
    [23] = 300,
    [24] = 800,
    [26] = 700,
}

-- Tanks/armored, buses, bicycles, planes, helicopters, RC, boats, trains, trailers
-- (fixes official realdriveby typo 570472 into separate 570 and 472)
M.DRIVEBY_BLOCKED_VEHICLES = {
    -- Tanks / Armored
    [432] = true, [601] = true,
    -- Buses
    [431] = true, [437] = true,
    -- Bicycles
    [481] = true, [509] = true, [510] = true,
    -- Planes & Helicopters
    [592] = true, [553] = true, [577] = true, [488] = true, [497] = true,
    [548] = true, [563] = true, [512] = true, [476] = true, [447] = true,
    [425] = true, [519] = true, [520] = true, [460] = true, [417] = true,
    [469] = true, [487] = true, [513] = true, [593] = true, [511] = true,
    -- RC Vehicles
    [441] = true, [464] = true, [501] = true, [465] = true, [564] = true,
    -- Trains / Trams / Hovercraft
    [538] = true, [449] = true, [537] = true, [539] = true, [570] = true,
    [569] = true, [590] = true,
    -- Boats
    [472] = true, [473] = true, [493] = true, [595] = true, [484] = true,
    [430] = true, [453] = true, [452] = true, [446] = true, [454] = true,
    -- Trailers
    [606] = true, [591] = true, [607] = true, [611] = true, [610] = true,
    [435] = true, [608] = true, [584] = true, [450] = true,
}

-- Vehicles with turret or fixed weapon where first-person camera suspends
M.FP_BLOCKED_VEHICLES = {
    [432] = true,
    [601] = true,
    [407] = true,
    [425] = true,
    [520] = true,
    [447] = true,
    [476] = true,
}

M.FP_BASE_FOV = 72.0
M.FP_VEH_BASE_FOV = 78.0
M.FP_AIM_FOV = 54.0
M.FP_MAX_SPEED_FOV = 100.0
M.FP_SPEED_FOV_MIN_KMH = 40.0
M.FP_SPEED_FOV_MAX_KMH = 220.0
M.FP_BLUR_MIN_KMH = 70.0
M.FP_BLUR_MAX_KMH = 220.0
M.FP_MAX_BLUR_LEVEL = 72

-- Eye offsets relative to head bone (bone 8): cars sit higher/forward to clear dashboard & hood
M.FP_FOOT_EYE_FWD_OFFSET = 0.14
M.FP_FOOT_EYE_Z_OFFSET = 0.05
M.FP_CAR_EYE_FWD_OFFSET = 0.18
M.FP_CAR_EYE_Z_OFFSET = 0.22
M.FP_BIKE_EYE_FWD_OFFSET = 0.14
M.FP_BIKE_EYE_Z_OFFSET = 0.10
M.FP_DRIVEBY_EYE_FWD_OFFSET = 0.16
M.FP_DRIVEBY_EYE_Z_OFFSET = 0.08
M.FP_BIKE_VEHICLE_TYPES = {
    Bike = true,
    BMX = true,
    Quad = true,
}

function M.isWeaponAllowedForDriveby(weaponId, seat)
    local wid = tonumber(weaponId)
    if not wid or wid ~= math.floor(wid) then
        return false
    end
    local s = tonumber(seat) or 0
    if s == 0 then
        return M.DRIVEBY_DRIVER_WEAPONS[wid] == true
    end
    return M.DRIVEBY_PASSENGER_WEAPONS[wid] == true
end

function M.isVehicleBlockedForDriveby(modelId)
    local mid = tonumber(modelId)
    if not mid then
        return true
    end
    return M.DRIVEBY_BLOCKED_VEHICLES[math.floor(mid)] == true
end

function M.computeSpeedKmh(vx, vy, vz)
    local x = tonumber(vx) or 0
    local y = tonumber(vy) or 0
    local z = tonumber(vz) or 0
    return math.floor(math.sqrt(x * x + y * y + z * z) * 180.0 + 0.5)
end

function M.computeVehicleHealthRatio(health)
    local h = tonumber(health) or 0
    local ratio = (h - 250.0) / 750.0
    if ratio < 0.0 then
        return 0.0
    elseif ratio > 1.0 then
        return 1.0
    end
    return ratio
end

function M.normalizeAngle180(deg)
    local d = tonumber(deg) or 0
    return ((d + 180.0) % 360.0) - 180.0
end

function M.computeFirstPersonVehiclePitch(fpPitch, vehRotX)
    local p = (tonumber(fpPitch) or 0) + M.normalizeAngle180(vehRotX)
    if p < -55.0 then
        return -55.0
    elseif p > 65.0 then
        return 65.0
    end
    return p
end

function M.computeFirstPersonEyeOffset(inVeh, vehicleType, isDriveby)
    if inVeh ~= true then
        return M.FP_FOOT_EYE_FWD_OFFSET, M.FP_FOOT_EYE_Z_OFFSET
    end
    if isDriveby == true then
        return M.FP_DRIVEBY_EYE_FWD_OFFSET, M.FP_DRIVEBY_EYE_Z_OFFSET
    end
    if type(vehicleType) == "string" and M.FP_BIKE_VEHICLE_TYPES[vehicleType] then
        return M.FP_BIKE_EYE_FWD_OFFSET, M.FP_BIKE_EYE_Z_OFFSET
    end
    return M.FP_CAR_EYE_FWD_OFFSET, M.FP_CAR_EYE_Z_OFFSET
end

function M.computeFirstPersonFov(speedKmh, inVeh, isAiming)
    if isAiming == true then
        return M.FP_AIM_FOV
    end
    if inVeh == true then
        local baseFov = M.FP_VEH_BASE_FOV
        local spd = tonumber(speedKmh) or 0.0
        if spd <= M.FP_SPEED_FOV_MIN_KMH then
            return baseFov
        elseif spd >= M.FP_SPEED_FOV_MAX_KMH then
            return M.FP_MAX_SPEED_FOV
        end
        local span = M.FP_SPEED_FOV_MAX_KMH - M.FP_SPEED_FOV_MIN_KMH
        local t = (spd - M.FP_SPEED_FOV_MIN_KMH) / span
        local fov = baseFov + (M.FP_MAX_SPEED_FOV - baseFov) * t
        if fov < baseFov then
            return baseFov
        elseif fov > M.FP_MAX_SPEED_FOV then
            return M.FP_MAX_SPEED_FOV
        end
        return fov
    end
    return M.FP_BASE_FOV
end

function M.computeFirstPersonBlur(speedKmh, inVeh)
    if not inVeh then
        return nil
    end
    local spd = tonumber(speedKmh) or 0.0
    if spd <= M.FP_BLUR_MIN_KMH then
        return 0
    elseif spd >= M.FP_BLUR_MAX_KMH then
        return M.FP_MAX_BLUR_LEVEL
    end
    local span = M.FP_BLUR_MAX_KMH - M.FP_BLUR_MIN_KMH
    local t = (spd - M.FP_BLUR_MIN_KMH) / span
    local blur = math.floor(t * M.FP_MAX_BLUR_LEVEL + 0.5)
    if blur < 0 then
        return 0
    elseif blur > M.FP_MAX_BLUR_LEVEL then
        return M.FP_MAX_BLUR_LEVEL
    end
    return blur
end

return M
