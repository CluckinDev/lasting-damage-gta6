--!strict
-- Lasting Damage : les dégâts de sa voiture restent jusqu'à la réparation ; charger une partie
-- ou mourir ne la remet plus à neuf. Les bosses exactes ne sont pas gardées.
-- Principe : tant qu'une voiture est suivie, la fiche copie son état, en mieux (réparée) comme en pire. Une voiture qui
-- réapparaît, ou qui s'améliore autour d'une mort, reprend l'état de sa fiche.
local R = require("degats_regles")
local Bosses = require("degats_bosses")

local function log(m: string)
    vise.log("degats: " .. m)
end
if not vise.native.available() then
    log("pas de jeu ici : rien à faire")
    return
end

local NOM = "degats"
local PAS = 0.5
local APRES_MORT = 30 -- secondes : une amélioration dans ce délai vient du jeu, pas d'un garage
local RELAIS = 15 -- secondes : la même voiture recréée sous le joueur (atelier) garde son suivi
local AUCUN = string.rep("\0", 16)

type Suivie = { h: string, cle: string, modele: string, etat: R.Etat, essais: number, poser_a: number?, bosses: boolean?, dues: number?, tours: number?, soin: boolean?, vue: number, leger: boolean? }

local temps = 0.0
local fiches: { [string]: R.Fiche } = {}
local ordre: { string } = {}
local partie: number? = nil
local a_ecrire, ecrit_a = false, -math.huge
local auto_fin = -math.huge
local suivie: Suivie? = nil
local presse = false -- passer tout de suite, sans attendre PAS
local charge_a = -1000.0 -- dernier chargement, mort ou arrestation
local dit: { [string]: boolean } = {}
local controle: { h: string, a: number }? = nil
local ignorees: { [string]: boolean } = {} -- « Forget this car » : jusqu'au prochain lancement
local essayee: string? = nil -- voiture essayée depuis le menu : tenue pour la sienne jusqu'au prochain lancement

local function appel(nom: string, sig: string, ...: any): (boolean, any)
    return pcall(vise.native.call, nom, sig, ...)
end
local function vrai(nom: string, sig: string, ...: any): boolean
    local ok, r = appel(nom, sig, ...)
    return ok and r == true
end
local function une_fois(cle: string, m: string)
    if not dit[cle] then
        dit[cle] = true
        log(m)
    end
end
local function existe(h: string): boolean
    return h ~= AUCUN and vrai("ENTITY::DOES_ENTITY_EXIST", "h->b", h)
end

-- ---------------------------------------------------------------------------------------------
-- Lire et poser l'état d'une voiture
-- ---------------------------------------------------------------------------------------------
local function sante(nom: string, v: string): number?
    local ok, n = appel("VEHICLE::GET_VEHICLE_" .. nom .. "_HEALTH", "h->f32", v)
    if ok and type(n) == "number" and n == n then
        return math.clamp(n, 0, 1)
    end
    une_fois("sante " .. nom, "santé illisible : " .. nom .. " " .. tostring(n))
    return nil
end

-- Vitres que la voiture possède vraiment : celles déjà vues intactes, ou notées dans sa fiche.
local presentes: { [string]: { [number]: boolean } } = {}
local function lire(v: string, cle: string): R.Etat?
    local m, c = sante("ENGINE", v), sante("BODY", v)
    if m == nil or c == nil then
        return nil
    end
    local e = R.neuf()
    e.moteur, e.caisse = m, c -- le réservoir n'est ni noté ni touché : risque d'explosion (28/12)
    for i = 0, 5 do
        if vrai("VEHICLE::IS_VEHICLE_TYRE_BURST", "h,i32,b->b", v, i, true) then
            e.pneus[i] = 2
        elseif vrai("VEHICLE::IS_VEHICLE_TYRE_BURST", "h,i32,b->b", v, i, false) then
            e.pneus[i] = 1
        end
        if vrai("VEHICLE::_IS_VEHICLE_DOOR_BROKEN", "h,i32->b", v, i) then
            e.portes[i] = true
        end
    end
    -- Une vitre baissée ou absente du modèle n'est pas « intacte » non plus : on ne regarde que si le jeu en compte une brisée.
    local ok, toutes = appel("VEHICLE::_ARE_ALL_VEHICLE_WINDOWS_UNBROKEN", "h->b", v)
    local la = presentes[cle]
    if la == nil or (ok and toutes == false) then
        local p: { [number]: boolean } = la or {}
        if la == nil then
            for i in (if fiches[cle] then fiches[cle].etat.vitres else {}) do
                p[i] = true
            end
            presentes[cle] = p
        end
        for i = 0, 7 do
            local ok2, intacte = appel("VEHICLE::IS_VEHICLE_WINDOW_INTACT", "h,i32->b", v, i)
            if ok2 and intacte == true then
                p[i] = true
            elseif ok2 and toutes == false and p[i] then
                e.vitres[i] = true
            end
        end
    end
    return e
