-- the harmony: from the syllables' pitches, a melody in a key, chords
-- under it, a bass and a rhythm; and the arrangement the script plays.
--
-- The tuning follows the voice: the instruments are moved (up to half a
-- semitone) so that the scale sits where the voice's pitches cluster
-- (their circular mean on the semitones), then each syllable is one note:
-- its pitch, the contour scaled around its median if asked, snapped to
-- the scale. The key comes from those notes (Krumhansl and Kessler's
-- profiles, the key that correlates best; a phrase that ends on a note
-- leans to it as its tonic). The chords are chosen bar by bar (half bars
-- in a one-bar loop) to hold the melody's notes, weighted by how long and
-- how strong each is, with the usual pulls between tonic, subdominant and
-- dominant, around the loop; a phrase that falls at its end comes home
-- (I), one that rises (a question) stays open (V).

local H = {}

H.NOTES = { "C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B" }
H.SCALES = {
  { id = "auto", name = "from the voice" },
  { id = "major", name = "major" },
  { id = "minor", name = "minor" },
  { id = "penta", name = "pentatonic" },
  { id = "dorian", name = "dorian" },
}
local MAJ = { 0, 2, 4, 5, 7, 9, 11 }
local MIN = { 0, 2, 3, 5, 7, 8, 10 }
local DOR = { 0, 2, 3, 5, 7, 9, 10 }
local PMAJ = { 0, 2, 4, 7, 9 }
local PMIN = { 0, 3, 5, 7, 10 }
local KK_MAJ = { 6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88 }
local KK_MIN = { 6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17 }

-- instruments: their name, where their melody sits (MIDI), how early a
-- note starts to sound with the syllable (a bow, a breath take time)
H.INST = {
  { name = "vibraphone", center = 72, lead = 0.004 },
  { name = "strings", center = 69, lead = 0.05 },
  { name = "piano", center = 69, lead = 0.004 },
  { name = "reed", center = 67, lead = 0.03 },
}
H.CHORDS = { "pad", "e-piano", "harmonium" }
H.DRUMS = { "with the words", "backbeat" }

function H.midi(hz) return 69 + 12 * math.log(hz / 440) / math.log(2) end
function H.hz(m) return 440 * 2 ^ ((m - 69) / 12) end

local function median(list)
  if #list == 0 then return nil end
  local s = {}
  for i, v in ipairs(list) do s[i] = v end
  table.sort(s)
  local m = #s // 2
  if #s % 2 == 1 then return s[m + 1] end
  return (s[m] + s[m + 1]) / 2
end

-- where the voice's pitches sit between the semitones (-0.5 .. 0.5)
function H.tuning(ms, ws)
  local C, S = 0, 0
  for i, m in ipairs(ms) do
    local a = 2 * math.pi * m
    C = C + (ws[i] or 1) * math.cos(a)
    S = S + (ws[i] or 1) * math.sin(a)
  end
  if C == 0 and S == 0 then return 0 end
  return math.atan(S, C) / (2 * math.pi)
end

local function corr(a, b)
  local ma, mb = 0, 0
  for i = 1, 12 do ma = ma + a[i]; mb = mb + b[i] end
  ma, mb = ma / 12, mb / 12
  local sab, saa, sbb = 0, 0, 0
  for i = 1, 12 do
    local x, y = a[i] - ma, b[i] - mb
    sab = sab + x * y; saa = saa + x * x; sbb = sbb + y * y
  end
  if saa <= 0 or sbb <= 0 then return 0 end
  return sab / math.sqrt(saa * sbb)
end

