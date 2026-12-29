--!strict
-- Bosses approchantes : un bloc de béton invisible frappe la voiture arrêtée, comme le font les armes lancées de Weapon Throw.
-- Un seul bloc pour toutes les frappes, retiré à la fin. Les endroits dépendent de la voiture : toujours les mêmes pour elle.
local B = {}
local AUCUN = string.rep("\0", 16)
local BLOC = vise.mm3_64("prop_am_breezeblock_01a")

type Travail = { v: string, coups: { { number } }, i: number, t: number, etape: string, bloc: string?, x: number, y: number, z: number, pres: number?, rate: number, avant: number, refaits: { [number]: boolean }, force: number, masse: number, min: number, vite: number, sante: number, def: number, releve: { string }, touche: boolean, touches: number, frappes: number, fini: (string, number) -> () }
local travail: Travail? = nil
local perdus: { { x: number, y: number, z: number, t: number } } = {} -- blocs arrivés trop tard : à retirer quand même

local function appel(n: string, s: string, ...: any): (any, any, any)
    local ok, a, b, c = pcall(vise.native.call, n, s, ...)
    if ok then
        return a, b, c
    end
    return nil, nil, nil
end
local function existe(h: any): boolean
    return type(h) == "string" and h ~= AUCUN and appel("ENTITY::DOES_ENTITY_EXIST", "h->b", h) == true
end
local function place(h: string): (number?, number, number)
    local x, y, z = appel("ENTITY::GET_ENTITY_COORDS", "h,b->v3", h, true)
    return x, y or 0, z or 0
end
local function trouver(x: number, y: number, z: number, r: number): string?
    for _, m in { true, false } do
        local h = appel("OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", x, y, z, r, BLOC, 0, m)
        if existe(h) then
            return h
        end
    end
    return nil
end
local function retirer(h: string?)
    if h and existe(h) then
        appel("ENTITY::DELETE_ENTITY", "buf->", buffer.fromstring(h))
    end
end
local function vitesse(h: string, x: number, y: number, z: number)
    appel("ENTITY::SET_ENTITY_VELOCITY", "h,v3->", h, x, y, z)
end

-- Endroits, dans le repère de la voiture : { côté (-1..1), long (-1..1), hauteur (0..1), direction du coup x, y, z }.
-- Le capot d'abord : c'est ce qu'on voit. Même ordre, même force, même position du bloc à chaque fois.
local ENDROITS = {
    { 0.35, 0.68, 0.5, 0, 0, -1 }, { 0.6, 1, 0.45, 0, -1, 0 }, { -0.35, 0.78, 0.5, 0, 0, -1 }, { -0.7, -1, 0.45, 0, 1, 0 },
    { -1, 0.55, 0.45, 1, 0, 0 }, { 1, -0.6, 0.45, -1, 0, 0 }, { -0.5, 1, 0.45, 0, -1, 0 }, { 1, 0.6, 0.45, -1, 0, 0 },
    { 0.5, -1, 0.45, 0, 1, 0 }, { -1, -0.55, 0.45, 1, 0, 0 }, { 0, 0.72, 0.5, 0, 0, -1 }, { 1, 0.05, 0.45, -1, 0, 0 },
    { -1, 0.05, 0.45, 1, 0, 0 }, { 0, -1, 0.45, 0, 1, 0 },
}

-- Le vrai bloc est trop léger pour plier de la tôle (28/12 : 12 coups à 20-30 m/s sans effet). -1 : réglage laissé tel quel.
local function alourdir(w: Travail, h: string)
    appel("OBJECT::SET_OBJECT_PHYSICS_PARAMS", "h,f32,f32,v3,v3,f32,f32,f32->", h, w.masse, -1.0, -1.0, -1.0, -1.0, -1.0, -1.0, -1.0, -1.0, -1.0, -1.0)
end