end

-- Moteur : le jeu en retire cinq fois plus qu'on n'en écrit (écrit 0.85, relu 0.25 le 28/12 ; écrit 0.5, voiture explosée).
local ECHELLE_MOTEUR = 0.2
local function poser(v: string, voulu: R.Etat, actuel: R.Etat)
    if actuel.moteur > voulu.moteur + R.MARGE then
        appel("VEHICLE::SET_VEHICLE_ENGINE_HEALTH", "h,f32->", v, 1 - (1 - math.max(voulu.moteur, R.PLANCHER_MOTEUR)) * ECHELLE_MOTEUR)
    end
    if actuel.caisse > voulu.caisse + R.MARGE then
        appel("VEHICLE::SET_VEHICLE_BODY_HEALTH", "h,f32->", v, voulu.caisse)
    end
    for i, n in voulu.pneus do
        if (actuel.pneus[i] or 0) < n then
            appel("VEHICLE::SET_VEHICLE_TYRE_BURST", "h,i32,b,f32->", v, i, n == 2, 1000.0)
        end
    end
    for i in voulu.vitres do
        if vrai("VEHICLE::IS_VEHICLE_WINDOW_INTACT", "h,i32->b", v, i) then
            appel("VEHICLE::SMASH_VEHICLE_WINDOW", "h,i32->", v, i)
        end
    end
    for i in voulu.portes do
        if not actuel.portes[i] then
            appel("VEHICLE::SET_VEHICLE_DOOR_BROKEN", "h,i32,b->", v, i, true)
        end
    end
end

-- ---------------------------------------------------------------------------------------------
-- Reconnaître une voiture : modèle, objet du catalogue et pièces montées
-- ---------------------------------------------------------------------------------------------
local function pieces(v: string): string?
    local sortie = buffer.create(16)
    if not appel("VEHICLE::_GET_MOD_ITEMS_ON_VEHICLE", "h,buf->", v, sortie) then
        return nil
    end
    local adresse = buffer.readu32(sortie, 0) + buffer.readu32(sortie, 4) * 0x100000000
    if adresse < 0x10000 or adresse >= 0x7FFFFFFFF000 then
        return nil
    end
    local tete = vise.memory.read(adresse, 0x28)
    local n = if tete then buffer.readu32(tete, 8) else 9999
    if n > 2000 then
        return nil
    end
    local l: { number } = {}
    if n > 0 then
        local mem = vise.memory.read(adresse, 0x28 + n * 4)
        if mem == nil then
            return nil
        end
        for i = 0, n - 1 do
            table.insert(l, buffer.readu32(mem, 0x28 + i * 4))
        end
    end
    return R.empreinte(l)
end

local function modele_de(v: string): string?
    local ok, m = appel("ENTITY::GET_ENTITY_MODEL", "h->u64", v)
    return if ok and type(m) == "string" and string.match(m, "^0x%x+$") then m else nil
end