-- the key of notes (MIDI, near whole), weights: root 0-11, "major"/"minor"
function H.key(ns, ws)
  local h = {}
  for i = 1, 12 do h[i] = 0 end
  for i, n in ipairs(ns) do
    local pc = math.floor(n + 0.5) % 12
    h[pc + 1] = h[pc + 1] + (ws[i] or 1)
  end
  local last = #ns > 0 and (math.floor(ns[#ns] + 0.5) % 12) or nil
  local best, br, bm = -math.huge, 0, "major"
  for r = 0, 11 do
    for _, mode in ipairs({ "major", "minor" }) do
      local prof = (mode == "major") and KK_MAJ or KK_MIN
      local rot = {}
      for i = 0, 11 do rot[(i + r) % 12 + 1] = prof[i + 1] end
      local c = corr(h, rot)
      if last == r then c = c + 0.15 end
      if mode == "major" then c = c + 0.01 end
      if c > best then best, br, bm = c, r, mode end
    end
  end
  return br, bm
end

-- the scale's intervals, and the seven-note scale it belongs to
function H.scale(id, mode)
  if id == "major" then return MAJ, MAJ end
  if id == "minor" then return MIN, MIN end
  if id == "dorian" then return DOR, DOR end
  if id == "penta" then
    if mode == "minor" then return PMIN, MIN end
    return PMAJ, MAJ
  end
  if mode == "minor" then return MIN, MIN end
  return MAJ, MAJ
end

-- the scale's note nearest m (ties: towards prev)
function H.snap(m, root, iv, prev)
  local best, bd = nil, math.huge
  local o0 = math.floor((m - root) / 12)
  for o = o0 - 1, o0 + 1 do
    for _, x in ipairs(iv) do
      local n = root + 12 * o + x
      local dd = math.abs(n - m)
      if prev and math.abs(dd - bd) < 1e-6 then
        if math.abs(n - prev) < math.abs(best - prev) then best = n end
      elseif dd < bd then
        best, bd = n, dd
      end
    end
  end
  return best
end

-- a note's place on the staff: its degree in the seven-note scale, by octave
function H.step(n, root, parent)
  local rel = n - root
  local o = math.floor(rel / 12)
  local pc = rel % 12
  local best, bd = 1, 99
  for d, x in ipairs(parent) do
    local dd = math.abs(x - pc)
    if dd < bd then best, bd = d, dd end
  end
  return o * 7 + best - 1
end

