-- the demo voice: a few phrases said by the engine's formant synthesizer
-- (parole_speak): a buzz shaped by the resonances of a vocal tract (the
-- vowels' formants, from Peterson and Barney's averages), noise for the
-- consonants, and an intonation that falls (a statement) or rises (a
-- question). Nobody's recording: rules.
--
-- S.compile(i) gives the targets to send (engine.say), at times from 0,
-- how long it lasts, and what it says (each syllable's vowel onset and
-- pitch, for the tests).

local S = {}

-- vowels: F1 F2 F3 (Hz) and how loud
local VOW = {
  a = { 730, 1090, 2440, 1.0 },   -- father
  ae = { 660, 1720, 2410, 1.0 },  -- cat
  e = { 530, 1840, 2480, 0.95 },  -- bed
  E = { 420, 2000, 2600, 0.95 },  -- (French) et
  i = { 280, 2250, 2890, 1.1 },   -- see
  I = { 390, 1990, 2550, 0.95 },  -- it
  o = { 570, 840, 2410, 0.95 },   -- law
  u = { 310, 870, 2240, 1.05 },   -- too
  U = { 440, 1020, 2240, 0.85 },  -- book
  A = { 640, 1190, 2390, 0.95 },  -- cup
  ["@"] = { 500, 1500, 2500, 0.85 }, -- the
  er = { 490, 1350, 1690, 0.9 },  -- bird
}
local DIPH = { ei = { "e", "I" }, ai = { "a", "I" }, ou = { "o", "U" }, au = { "a", "U" }, oi = { "o", "I" } }

-- consonants: kind, then its numbers
--   stop / vstop   burst centre, its rq, closure (s)
--   fric / vfric   noise centre, rq, level, duration
--   asp            duration
--   nasal, liquid, glide   F1 F2 F3, duration
local CON = {
  p = { "stop", 1100, 1.2, 0.055 }, t = { "stop", 4200, 0.7, 0.05 }, k = { "stop", 2200, 0.6, 0.055 },
  b = { "vstop", 900, 1.2, 0.04 }, d = { "vstop", 3800, 0.8, 0.035 }, g = { "vstop", 2000, 0.7, 0.04 },
  s = { "fric", 6500, 0.55, 0.36, 0.1 }, z = { "vfric", 6000, 0.6, 0.2, 0.08 },
  sh = { "fric", 3000, 0.5, 0.34, 0.1 }, f = { "fric", 5200, 1.4, 0.1, 0.09 },
  v = { "vfric", 4000, 1.4, 0.06, 0.06 }, th = { "fric", 5600, 1.6, 0.07, 0.08 },
  dh = { "vfric", 4500, 1.6, 0.05, 0.05 },
  h = { "asp", 0.07 },
  m = { "nasal", 260, 1100, 2300, 0.07 }, n = { "nasal", 260, 1550, 2500, 0.06 },
  ng = { "nasal", 260, 2100, 2700, 0.07 },
  l = { "liquid", 360, 1000, 2700, 0.06 }, r = { "liquid", 420, 1150, 1600, 0.06 },
  w = { "glide", 300, 700, 2200, 0.05 }, j = { "glide", 280, 2200, 2900, 0.05 },
}

-- syllables apart by spaces, sounds by dots; ' a stressed syllable, " the
-- phrase's accent; a comma, a breath
S.PHRASES = {
  { text = "what a lovely day it is", voice = "low", kind = "statement",
    ph = "'w.A.t @ 'l.A.v l.i \"d.ei I.t I.z" },
  { text = "are you coming to dinner?", voice = "high", kind = "question",
    ph = "a.r j.u 'k.A m.I.ng t.@ \"d.I n.er" },
  { text = "so you say it again and again", voice = "low", kind = "statement",
    ph = "s.ou j.u 's.ei I.t @ 'g.e.n @.n.d @ \"g.e.n" },
  { text = "la la la, I don't know", voice = "high", kind = "statement",
    ph = "'l.a l.a 'l.a , ai 'd.ou.n.t \"n.ou",
    tones = { { 5 }, { 2 }, { 5 }, { 2 }, { 6, 4 }, { 3, -2 } } },
  { text = "ca va, et toi?", voice = "high", kind = "question",
    ph = "s.a 'v.a , E \"t.w.a",
    tones = { { 3 }, { 4, 0 }, { 1 }, { 2, 9 } } },
  { text = "tomorrow we will see the sea", voice = "low", kind = "statement",
    ph = "t.@ 'm.o r.ou w.i w.I.l 's.i dh.@ \"s.i" },
}

