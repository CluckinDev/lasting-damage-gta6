--!strict
-- Règles des dégâts gardés : comparer, réunir, limiter, écrire et relire. Aucun appel au jeu ici.
export type Etat = { moteur: number, caisse: number, reservoir: number, pneus: { [number]: number }, vitres: { [number]: boolean }, portes: { [number]: boolean } }
export type Fiche = { etat: Etat, marque: boolean }

local R = {}

R.PLANCHER_MOTEUR = 0.6 -- de quoi rejoindre un garage sans risquer le feu (voiture explosée à l'essai du 28/12)
R.PLANCHER_RESERVOIR = 0.7 -- plus bas, il pourrait fuir ou prendre feu
R.MARGE = 0.02
R.MAX = 24 -- voitures retenues par partie

function R.neuf(): Etat
    return { moteur = 1, caisse = 1, reservoir = 1, pneus = {}, vitres = {}, portes = {} }
end

function R.est_neuf(e: Etat): boolean
    return e.moteur >= 1 - R.MARGE and e.caisse >= 1 - R.MARGE and e.reservoir >= 1 - R.MARGE and next(e.pneus) == nil and next(e.vitres) == nil and next(e.portes) == nil
end

-- Vrai si `a` est en meilleur état que `b` sur un point au moins.
function R.mieux(a: Etat, b: Etat): boolean
    if a.moteur > b.moteur + R.MARGE or a.caisse > b.caisse + 0.05 or a.reservoir > b.reservoir + R.MARGE then
        return true
    end
    for i, n in b.pneus do
        if (a.pneus[i] or 0) < n then
            return true
        end
    end
    for i in b.vitres do
        if not a.vitres[i] then
            return true
        end
    end
    for i in b.portes do
        if not a.portes[i] then
            return true
        end
    end
    return false
end

-- Le pire des deux, point par point.
function R.pire(a: Etat, b: Etat): Etat
    local r: Etat = { moteur = math.min(a.moteur, b.moteur), caisse = math.min(a.caisse, b.caisse), reservoir = math.min(a.reservoir, b.reservoir), pneus = table.clone(a.pneus), vitres = table.clone(a.vitres), portes = table.clone(a.portes) }
    for i, n in b.pneus do
        r.pneus[i] = math.max(r.pneus[i] or 0, n)
    end
    for i in b.vitres do
        r.vitres[i] = true
    end
    for i in b.portes do
        r.portes[i] = true
    end
    return r
end

-- Ce qui est gardé reste roulable, même après une épave.
function R.limiter(e: Etat): Etat
    local r = R.pire(e, R.neuf())
    r.moteur = math.max(r.moteur, R.PLANCHER_MOTEUR)
    r.reservoir = math.max(r.reservoir, R.PLANCHER_RESERVOIR)
    r.caisse = math.max(r.caisse, 0)
    return r
end

local function masque(t: { [number]: any }, garder: (any) -> boolean): number
    local n = 0
    for i, v in t do
        if garder(v) then
            n += 2 ^ i
        end
    end
    return n
end

function R.texte(e: Etat): string
    return string.format("%d:%d:%d:%x:%x:%x:%x", math.floor(e.moteur * 100 + 0.5), math.floor(e.caisse * 100 + 0.5), math.floor(e.reservoir * 100 + 0.5),
        masque(e.pneus, function(v) return v == 1 end), masque(e.pneus, function(v) return v == 2 end),
        masque(e.vitres, function(v) return v end), masque(e.portes, function(v) return v end))
end

function R.ecrire(fiches: { [string]: Fiche }, ordre: { string }): string
    local l = { "1" }
    for _, cle in ordre do
        local f = fiches[cle]
        if f then
            table.insert(l, cle .. ":" .. (if f.marque then "m" else "-") .. ":" .. R.texte(f.etat))
        end
    end
    return table.concat(l, ";")
end

local function bits(t: { [number]: any }, hexa: string, v: any)
    local n = tonumber(hexa, 16) or 0
    for i = 0, 15 do
        if bit32.extract(n, i) == 1 then
            t[i] = v
        end
    end
end

function R.lire(texte: any): ({ [string]: Fiche }, { string })
    local fiches: { [string]: Fiche }, ordre: { string } = {}, {}
    if type(texte) ~= "string" or string.sub(texte, 1, 1) ~= "1" then
        return fiches, ordre
    end
    for bloc in string.gmatch(texte, "[^;]+") do
        local cle, m, a, b, c, p1, p2, v, d = string.match(bloc, "^([%w%.]+):([m%-]):(%d+):(%d+):(%d+):(%x+):(%x+):(%x+):(%x+)$")
        if cle and fiches[cle] == nil and #ordre < R.MAX then
            local e = R.neuf()
            e.moteur, e.caisse, e.reservoir = math.min(tonumber(a) :: number, 100) / 100, math.min(tonumber(b) :: number, 100) / 100, math.min(tonumber(c) :: number, 100) / 100
            bits(e.pneus, p1, 1)
            bits(e.pneus, p2, 2)
            bits(e.vitres, v, true)
            bits(e.portes, d, true)
            fiches[cle] = { etat = e, marque = m == "m" }
            table.insert(ordre, cle)
        end
    end
    return fiches, ordre
end

-- Empreinte d'une liste de pièces, dans n'importe quel ordre.
function R.empreinte(l: { number }): string
    table.sort(l)
    local h = 5381
    for _, n in l do
        h = (h * 33 + n) % 4294967296
    end
    return string.format("%08x", h)
end

return R