-- Réglé à l'image le 28/12 : à 22 m/s, des éraflures au mieux ; il faut une vitesse très haute pour plier la tôle. Les
-- chiffres du jeu (santé, déformation) ne bougent pas, même quand elle est pliée : ne pas s'y fier.
local FORCE, SOUPLESSE, FOIS, DEPART = 140, 6.0, 2, 1.2

function B.actif(): boolean
    return travail ~= nil
end

function B.deformation(v: string): number
    local n = appel("VEHICLE::_GET_VEHICLE_PERMANENT_DEFORMATION", "h->f32", v)
    return if type(n) == "number" then n else 0
end

-- caisse : 1 = neuve. Rend faux si rien n'a pu commencer.
function B.lancer(v: string, caisse: number, fini: (string, number) -> ()): (boolean, string)
    if travail then
        return false, "déjà en cours"
    end
    local modele = appel("ENTITY::GET_ENTITY_MODEL", "h->u64", v)
    local a, b = buffer.create(16), buffer.create(16)
    if type(modele) ~= "string" or not pcall(vise.native.call, "MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", modele, a, b) then
        return false, "dimensions illisibles"
    end
    local note = ""
    local x0, y0, z0, x1, y1, z1 = buffer.readf32(a, 0), buffer.readf32(a, 4), buffer.readf32(a, 8), buffer.readf32(b, 0), buffer.readf32(b, 4), buffer.readf32(b, 8)
    if not (x1 - x0 > 0.4 and x1 - x0 < 6 and y1 - y0 > 1 and y1 - y0 < 20 and z1 - z0 > 0.4 and z1 - z0 < 6) then
        local lu = string.format("dimensions lues %.2f/%.2f/%.2f %.2f/%.2f/%.2f", x0, y0, z0, x1, y1, z1)
        x0, y0, z0, x1, y1, z1 = -0.95, -2.3, -0.6, 0.95, 2.3, 0.8 -- une voiture moyenne
        note = lu .. " ; "
    end
    local coups = {}
    for i = 1, math.clamp(4 + math.floor((1 - caisse) * 25), 5, 10) do -- au-delà, ça ne tient plus dans l'écran noir
        local e = ENDROITS[i]
        table.insert(coups, { (x0 + x1) / 2 + e[1] * (x1 - x0) / 2 * 0.95, (y0 + y1) / 2 + e[2] * (y1 - y0) / 2 * 0.95, z0 + (z1 - z0) * e[3], e[4], e[5], e[6] })
    end
    local x, y, z = place(v)
    if x == nil or trouver(x, y, z + 30, 3) then
        return false, "un bloc est déjà là"
    end
    local ok, rendu = pcall(vise.native.call, "VISE::_CREATE_OBJECT", "u64,v3,b->i32", BLOC, x, y, z + 30, true)
    if not ok then
        return false, "création refusée : " .. tostring(rendu)
    end
    note ..= "création " .. tostring(rendu) -- zéro n'est pas un refus : on attend le bloc 2 secondes
    appel("VEHICLE::_SET_VEHICLE_DEFORMATION_SCALE", "h,f32->", v, SOUPLESSE)
    travail = { v = v, coups = coups, i = 1, t = 0, etape = "attente", x = x, y = y, z = z + 30, rate = 0, avant = 0, refaits = {}, force = FORCE, masse = 400, min = 99, vite = 0, sante = 0, def = 0, releve = {}, touche = false, touches = 0, frappes = 0, fini = fini }
    return true, note
end