local function split(s, sep)
  local out = {}
  for part in (s .. sep):gmatch("(.-)" .. sep:gsub("%p", "%%%0")) do
    if part ~= "" then out[#out + 1] = part end
  end
  return out
end

local function parse(ph)
  local syl = {}
  for _, tok in ipairs(split(ph, " ")) do
    if tok == "," then
      syl[#syl + 1] = { pause = true }
    else
      local stress = 0
      local c = tok:sub(1, 1)
      if c == "'" then stress = 1; tok = tok:sub(2)
      elseif c == '"' then stress = 2; tok = tok:sub(2) end
      local s = { stress = stress, onset = {}, coda = {} }
      for _, p in ipairs(split(tok, ".")) do
        if not s.vowel and (VOW[p] or DIPH[p]) then
          s.vowel = p
        elseif s.vowel then
          s.coda[#s.coda + 1] = p
        else
          s.onset[#s.onset + 1] = p
        end
      end
      assert(s.vowel, "a syllable without a vowel: " .. tok)
      syl[#syl + 1] = s
    end
  end
  return syl
end

S.parse = parse

local function vowel_targets(v)
  if DIPH[v] then return VOW[DIPH[v][1]], VOW[DIPH[v][2]] end
  return VOW[v], nil
end

-- the phrase i as targets in time: { t, f0, f1, f2, f3, av, ah, an, nf, nrq, flag }
function S.compile(i)
  local P = S.PHRASES[i]
  local high = P.voice == "high"
  local fk = high and 1.16 or 1.0
  local base = high and 196 or 108
  local question = P.kind == "question"
  local syl = parse(P.ph)
  local n, nuc = 0, nil
  for _, s in ipairs(syl) do
    if not s.pause then
      n = n + 1
      if s.stress == 2 then nuc = n end
    end
  end
  nuc = nuc or n

  -- each syllable's pitch: a line that declines (a statement) or stays (a
  -- question), the stressed syllables raised, the accent falling (a
  -- statement) or rising (a question), what follows it low or high
  local k = 0
  for _, s in ipairs(syl) do
    if not s.pause then
      k = k + 1
      local x = (k - 1) / math.max(1, n - 1)
      local decl = question and (1 - x) or (2.5 - 4.5 * x)
      local a = (s.stress == 1) and 2.5 or 0
      local st0, st1 = decl + a, decl + a
      if k == nuc then
        if question then st0, st1 = decl + 1.5, decl + 7 else st0, st1 = decl + 4.5, decl + 0.5 end
      elseif k > nuc then
        if question then st0, st1 = decl + 8, decl + 9.5 else st0, st1 = decl - 2.5, decl - 3.5 end
      end
      if P.tones and P.tones[k] then st0 = P.tones[k][1]; st1 = P.tones[k][2] or st0 end
      -- a little unevenness, always the same
      local j = math.sin(k * 12.9898 + i * 78.233) * 0.25
      s.st0, s.st1 = st0 + j, st1 + j
      s.last = (k == n)
    end
  end

  local ev = {}
  local cur = { f0 = base, f1 = 500 * fk, f2 = 1500 * fk, f3 = 2500 * fk, av = 0, ah = 0, an = 0, nf = 5000, nrq = 0.6, flag = 0.04 }
  local function emit(t, ch)
    for kk, vv in pairs(ch) do cur[kk] = vv end
    ev[#ev + 1] = { t, cur.f0, cur.f1, cur.f2, cur.f3, cur.av, cur.ah, cur.an, cur.nf, cur.nrq, cur.flag, #ev + 1 }
  end
  local function hz(st) return base * 2 ^ (st / 12) end

  local t = 0.05
  local truth = {}
  local function consonant(c, nextv, coda)
    local d = CON[c]
    assert(d, "unknown sound " .. tostring(c))
    local kind = d[1]
    local tf = nextv or { cur.f1 / fk, cur.f2 / fk, cur.f3 / fk }
    if kind == "stop" then
      emit(t, { av = 0, ah = 0, an = 0, flag = 0.03 })
      t = t + d[4]
      emit(t, { an = coda and 0.25 or 0.45, nf = d[2], nrq = d[3] })
      emit(t + 0.012, { an = coda and 0.05 or 0.12, ah = coda and 0 or 0.08, nf = d[2] * 0.8, nrq = 1.2 })
      t = t + (coda and 0.03 or 0.035)
      emit(t, { an = 0, ah = 0 })
    elseif kind == "vstop" then
      emit(t, { av = 0.15, ah = 0, an = 0, f1 = 200 * fk, flag = 0.02 })
      t = t + d[4]
      emit(t, { av = 0.2, an = 0.2, nf = d[2], nrq = d[3], f1 = tf[1] * fk, f2 = tf[2] * fk, f3 = tf[3] * fk, flag = 0.03 })
      t = t + 0.015
      emit(t, { an = 0 })
    elseif kind == "fric" or kind == "vfric" then
      emit(t, { an = d[4], nf = d[2], nrq = d[3], av = (kind == "vfric") and 0.25 or 0, ah = 0,
        f1 = tf[1] * fk, f2 = tf[2] * fk, f3 = tf[3] * fk, flag = 0.04 })
      t = t + d[5]
      emit(t, { an = 0 })
    elseif kind == "asp" then
      emit(t, { av = 0, an = 0, ah = 0.3, f1 = tf[1] * fk, f2 = tf[2] * fk, f3 = tf[3] * fk, flag = 0.01 })
      t = t + d[2]
    else
      -- nasal, liquid, glide: voiced, with their own resonances
      emit(t, { av = (kind == "nasal") and 0.3 or ((kind == "liquid") and 0.42 or 0.45), an = 0, ah = 0,
        f1 = d[2] * fk, f2 = d[3] * fk, f3 = d[4] * fk, flag = (kind == "nasal") and 0.015 or 0.02 })
      t = t + d[5]
    end
  end

  local open = false   -- the last syllable ended on its vowel
  for _, s in ipairs(syl) do
    if s.pause then
      emit(t, { av = 0, ah = 0, an = 0 })
      t = t + 0.22
      open = false
    else
      local v1, v2 = vowel_targets(s.vowel)
      -- a vowel after a vowel: the voice dips between them (a soft glottal stop)
      if open and #s.onset == 0 then
        emit(t, { av = 0.1, flag = 0.03 })
        t = t + 0.05
      end
      open = #s.coda == 0
      for _, c in ipairs(s.onset) do consonant(c, v1, false) end
      local vd = (s.stress == 2) and 0.17 or ((s.stress == 1) and 0.13 or 0.1)
      if v2 then vd = vd + 0.05 end
      if s.last then vd = vd * 1.4 end
      local loud = v1[4] * ((s.stress > 0) and 1 or 0.85)
      truth[#truth + 1] = { t = t, f0 = hz(s.st0), f1 = hz(s.st1), stress = s.stress, dur = vd }
      emit(t, { f0 = hz(s.st0), f1 = v1[1] * fk, f2 = v1[2] * fk, f3 = v1[3] * fk, av = loud, ah = 0.01, an = 0, flag = 0.035 })
      if v2 then emit(t + vd * 0.5, { f1 = v2[1] * fk, f2 = v2[2] * fk, f3 = v2[3] * fk, flag = 0.07 }) end
      if math.abs(s.st1 - s.st0) > 0.01 then emit(t + vd * 0.55, { f0 = hz(s.st1) }) end
      t = t + vd
      for _, c in ipairs(s.coda) do consonant(c, nil, true) end
    end
  end
  emit(t, { av = 0, ah = 0, an = 0 })
  t = t + 0.05
  -- (each event is the whole state: at the same time, the last one made wins)
  table.sort(ev, function(a, b) if a[1] ~= b[1] then return a[1] < b[1] end return a[12] < b[12] end)
  return ev, t, truth
end

return S