-- the chord on degree d of a seven-note scale: its pitch classes from its
-- root (3 or 4 of them) and its name
local function chord_of(root, parent, d, sevenths, major_v)
  local pcs = {}
  local n = sevenths and 4 or 3
  for k = 0, n - 1 do
    local i = (d - 1 + 2 * k) % 7 + 1
    local oct = ((d - 1 + 2 * k) >= 7) and 12 or 0
    pcs[#pcs + 1] = parent[i] + oct
  end
  if major_v then pcs[2] = pcs[1] + 4 end
  local third, fifth = pcs[2] - pcs[1], pcs[3] - pcs[1]
  local q
  if sevenths then
    local sev = pcs[4] - pcs[1]
    if third == 4 and sev == 11 then q = "maj7"
    elseif third == 4 then q = "7"
    elseif fifth == 6 then q = "m7b5"
    else q = "m7" end
  else
    q = (third == 4) and "" or ((fifth == 6) and "dim" or "m")
  end
  local r = (root + parent[d]) % 12
  return { pcs = pcs, name = H.NOTES[r + 1] .. q, root = r, deg = d, dim = (fifth == 6) }
end
H.chord_of = chord_of

-- tonic, subdominant, dominant
local FUN = { 1, 2, 1, 2, 3, 1, 3 }
local PULL = {
  { 0.2, 0.35, 0.25 },   -- from a tonic
  { 0.25, 0.15, 0.45 },  -- from a subdominant
  { 0.6, 0.1, 0.1 },     -- from a dominant
}
local function trans(a, b)
  if a == b then return math.log(0.22) end
  return math.log(PULL[FUN[a]][FUN[b]])
end

-- the chords: slots of the loop, each with the melody's notes in it
function H.chords(slots, root, parent, opts)
  local mode = opts.mode
  local cands = {}
  for d = 1, 7 do
    local c = chord_of(root, parent, d, opts.sevenths, false)
    if not c.dim then cands[#cands + 1] = c end
  end
  local ns = #slots
  -- how well each chord holds each slot
  local fit = {}
  for s = 1, ns do
    fit[s] = {}
    local has_b7 = false
    for _, nt in ipairs(slots[s]) do
      if (nt.n - root) % 12 == 10 then has_b7 = true end
    end
    for ci, c in ipairs(cands) do
      local cc = c
      if mode == "minor" and c.deg == 5 and not has_b7 then
        cc = chord_of(root, parent, 5, opts.sevenths, true)
      end
      local f = 0
      for _, nt in ipairs(slots[s]) do
        local pc = (nt.n - cc.root) % 12
        local inside = 0
        for k, x in ipairs(cc.pcs) do
          if (x - cc.pcs[1]) % 12 == pc then inside = (k == 4) and 0.8 or 1 end
        end
        f = f + nt.wt * ((inside > 0) and inside or -0.5)
      end
      fit[s][ci] = { f = f, c = cc }
    end
  end
  local nc = #cands
  local bestsc, bestseq = -math.huge, nil
  for first = 1, nc do
    local dp, back = {}, {}
    dp[1] = {}
    for ci = 1, nc do dp[1][ci] = (ci == first) and fit[1][ci].f or -math.huge end
    for s = 2, ns do
      dp[s], back[s] = {}, {}
      for ci = 1, nc do
        local b, bi = -math.huge, 1
        for pj = 1, nc do
          local v = dp[s - 1][pj] + 0.6 * trans(cands[pj].deg, cands[ci].deg)
          if v > b then b, bi = v, pj end
        end
        dp[s][ci] = b + fit[s][ci].f
        back[s][ci] = bi
      end
    end
    for ci = 1, nc do
      local sc = dp[ns][ci]
      if ns > 1 then sc = sc + 0.6 * trans(cands[ci].deg, cands[first].deg) end
      local fd = cands[first].deg
      if fd == 1 then sc = sc + 0.4 elseif fd == 6 or fd == 4 then sc = sc + 0.15 end
      if ns >= 2 then
        local ld = cands[ci].deg
        if opts.rising and ld == 5 then sc = sc + 0.4 end
        if (not opts.rising) and ld == 1 then sc = sc + 0.3 end
      end
      if sc > bestsc then
        bestsc = sc
        local seq = { [ns] = ci }
        for s = ns, 2, -1 do seq[s - 1] = back[s][seq[s]] end
        bestseq = seq
      end
    end
  end
  local out = {}
  for s = 1, ns do out[s] = fit[s][bestseq[s]].c end
  return out
end

-- the chord's notes, under top, moving as little as they can
function H.voice(c, top, prev)
  local n = #c.pcs
  local best, bc = nil, math.huge
  for inv = 0, n - 1 do
    local pcs = {}
    for k = 1, n do
      local i = (inv + k - 1) % n + 1
      pcs[k] = c.root + c.pcs[i] - c.pcs[1] + ((inv + k - 1 >= n) and 12 or 0)
    end
    -- the highest placement whose top is under `top`
    local shift = math.floor((top - pcs[n]) / 12) * 12
    local v = {}
    for k = 1, n do v[k] = pcs[k] + shift end
    local cost = (top - v[n]) * 0.3
    if prev and #prev == n then
      for k = 1, n do cost = cost + math.abs(v[k] - prev[k]) end
    end
    if cost < bc then best, bc = v, cost end
  end
  return best
end

-- ------------------------------------------------------------------------
-- the arrangement

-- ph: the phrase (syllables, voiced_end, dur); m: its meter; o: options
--   inst (1-4), octave, spoken (true: the melody as said), range (contour,
--   1 = as said), scale (an id), key (nil: from the voice, or 0-11),
--   follow (tune to the voice), sevenths, chord (1-3), drums (1-2)
function H.arrange(ph, m, o)
  local syl = ph.syl
  local n = #syl
  local A = { notes = {}, chords = {}, bass3 = {}, bass4 = {}, drums = {} }
  -- the pitches, the unvoiced ones from their neighbours
  local ms, ws = {}, {}
  local known = {}
  for i, s in ipairs(syl) do
    ws[i] = s.w or 0.5
    if s.hz then ms[i] = H.midi(s.hz); known[#known + 1] = i end
  end
  if #known == 0 then
    for i = 1, n do ms[i] = 57 + 2 * (syl[i].w or 0.5) - 3 * (i - 1) / math.max(1, n - 1) end
  else
    for i = 1, n do
      if not ms[i] then
        local lo, hi
        for j = i - 1, 1, -1 do if ms[j] and syl[j].hz then lo = j; break end end
        for j = i + 1, n do if syl[j].hz then hi = j; break end end
        if lo and hi then ms[i] = ms[lo] + (H.midi(syl[hi].hz) - ms[lo]) * (i - lo) / (hi - lo)
        elseif lo then ms[i] = ms[lo]
        else ms[i] = H.midi(syl[hi].hz) end
      end
    end
  end
  A.tune = o.follow and H.tuning(ms, ws) or 0
  local tm = {}
  for i = 1, n do tm[i] = ms[i] - A.tune end
  local med = median(tm)
  local rng = o.range or 1
  local cm = {}
  for i = 1, n do cm[i] = med + (tm[i] - med) * rng end
  -- the key
  local root, mode = H.key(cm, ws)
  if o.key then root = o.key end
  if o.scale == "major" or o.scale == "minor" then mode = o.scale end
  if o.scale == "dorian" then mode = "minor" end
  A.root, A.mode = root, mode
  local iv, parent = H.scale(o.scale or "auto", mode)
  A.parent = parent
  -- the melody, an octave the instrument likes
  local sn, prev = {}, nil
  for i = 1, n do
    sn[i] = H.snap(cm[i], root, iv, prev)
    prev = sn[i]
  end
  local inst = H.INST[o.inst or 1]
  local smed = median(sn)
  local shift = 12 * math.floor((inst.center - smed) / 12 + 0.5) + 12 * (o.octave or 0)
  for i = 1, n do sn[i] = sn[i] + shift end
  A.center = smed + shift
  -- when each note sounds: as said, or on the grid
  local L, d = m.L, m.d
  for i, s in ipairs(syl) do
    local tau, dur
    if o.spoken then
      tau = (m.tau_v + s.on - inst.lead) % L
      local nxt = syl[i + 1] and syl[i + 1].on or (ph.voiced_end + 0.25)
      dur = util.clamp(nxt - s.on - 0.02, 0.12, (i == n) and 1.6 or 1.4)
    else
      tau = (m.pos[i] * d) % L
      local nxt = m.pos[i + 1] and ((m.pos[i + 1] - m.pos[i]) % m.steps) * d or (ph.voiced_end - s.on + 0.25)
      dur = util.clamp(nxt - 0.02, 0.12, (i == n) and 1.6 or 1.4)
    end
    A.notes[i] = { i = i, n = sn[i], speech = ms[i], tau = tau, dur = dur, vel = 0.5 + 0.4 * ws[i],
      step = H.step(sn[i], root, parent), grid = (m.pos[i] * d) % L }
  end
  -- the chords
  local nslots = (m.bars == 1) and 2 or m.bars
  local sd = L / nslots
  local slots = {}
  for k = 1, nslots do slots[k] = {} end
  for _, nt in ipairs(A.notes) do
    local t0, t1 = nt.grid, nt.grid + nt.dur
    for k = 1, nslots do
      local a, b = (k - 1) * sd, k * sd
      -- (the loop wraps: a note near its end also sounds at its start)
      for _, off in ipairs({ 0, -L }) do
        local ov = math.min(b, t1 + off) - math.max(a, t0 + off)
        if ov > 0 then
          local wt = (0.4 + ws[nt.i]) * ov / sd
          if t0 + off >= a and t0 + off < b then
            wt = wt + 0.25
            if math.abs(t0 + off - a) < d * 0.5 then wt = wt + 0.3 end
          end
          table.insert(slots[k], { n = nt.n, wt = wt })
        end
      end
    end
  end
  -- did it fall or rise at its end?
  local rising = false
  if n >= 2 then
    local last = ms[n]
    local before = {}
    for i = math.max(1, n - 4), n - 1 do before[#before + 1] = ms[i] end
    local s = syl[n]
    local fin = (s.hz and s.hz_end) and (last + H.midi(s.hz_end) - H.midi(s.hz)) or last
    local rise_in = fin - last
    -- where the voice ends: above what came before (a high accent that
    -- falls inside the last syllable is a statement's)
    rising = (fin - median(before)) > 2.5 and fin > ms[n - 1] and rise_in > -1
    -- or low, then up at the very end ("are you coming to DIN-ner?" in
    -- English: the accent dips, the last syllable climbs out of it): the
    -- end 3 semitones over the lowest of the last three syllables, and
    -- still going up
    if s.hz and s.hz_end and H.midi(s.hz_end) - H.midi(s.hz) >= 0.5 then
      local low = math.huge
      for i = math.max(1, n - 2), n do
        local x = syl[i]
        if x.hz then low = math.min(low, H.midi(x.hz), H.midi(x.hz_end or x.hz)) end
      end
      if H.midi(s.hz_end) - low >= 3 then rising = true end
    end
  end
  A.rising = rising
  local cs = H.chords(slots, root, parent, { mode = mode, sevenths = o.sevenths, rising = rising })
  local top = math.min(A.center - 4, 70)
  local pv = nil
  for k, c in ipairs(cs) do
    local v = H.voice(c, top, pv)
    pv = v
    A.chords[k] = { tau = (k - 1) * sd, dur = sd, notes = v, name = c.name, root = c.root, deg = c.deg, pcs = c.pcs }
    local bass = 36 + (c.root - 36) % 12
    A.bass3[#A.bass3 + 1] = { tau = (k - 1) * sd, dur = sd * 0.92, n = bass, vel = 0.62 }
  end
  -- the rhythm, from where the syllables fall
  local steps = m.steps
  local at = {}
  for i = 1, n do
    local p = m.pos[i]
    if not at[p] or ws[i] > ws[at[p]] then at[p] = i end
  end
  local function chord_at(step)
    local k = math.floor(step * d / sd) + 1
    return A.chords[util.clamp(k, 1, #A.chords)]
  end
  local kicks = {}
  local function kick(step, vel)
    for _, k in ipairs(kicks) do if math.abs(k - step) < 3 then return end end
    kicks[#kicks + 1] = step
    A.drums[#A.drums + 1] = { tau = step * d, v = 0, vel = vel }
  end
  local style = o.drums or 1
  for b = 0, m.bars - 1 do
    kick(b * 16, 0.85)
    if style == 2 then kick(b * 16 + 8, 0.7) end
  end
  for p = 0, steps - 1 do
    local i = at[p]
    if i and ws[i] >= 0.6 and p % 2 == 0 then
      local nb = 0
      for _, k in ipairs(kicks) do if k // 16 == p // 16 then nb = nb + 1 end end
      if nb < 3 then kick(p, 0.55 + 0.3 * ws[i]) end
    end
  end
  local kicked = {}
  for _, k in ipairs(kicks) do kicked[k] = true end
  for p = 0, steps - 1 do
    local i = at[p]
    local t = p * d
    if style == 1 then
      if i then
        A.drums[#A.drums + 1] = { tau = t, v = 4, vel = 0.3 + 0.45 * ws[i] }
        if ws[i] >= 0.5 and not kicked[p] then A.drums[#A.drums + 1] = { tau = t, v = 2, vel = 0.45 + 0.4 * ws[i] } end
      elseif p % 2 == 0 then
        A.drums[#A.drums + 1] = { tau = t, v = 4, vel = 0.16 }
      end
    else
      if p % 16 == 4 or p % 16 == 12 then A.drums[#A.drums + 1] = { tau = t, v = 1, vel = 0.8 } end
      if p % 2 == 0 then
        A.drums[#A.drums + 1] = { tau = t, v = 3, vel = i and (0.32 + 0.25 * ws[i]) or 0.24 }
      elseif i then
        A.drums[#A.drums + 1] = { tau = t, v = 3, vel = 0.2 + 0.2 * ws[i] }
      end
    end
  end
  -- the bass that follows the words: the bar's one, the strong syllables
  local bsteps = {}
  for b = 0, m.bars - 1 do bsteps[#bsteps + 1] = b * 16 end
  for p = 0, steps - 1 do
    local i = at[p]
    if i and ws[i] >= 0.55 and p % 16 ~= 0 then
      local nb = 0
      for _, q in ipairs(bsteps) do if q // 16 == p // 16 then nb = nb + 1 end end
      local near = false
      for _, q in ipairs(bsteps) do if math.abs(q - p) < 2 then near = true end end
      if nb < 4 and not near then bsteps[#bsteps + 1] = p end
    end
  end
  table.sort(bsteps)
  for k, p in ipairs(bsteps) do
    local c = chord_at(p)
    local root_n = 36 + (c.root - 36) % 12
    local nn = root_n
    if p % 16 ~= 0 then
      -- off the one: the fifth, or the octave on a strong syllable
      local i = at[p]
      nn = (i and ws[i] > 0.8) and (root_n + 12) or (root_n + 7)
      if nn > 52 then nn = nn - 12 end
    end
    local q = bsteps[k + 1] or (bsteps[1] + steps)
    A.bass4[#A.bass4 + 1] = { tau = p * d, dur = math.max(0.1, (q - p) * d - 0.04), n = nn, vel = (p % 16 == 0) and 0.8 or 0.65 }
  end
  A.inst = o.inst or 1
  A.chord_kind = o.chord or 1
  return A
end

-- the events of a loop, by step: { tau, kind, stage, upto, ... }
function H.events(ph, m, A, voice_gain)
  local ev = {}
  ev[#ev + 1] = { tau = m.tau_v, kind = "voice", stage = 1, dur = math.min(ph.dur, m.L) }
  for i, s in ipairs(ph.syl) do
    ev[#ev + 1] = { tau = (m.tau_v + s.on) % m.L, kind = "syl", stage = 1, i = i }
  end
  for _, nt in ipairs(A.notes) do
    ev[#ev + 1] = { tau = nt.tau, kind = "note", stage = 2, i = nt.i, n = nt.n, vel = nt.vel, dur = nt.dur }
  end
  for j, c in ipairs(A.chords) do
    ev[#ev + 1] = { tau = c.tau, kind = "chord", stage = 3, j = j, notes = c.notes, dur = c.dur + 0.05, vel = 0.6 }
  end
  for _, b in ipairs(A.bass3) do
    ev[#ev + 1] = { tau = b.tau, kind = "bass", stage = 3, upto = 3, n = b.n, dur = b.dur, vel = b.vel }
  end
  for _, b in ipairs(A.bass4) do
    ev[#ev + 1] = { tau = b.tau, kind = "bass", stage = 4, n = b.n, dur = b.dur, vel = b.vel }
  end
  for k, dr in ipairs(A.drums) do
    ev[#ev + 1] = { tau = dr.tau, kind = "drum", stage = 4, v = dr.v, vel = dr.vel, k = k }
  end
  local by = {}
  for s = 0, m.steps - 1 do by[s] = {} end
  for _, e in ipairs(ev) do
    e.tau = e.tau % m.L
    local s = util.clamp(math.floor(e.tau / m.d + 1e-6), 0, m.steps - 1)
    table.insert(by[s], e)
  end
  for s = 0, m.steps - 1 do table.sort(by[s], function(a, b) return a.tau < b.tau end) end
  return by, ev
end

return H