local function finir(w: Travail, comment: string)
    retirer(w.bloc)
    if w.bloc == nil then
        table.insert(perdus, { x = w.x, y = w.y, z = w.z, t = 0 })
    end
    if existe(w.v) then
        appel("VEHICLE::_SET_VEHICLE_DEFORMATION_SCALE", "h,f32->", w.v, 1.0)
    end
    travail = nil
    for i = 1, #w.releve, 9 do -- le journal coupe les lignes longues
        vise.log("degats: coups (n°:approche/vitesse/choc/santé perdue) : " .. table.concat(w.releve, " ", i, math.min(i + 8, #w.releve)))
    end
    w.fini(comment, w.touches)
end

function B.arreter()
    if travail then
        finir(travail, "arrêtées")
    end
end

function B.update(dt: number) -- à chaque image
    for i = #perdus, 1, -1 do
        local p = perdus[i]
        p.t += dt
        local h = trouver(p.x, p.y, p.z, 1.5)
        if h or p.t > 20 then
            retirer(h)
            table.remove(perdus, i)
        end
    end
    local w = travail
    if w == nil then
        return
    end
    w.t += dt
    if not existe(w.v) then
        finir(w, "la voiture est partie")
        return
    end
    if w.etape == "attente" then
        local h = trouver(w.x, w.y, w.z, 1.5)
        if h then
            w.bloc, w.etape, w.t = h, "caché", 0
            appel("ENTITY::SET_ENTITY_VISIBLE", "h,b->", h, false)
            appel("PHYSICS::SET_DISABLE_BREAKING", "h,b->", h, true)
            appel("PHYSICS::SET_DISABLE_FRAG_DAMAGE", "h,b->", h, true)
            appel("ENTITY::SET_ENTITY_DYNAMIC", "h,b->", h, true)
            appel("PHYSICS::ACTIVATE_PHYSICS", "h->", h)
        elseif w.t > 2 then
            finir(w, "bloc jamais arrivé")
        end
        return
    end
    local h = w.bloc
    if h == nil or not existe(h) then
        finir(w, string.format("bloc brisé au coup %d", w.i))
        return
    end
    local c = w.coups[w.i]
    local x, y, z = appel("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", w.v, c[1], c[2], c[3])
    local ax, ay, az = appel("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", w.v, c[1] - c[4] * DEPART, c[2] - c[5] * DEPART, c[3] - c[6] * DEPART)
    if type(x) ~= "number" or type(ax) ~= "number" then
        finir(w, "endroit illisible")
        return
    end
    if w.etape == "caché" then
        if w.frappes == 0 and w.t < 0.06 then -- caché dès l'image suivante ; ensuite il le reste
            return
        elseif appel("ENTITY::IS_ENTITY_VISIBLE", "h->b", h) == true then
            finir(w, "le bloc n'a pas pu être caché")
            return
        end
        -- Vous êtes à pied juste là : pas de coup à cet endroit. (Couper les chocs entre vous et le bloc n'est plus fait : au
        -- vrai chargement du 28/12, à pied, le bloc traversait la voiture ; la cause n'est pas prouvée.)
        local ped = appel("PLAYER::PLAYER_PED_ID", "->h")
        if existe(ped) and appel("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, false, false, false) == false then
            local px, py = place(ped)
            if px and (px - ax) ^ 2 + (py - ay) ^ 2 < (if c[6] ~= 0 then 1.0 else 1.4) ^ 2 then
                w.i, w.rate = w.i + 1, 0
                table.insert(w.releve, "vous")
                if w.i > #w.coups then
                    finir(w, "vous étiez trop près")
                end
                return
            end
        end
        appel("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", h, ax, ay, az, false, false, false, 0.0)
        -- Toujours présenté pareil à la voiture, quel que soit le sens où elle est garée et le rebond d'avant.
        appel("ENTITY::SET_ENTITY_ROTATION", "h,v3,i32,b->", h, 0.0, 0.0, 0.0, 2, true)
        appel("ENTITY::SET_ENTITY_HEADING", "h,f32->", h, (appel("ENTITY::GET_ENTITY_HEADING", "h->f32", w.v) or 0) + 0.6)
        appel("ENTITY::SET_ENTITY_ANGULAR_VELOCITY", "h,v3->", h, 0.0, 0.0, 0.0)
        alourdir(w, h)
        appel("PHYSICS::ACTIVATE_PHYSICS", "h->", h)
        appel("PHYSICS::ACTIVATE_PHYSICS", "h->", w.v) -- une voiture garée dort
        w.etape, w.t, w.pres, w.min, w.vite, w.touche = "coup", 0, nil, 99, 0, false
        -- Les coups ne doivent ni l'enflammer ni la détruire : la fiche remet les bons chiffres à la fin.
        if w.touches > 0 and (appel("VEHICLE::GET_VEHICLE_ENGINE_HEALTH", "h->f32", w.v) or 1) < 0.7 then
            appel("VEHICLE::SET_VEHICLE_ENGINE_HEALTH", "h,f32->", w.v, 1.0)
        end
        if w.touches > 0 and (appel("VEHICLE::GET_VEHICLE_BODY_HEALTH", "h->f32", w.v) or 1) < 0.6 then
            appel("VEHICLE::SET_VEHICLE_BODY_HEALTH", "h,f32->", w.v, 1.0)
        end
        w.sante, w.def = appel("VEHICLE::GET_VEHICLE_BODY_HEALTH", "h->f32", w.v) or 0, B.deformation(w.v)
    end
    local bx, by, bz = place(h)
    if w.t > 0 and w.pres == nil and appel("ENTITY::HAS_ENTITY_COLLIDED_WITH_ANYTHING", "h->b", h) == true then
        w.touche, w.pres = true, w.t
    end
    if bx and (w.pres == nil or w.t - w.pres < 0.03) then -- on pousse jusqu'au choc, et juste un peu après
        local loin = math.max(math.sqrt((x - bx) ^ 2 + (y - by) ^ 2 + (z - bz) ^ 2), 0.01)
        w.min = math.min(w.min, loin)
        vitesse(h, (x - bx) / loin * w.force, (y - by) / loin * w.force, (z - bz) / loin * w.force)
    end
    local ux, uy, uz = appel("ENTITY::GET_ENTITY_VELOCITY", "h,i32->v3", h, -1)
    if type(ux) == "number" then
        w.vite = math.max(w.vite, math.sqrt(ux ^ 2 + uy ^ 2 + uz ^ 2))
    end
    appel("GRAPHICS::REMOVE_PARTICLE_FX_IN_RANGE", "v3,f32->", x, y, z, 0.6)
    if (w.pres and w.t - w.pres > 0.04) or w.t > 0.2 then
        local sante, def = appel("VEHICLE::GET_VEHICLE_BODY_HEALTH", "h->f32", w.v) or 0, B.deformation(w.v)
        w.frappes += 1
        w.touches += if w.touche then 1 else 0
        table.insert(w.releve, string.format("%d:%.2fm/%.0f/%s/%.3f", w.i, w.min, w.vite, if w.touche then "choc" else "rien", w.sante - sante))
        vitesse(w.v, 0, 0, 0) -- la voiture reste sur place
        if (appel("VEHICLE::GET_VEHICLE_ENGINE_HEALTH", "h->f32", w.v) or 1) < 0.35 then
            finir(w, "moteur trop touché, arrêt au coup " .. w.i)
            return
        end
        if w.frappes == 3 and w.touches == 0 then
            finir(w, "le bloc traverse la voiture")
            return
        end
        w.rate += 1
        if w.rate >= FOIS then
            -- Aucun choc à cet endroit (la voiture vient d'apparaître) : il est refait une fois, à la fin.
            if w.touches == w.avant and w.touches > 0 and not w.refaits[w.i] then
                table.insert(w.coups, c)
                w.refaits[#w.coups] = true
            end
            w.avant = w.touches
            w.i, w.rate = w.i + 1, 0
        end
        if w.i > #w.coups then
            finir(w, string.format("%d coups dont %d chocs", w.frappes, w.touches))
        else
            w.etape, w.t = "caché", 0
        end
    end
end

return B