local function identite(v: string): (string?, string?)
    local modele = modele_de(v)
    local p = pieces(v)
    if modele == nil or p == nil then
        une_fois("identité " .. tostring(modele), "voiture pas reconnaissable : modèle " .. tostring(modele) .. ", pièces " .. tostring(p))
        return nil, nil
    end
    local ok, objet = appel("VEHICLE::_GET_CURRENT_VEHICLE_ITEM", "h->i32", v)
    return string.format("%s.%08x.%s", string.sub(modele, 3), if ok and type(objet) == "number" then objet % 4294967296 else 0, p), modele
end

local function sur_roues(modele: string): boolean
    for _, sorte in { "CAR", "BIKE", "QUADBIKE" } do
        if vrai("VEHICLE::IS_THIS_MODEL_A_" .. sorte, "u64->b", modele) then
            return true
        end
    end
    return false
end

-- Motos et quads : trop légers pour les coups qui font les bosses, ils s'envolaient. Le reste est remis.
local function leger(modele: string): boolean
    for _, sorte in { "BIKE", "QUADBIKE", "BICYCLE" } do
        if vrai("VEHICLE::IS_THIS_MODEL_A_" .. sorte, "u64->b", modele) then
            return true
        end
    end
    return false
end

-- ---------------------------------------------------------------------------------------------
-- Fiches
-- ---------------------------------------------------------------------------------------------
local function oublier(cle: string)
    fiches[cle] = nil
    local i = table.find(ordre, cle)
    if i then
        table.remove(ordre, i)
    end
end

local function noter(cle: string, etat: R.Etat, marque: boolean?)
    local f = fiches[cle]
    local m = if marque ~= nil then marque else f ~= nil and f.marque
    local e = R.limiter(etat)
    if R.est_neuf(e) and not m then
        if f then
            oublier(cle)
            a_ecrire = true
            log("remise à neuf, fiche effacée : " .. cle)
        end
        return
    end
    if f and f.marque == m and R.texte(f.etat) == R.texte(e) then
        return
    end
    oublier(cle)
    fiches[cle] = { etat = e, marque = m }
    table.insert(ordre, cle)
    while #ordre > R.MAX do
        oublier(ordre[1])
    end
    a_ecrire = true
    log("état noté : " .. cle .. " " .. R.texte(e))
end

local function suivre_partie()
    local ok, n, contenu, raison = pcall((vise :: any).gameui.save_get, NOM)
    if not ok or type(n) ~= "number" then
        une_fois("partie", "partie pas encore lisible : " .. tostring(if ok then contenu else n))
        partie, suivie = nil, nil
    elseif n ~= partie then
        if raison == "not_read" then
            return
        end
        partie, suivie, a_ecrire, auto_fin = n, nil, false, -math.huge
        fiches, ordre = R.lire(contenu)
        charge_a = temps
        log(string.format("partie %d : %d voiture(s) abîmée(s) en mémoire", n, #ordre))
    end
end

local function ecrire()
    if not a_ecrire or partie == nil or temps - ecrit_a < 3 then
        return
    end
    ecrit_a = temps
    local ok, bien, raison = pcall((vise :: any).gameui.save_set, NOM, partie, R.ecrire(fiches, ordre))
    if ok and bien == true then
        a_ecrire = false
    else
        une_fois("écrire " .. tostring(raison), "fiches pas encore rangées : " .. tostring(if ok then raison else bien))
    end
end

-- ---------------------------------------------------------------------------------------------
-- Suivi
-- ---------------------------------------------------------------------------------------------
local function joueur(): string?
    local ok, ped = appel("PLAYER::PLAYER_PED_ID", "->h")
    return if ok and type(ped) == "string" and ped ~= AUCUN then ped else nil
end

-- La voiture conduite, sinon la dernière conduite.
local function voiture(ped: string): (string?, boolean)
    if vrai("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, false, false, false) then
        local ok, v = appel("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
        if ok and type(v) == "string" and existe(v) then
            return v, true
        end
    end
    local ok, v = appel("VEHICLE::GET_LAST_DRIVEN_VEHICLE", "->h")
    if ok and type(v) == "string" and existe(v) then
        return v, false
    end
    return nil, false
end

local function a_lui(v: string, cle: string, dedans: boolean): boolean
    local f = fiches[cle]
    if ignorees[cle] then
        return false
    end
    if cle == essayee or (f and f.marque) then
        return true
    end
    local volee = vrai("VEHICLE::IS_VEHICLE_STOLEN", "h->b", v)
    if dedans then
        local ok, rangee = appel("PLAYER::_HAS_PLAYER_STORED_CURRENT_VEHICLE", "b->b", false)
        une_fois(string.format("à lui %s %s %s", cle, tostring(rangee), tostring(volee)), string.format("voiture %s : la sienne %s, volée %s", cle, tostring(rangee), tostring(volee)))
        return (ok and rangee == true) or not volee -- les deux voitures d'essai : rangée false, volée false (28/12)
    end
    return f ~= nil and not volee -- la dernière conduite, déjà connue : remise en état avant qu'il y monte
end

local function en_mission(): boolean
    local ok, oui = pcall((vise :: any).story.is_mission_active)
    return not ok or oui ~= false
end

-- À pied : une voiture connue vient-elle de réapparaître tout près, à l'arrêt (chargement, voiture commandée) ?
local chercher_a = 0.0
-- Déjà remises en état depuis le dernier chargement. Sans cela, la dernière voiture conduite et celle d'à côté étaient suivies tour à tour,
-- et la seconde frappée de nouveau toutes les cinq secondes (1/1/2027).
local traitees: { [string]: number } = {}
local function reapparue(ped: string): string?
    if #ordre == 0 or temps < chercher_a then
        return nil
    end
    chercher_a = temps + 1
    local sortie = buffer.create(16)
    if not appel("PED::GET_PED_NEARBY_VEHICLES", "h,buf->", ped, sortie) then
        return nil
    end
    local adresse = buffer.readu32(sortie, 0) + buffer.readu32(sortie, 4) * 0x100000000
    if adresse < 0x10000 or adresse >= 0x7FFFFFFFF000 then
        return nil
    end
    local tete = vise.memory.read(adresse, 16)
    local liste = if tete then vise.memory.read(adresse, 8 + 16 * (math.clamp(buffer.readu32(tete, 12), 0, 128) + 1)) else nil
    if liste == nil then
        return nil
    end
    for i = 8, buffer.len(liste) - 16, 16 do
        local h = buffer.readstring(liste, i, 16)
        if h ~= AUCUN and traitees[h] ~= charge_a and existe(h) then
            local modele = modele_de(h)
            local connu = false
            for _, cle in ordre do
                connu = connu or (modele ~= nil and string.sub(cle, 1, #modele - 2) == string.sub(modele, 3))
            end
            if connu and not vrai("VEHICLE::IS_VEHICLE_STOLEN", "h->b", h) then
                local cle = identite(h)
                local ok, vitesse = appel("ENTITY::GET_ENTITY_SPEED", "h->f32", h)
                local s = suivie
                local jumelle = s ~= nil and s.cle == cle and s.h ~= h and existe(s.h)
                if cle and fiches[cle] and ok and type(vitesse) == "number" and vitesse < 0.5 and not jumelle then
                    traitees[h] = charge_a
                    return h
                end
            end
        end
    end
    return nil
end

-- Les coups ont pu abîmer plus que voulu : sans ça, la voiture s'userait à chaque chargement.
local function soigner(s: Suivie, voulu: R.Etat, e: R.Etat): R.Etat
    if math.abs(e.moteur - voulu.moteur) <= R.MARGE and math.abs(e.caisse - voulu.caisse) <= 0.04 then
        return e
    end
    appel("VEHICLE::SET_VEHICLE_ENGINE_HEALTH", "h,f32->", s.h, 1 - (1 - voulu.moteur) * ECHELLE_MOTEUR)
    appel("VEHICLE::SET_VEHICLE_BODY_HEALTH", "h,f32->", s.h, voulu.caisse)
    local e2 = lire(s.h, s.cle) or e
    log(string.format("santé après les bosses : %s -> %s", R.texte(e), R.texte(e2)))
    return e2
end
-- Pendant un chargement, la voiture existe avant que le jeu active les chocs autour d'elle : frapper plus tôt ne fait rien
-- (journal du 28/12). On frappe dès qu'ils sont actifs, et le noir du chargement est tenu un peu plus longtemps pour le cacher.
local NOIR = vise.joaat("degats_chargement")
local MAX_NOIR = 8.0 -- s, comptées depuis le début du noir : jamais plus. Rendue dès que tout est posé. (3,5 s ne suffisait pas : dégâts vus
-- arriver après coup, capot surtout, retour du 29/12.)
local noir_depuis: number? = nil -- notre demande en cours
local noir_commence = false
local noir_vu = false -- ce noir-là a déjà eu la sienne
local function rendre_image()
    if noir_depuis then
        noir_depuis = nil
        appel("CAMERA::_REVOKE_SCREEN_FADE_OUT", "u32,i32,i32->", NOIR, 400, 0)
    end
end
-- Second noir, juste avant de rendre la main : le jeu y remet l'aspect de la voiture à neuf tout en gardant ses chiffres
-- « cassée » (arrestation du 28/12). On repart donc d'une voiture propre et on repose tout, une fois par chargement.
local refait_pour = -1.0
local function refaire()
    local s = suivie
    local f = if s then fiches[s.cle] else nil
    if s == nil or f == nil or refait_pour == charge_a or temps - charge_a < 2 or temps - charge_a > 45 or R.est_neuf(f.etat)
        or en_mission() or not existe(s.h) or s.essais == -1 or vrai("ENTITY::IS_ENTITY_DEAD", "h->b", s.h) then
        return
    end
    refait_pour = charge_a
    Bosses.arreter()
    if not appel("VEHICLE::SET_VEHICLE_FIXED", "h->", s.h) then
        return
    end
    log(string.format("second noir, %.1f s après : tout est reposé", temps - charge_a))
    s.poser_a, s.essais, s.bosses, s.soin, s.tours = temps + 0.05, 0, true, nil, 0
    s.dues = if f.etat.caisse < 0.95 and not s.leger then temps + 0.3 else nil
    presse = true
end
local function tenir_noir()
    local attend = suivie ~= nil and suivie.dues ~= nil and temps - charge_a < 60
    if noir_depuis and (temps - noir_depuis > MAX_NOIR or not attend and not Bosses.actif()) then
        log(string.format("image rendue après %.1f s de noir", temps - noir_depuis))
        rendre_image()
    end
    if not vrai("CAMERA::IS_SCREEN_FADED_OUT", "->b") then
        noir_vu, noir_commence = false, false
    elseif not noir_vu then
        if not noir_commence then
            noir_commence = true
            refaire()
        end
        attend = suivie ~= nil and suivie.dues ~= nil and temps - charge_a < 60
        noir_vu = attend
        if attend and noir_depuis == nil and appel("CAMERA::_INITIATE_SCREEN_FADE_OUT", "u32,i32,i32,i32,i32,b,i32,i32->", NOIR, 0, 0, 0, 0, false, 0, 0) then
            noir_depuis = temps
        end
    end
end
local function frappable(s: Suivie): boolean
    if s.dues == nil or temps < s.dues or Bosses.actif() or not existe(s.h)
        or not vrai("ENTITY::HAS_COLLISION_LOADED_AROUND_ENTITY", "h->b", s.h) then
        return false
    end
    local ok, allure = appel("ENTITY::GET_ENTITY_SPEED", "h->f32", s.h)
    return ok and type(allure) == "number" and allure <= 0.5 -- à l'arrêt seulement
end
local MAX_TOURS = 20
local function bosseler(s: Suivie, caisse: number): boolean
    if not frappable(s) then
        return false
    end
    s.tours = (s.tours or 0) + 1
    s.dues = if s.tours < MAX_TOURS then temps + 3 else nil
    local tour = s.tours
    local parti, raison = Bosses.lancer(s.h, caisse, function(comment: string, touches: number)
        if touches > 0 then
            s.dues = nil
        elseif s.dues then
            s.dues = temps + (if noir_depuis then 0.15 else 1) -- écran noir : on recommence aussitôt
        end
        s.soin = true
        local ped = joueur()
        local _, x, y = appel("ENTITY::GET_ENTITY_COORDS", "h,b->v3", s.h, true)
        local px, py = nil :: any, nil :: any
        if ped then
            _, px, py = appel("ENTITY::GET_ENTITY_COORDS", "h,b->v3", ped, true)
        end
        log(string.format("bosses, essai %d : %s ; vous à %s m, écran noir %s, %.1f s après le chargement, la mort ou l'arrestation", tour, comment,
            if type(x) == "number" and type(px) == "number" then string.format("%.1f", math.sqrt((x - px) ^ 2 + (y - py) ^ 2)) else "?",
            tostring(vrai("CAMERA::IS_SCREEN_FADED_OUT", "->b")), temps - charge_a))
    end)
    if not parti then
        log(string.format("bosses, essai %d : pas posées (%s)", tour, raison))
    end
    return parti
end

local function regarder(ped: string, mission: boolean)
    local s = suivie
    local v, dedans = voiture(ped)
    if not dedans then
        if s ~= nil and existe(s.h) and (s.poser_a ~= nil or s.dues ~= nil or s.soin or Bosses.actif()) then
            v = s.h -- on finit celle qui est commencée avant d'en regarder une autre
        else
            v = reapparue(ped) or v
        end
    end
    local auto = temps < auto_fin
    if v and (s == nil or s.h ~= v) then
        local cle, modele = identite(v)
        if cle == nil or modele == nil or not sur_roues(modele) or not a_lui(v, cle, dedans) then
            if cle and dedans and presentes[cle] == nil then
                lire(v, cle) -- retenir ses vitres, au cas où elle serait marquée plus tard
            end
            v = nil
        else
            local e = lire(v, cle)
            if e == nil then
                return
            end
            local n: Suivie = { h = v, cle = cle, modele = modele, etat = e, essais = 0, vue = temps, leger = leger(modele) }
            local relais = s ~= nil and dedans and not auto and s.modele == modele and not existe(s.h) and temps - s.vue < RELAIS
            if relais and s then
                log("même voiture recréée sous le joueur (atelier) : " .. s.cle .. " -> " .. cle)
                if s.cle ~= cle and fiches[s.cle] then
                    local m = fiches[s.cle].marque
                    oublier(s.cle)
                    a_ecrire = true
                    noter(cle, e, m)
                end
            elseif fiches[cle] and R.mieux(e, fiches[cle].etat) then
                n.poser_a = temps
                log(string.format("voiture réapparue en meilleur état : %s au lieu de %s", R.texte(e), R.texte(fiches[cle].etat)))
            else
                log("voiture suivie : " .. cle .. " " .. R.texte(e))
            end
            suivie, s = n, n
        end
    end
    if s == nil or not existe(s.h) then
        return
    end
    s.vue = temps
    -- Épave : ses derniers dégâts d'avant l'explosion restent notés, avec le moteur au plus bas.
    if vrai("ENTITY::IS_ENTITY_DEAD", "h->b", s.h) then
        if s.essais ~= -1 then
            s.essais, s.poser_a = -1, nil
            if not mission then
                local e = R.pire(s.etat, R.neuf())
                e.moteur, e.caisse = 0, math.min(e.caisse, 0.3)
                noter(s.cle, if fiches[s.cle] then R.pire(e, fiches[s.cle].etat) else e)
            end
        end
        return
    elseif s.essais == -1 then
        s.essais = 0
        s.poser_a = temps
    end
    local e = lire(s.h, s.cle)
    if e == nil then
        return
    end
    local f = fiches[s.cle]
    if Bosses.actif() then
        return -- rien n'est noté pendant les coups
    end
    if s.soin and s.poser_a == nil then
        if f and not R.est_neuf(e) then -- toute neuve : réparée entre-temps, on la laisse
            e = soigner(s, f.etat, e)
        end
        s.soin, s.etat = nil, e
    end
    if s.poser_a then
        if s.dues and f and not mission and bosseler(s, f.etat.caisse) then
            return -- les chocs viennent d'être activés : sans attendre la vérification du reste
        end
        if mission or temps < s.poser_a then
            return
        end
        if f and s.essais == 0 and not s.bosses and not s.leger and f.etat.caisse < 0.95 then
            s.bosses, s.dues, s.tours = true, temps, 0
            if bosseler(s, f.etat.caisse) then
                return
            end
        end
        if f == nil or not R.mieux(e, f.etat) or s.essais >= 3 then
            if f and s.bosses then
                e = soigner(s, f.etat, e)
            end
            if f then
                log(string.format("dégâts remis (%d essai(s)) : %s, voulu %s", s.essais, R.texte(e), R.texte(f.etat)))
                noter(s.cle, R.pire(e, f.etat))
            end
            s.poser_a, s.essais, s.etat, s.bosses = nil, 0, e, nil
            return
        end
        s.essais += 1
        s.poser_a = temps + 1
        poser(s.h, f.etat, e)
        return
    end
    if s.dues and not mission then
        if f == nil or R.mieux(e, s.etat) then
            s.dues = nil -- réparée ou oubliée entre-temps
        elseif bosseler(s, f.etat.caisse) then
            return
        end
    end
    if auto and f and R.mieux(e, s.etat) then
        log("réparée par le jeu autour d'une mort : dégâts remis")
        s.poser_a, s.essais = temps, 0
        return
    end
    -- Une pièce changée change la clé : la fiche suit la voiture.
    if dedans and v == s.h then
        local cle = identite(s.h)
        if cle and cle ~= s.cle then
            log("pièces changées : " .. s.cle .. " -> " .. cle)
            local m = fiches[s.cle] ~= nil and fiches[s.cle].marque
            oublier(s.cle)
            a_ecrire = true
            s.cle = cle
            noter(cle, e, m)
        end
    end
    local mieux = R.mieux(e, s.etat)
    if mieux then
        log(string.format("réparée : %s -> %s", R.texte(s.etat), R.texte(e)))
    end
    s.etat = e
    -- En mission, les dégâts ne comptent pas (elle peut être recommencée) ; une réparation, si.
    if not mission then
        -- La carrosserie relue vaut 3 points de plus qu'écrite : sans ça, la fiche remontait à chaque chargement, et avec
        -- elle le nombre de bosses changeait.
        noter(s.cle, if f and not R.mieux(e, f.etat) then R.pire(e, f.etat) else e)
    elseif mieux and f then
        noter(s.cle, { moteur = math.max(e.moteur, f.etat.moteur), caisse = math.max(e.caisse, f.etat.caisse), reservoir = math.max(e.reservoir, f.etat.reservoir), pneus = e.pneus, vitres = e.vitres, portes = e.portes })
    end
end

local chrono = 0.0
vise.on_tick(function(dt: number)
    temps += dt
    chrono += dt
    Bosses.update(dt)
    tenir_noir()
    -- Prête à être frappée : tout de suite, sans attendre le prochain passage.
    if chrono < PAS and not (chrono >= 0.1 and suivie ~= nil and (presse or frappable(suivie))) then
        return
    end
    presse = false
    chrono = 0
    local c = controle
    if c and temps >= c.a then
        controle = nil
        local e = if existe(c.h) then lire(c.h, identite(c.h) or "?") else nil
        log(string.format("essai abîmer : 3 s après %s, réservoir %s, détruite %s", if e then R.texte(e) else "disparue", tostring(if e then sante("PETROL_TANK", c.h) else nil), tostring(vrai("ENTITY::IS_ENTITY_DEAD", "h->b", c.h))))
    end
    suivre_partie()
    if partie == nil then
        return
    end
    local ped = joueur()
    if ped == nil then
        return
    end
    local ok, idx = appel("PLAYER::GET_PLAYER_INDEX", "->i32")
    if vrai("ENTITY::IS_ENTITY_DEAD", "h->b", ped) or (ok and vrai("PLAYER::IS_PLAYER_DEAD", "i32->b", idx)) or vrai("PLAYER::IS_PLAYER_BEING_ARRESTED", "h,b->b", ped, false) then
        if temps >= auto_fin then
            log("mort ou arrestation : toute réparation des prochaines secondes vient du jeu")
        end
        auto_fin = temps + APRES_MORT
        charge_a = temps -- mort ou arrestation : même traitement qu'un chargement, bosses cachées par le noir
        ecrire()
        return
    end
    regarder(ped, en_mission())
    ecrire()
end)

-- ---------------------------------------------------------------------------------------------
-- Actions d'essai (menu de VISE)
-- ---------------------------------------------------------------------------------------------
local function conduite(): (string?, string?)
    local ped = joueur()
    if ped == nil or partie == nil then
        return nil, nil
    end
    local v, dedans = voiture(ped)
    if v == nil or not dedans then
        log("essai : il faut être au volant")
        return nil, nil
    end
    local cle, modele = identite(v)
    return if modele and sur_roues(modele) then v else nil, cle
end
vise.exports.provide("degats.marquer", function(): boolean
    local v, cle = conduite()
    local e = if v and cle then lire(v, cle) else nil
    if v == nil or cle == nil or e == nil then
        return false
    end
    ignorees[cle] = nil
    noter(cle, if fiches[cle] then R.pire(e, fiches[cle].etat) else e, true)
    return true
end)
vise.exports.provide("degats.oublier", function(): boolean
    local _, cle = conduite()
    if cle == nil then
        return false
    end
    oublier(cle)
    a_ecrire, suivie, essayee = true, nil, nil
    ignorees[cle] = true
    log("fiche oubliée : " .. cle)
    return true
end)
vise.exports.provide("degats.abimer", function(): boolean
    local v, cle = conduite()
    local e = if v and cle then lire(v, cle) else nil
    if v == nil or e == nil then
        return false
    end
    local voulu = R.neuf()
    voulu.moteur, voulu.caisse = 0.85, 0.85
    voulu.pneus[0], voulu.vitres[0] = 1, true
    log(string.format("essai abîmer : avant %s, réservoir %s", R.texte(e), tostring(sante("PETROL_TANK", v))))
    poser(v, voulu, e)
    controle = { h = v, a = temps + 3 }
    return true
end)
-- Comme un chargement : le jeu remet la voiture à neuf, le mod la revoit pour la première fois.
vise.exports.provide("degats.simuler", function(): boolean
    local v, cle = conduite()
    local e = if v and cle then lire(v, cle) else nil
    if v == nil or cle == nil or e == nil then
        return false
    end
    essayee, controle, ignorees[cle] = cle, nil, nil
    noter(cle, e)
    log("essai chargement : état avant " .. R.texte(e))
    suivie = nil
    return (appel("VEHICLE::SET_VEHICLE_FIXED", "h->", v))
end)
vise.exports.provide("degats.bosseler", function(): boolean -- les bosses seules, sur la voiture suivie
    local s = suivie
    if s == nil or s.leger or fiches[s.cle] == nil or fiches[s.cle].etat.caisse >= 0.95 or Bosses.actif() then
        return false
    end
    s.dues, s.tours = temps, 0
    return true
end)
vise.exports.provide("degats.reparer", function(): boolean
    local v = conduite()
    return v ~= nil and (appel("VEHICLE::SET_VEHICLE_FIXED", "h->", v))
end)
vise.exports.provide("degats.etat", function(): boolean
    log("fiches : " .. R.ecrire(fiches, ordre))
    local v, cle = conduite()
    local e = if v and cle then lire(v, cle) else nil
    if v and e then
        local _, rangee = appel("PLAYER::_HAS_PLAYER_STORED_CURRENT_VEHICLE", "b->b", false)
        log(string.format("voiture %s : %s, la sienne %s, suivie %s, mission %s", tostring(cle), R.texte(e), tostring(rangee), tostring(suivie ~= nil and suivie.h == v), tostring(en_mission())))
    end
    return true
end)
vise.on_unload(function()
    Bosses.arreter()
    rendre_image()
end)
log("prêt")
