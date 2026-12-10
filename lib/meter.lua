-- the meter: a tempo for the phrase, its grid and its loop.
--
-- Every tempo from 70 to 140 bpm is tried: the grid of sixteenths is laid
-- where the syllables' onsets agree best (their circular mean on it), and
-- scored by how far they fall from it (in sixteenths: scattered onsets
-- give 1, onsets on the grid 0), with a mild preference for tempi near
-- 100, a cost for two syllables on one sixteenth, and one for a loop that
-- would be mostly silence (the phrase is looped on whole bars). Then the
-- bar's one is put where the strong syllables fall on strong beats.
--
-- M.fit(syl, voiced_end, yield) gives:
--   bpm, d (a sixteenth, s), bars, steps, L (the loop, s)
--   k[i]   syllable i's sixteenth from the first one's
--   pos[i] its step in the loop (0 .. steps-1)
--   tau_v  where in the loop the phrase's buffer starts (s)
--   fit    the residual (0 perfect, 1 scattered)

local M = {}

M.LO, M.HI = 70, 140
M.MAXBARS = 4
-- how strong each sixteenth of a bar is
M.MET = { 1.0, 0.1, 0.3, 0.1, 0.6, 0.1, 0.3, 0.1, 0.8, 0.1, 0.3, 0.1, 0.6, 0.1, 0.3, 0.1 }

local TAU = 2 * math.pi

local function grid(xs, ws, d)
  local C, S, W = 0, 0, 0
  for i, x in ipairs(xs) do
    local a = TAU * x / d
    C = C + ws[i] * math.cos(a)
    S = S + ws[i] * math.sin(a)
    W = W + ws[i]
  end
  local phi = math.atan(S, C) / TAU * d
  local err, last, coll = 0, nil, 0
  local ks = {}
  for i, x in ipairs(xs) do
    local q = (x - phi) / d
    local k = math.floor(q + 0.5)
    local r = q - k
    err = err + ws[i] * r * r
    if last and k <= last then coll = coll + 1 end
    last = k
    ks[i] = k
  end
  return phi, err / math.max(W, 1e-9) * 12, coll, ks
end

local function bars_for(span16)
  return math.max(1, math.ceil((span16 + 1) / 16 - 1e-9))
end

local function cost(xs, ws, xend, bpm)
  local d = 15 / bpm
  local phi, err, coll, ks = grid(xs, ws, d)
  local span = (xend - xs[1]) / d
  local bars = bars_for(span)
  local slack = bars * 16 - span
  local c = err + 1.2 * (math.log(bpm / 100) / math.log(2)) ^ 2 + 0.35 * coll
    + 1.2 * math.max(0, slack - 5) / 16
  if bars > M.MAXBARS then c = c + 10 end
  return c, phi, err, bars, ks
end

function M.fit(syl, voiced_end, yield)
  local xs, ws = {}, {}
  for i, s in ipairs(syl) do
    xs[i] = s.on
    ws[i] = 0.3 + 0.7 * (s.w or 0.5)
  end
  local xend = math.max(voiced_end or 0, xs[#xs] + 0.15)
  local best, bb = math.huge, 100
  if #xs >= 2 then
    local n = 0
    for b2 = M.LO * 2, M.HI * 2 do
      local bpm = b2 / 2
      local c = cost(xs, ws, xend, bpm)
      if c < best then best, bb = c, bpm end
      n = n + 1
      if yield and n % 20 == 0 then yield() end
    end
    local b0 = bb
    for k = -10, 10 do
      local bpm = util.clamp(b0 + k * 0.05, M.LO, M.HI)
      local c = cost(xs, ws, xend, bpm)
      if c < best then best, bb = c, bpm end
    end
  else
    -- one syllable: any tempo fits; the one that loops it on a bar
    local span = xend - xs[1] + 0.3
    bb = util.clamp(60 / (span / 4), M.LO, M.HI)
    if bb > 100 then bb = 100 end
  end
  bb = math.floor(bb * 100 + 0.5) / 100
  local d = 15 / bb
  local _, phi, err, bars, ks = cost(xs, ws, xend, bb)
  if #xs < 2 then phi, err, ks = xs[1], 0, { 0 } end
  bars = math.min(bars, M.MAXBARS)
  -- two on one sixteenth: the later one moves on
  for i = 2, #ks do if ks[i] <= ks[i - 1] then ks[i] = ks[i - 1] + 1 end end
  local steps = bars * 16
  local k = {}
  for i = 1, #ks do k[i] = ks[i] - ks[1] end
  -- the bar's one: where the strong syllables fall on strong beats, the
  -- phrase starting near it (a pickup of up to half a bar)
  local wmax, imax = -1, 1
  for i, s in ipairs(syl) do if (s.w or 0) > wmax then wmax, imax = s.w or 0, i end end
  local bestr, bests = 0, -math.huge
  for r = 0, steps - 1 do
    local sc = 0
    for i = 1, #k do
      local p = (k[i] + r) % steps
      sc = sc + ws[i] * M.MET[p % 16 + 1]
    end
    if (k[imax] + r) % 16 == 0 then sc = sc + 0.3 end
    local dist = math.min(r, steps - r)
    if steps - r > 8 and r > 3 then sc = sc - 1 end   -- not deep inside the loop
    sc = sc - 0.04 * dist
    if sc > bests then bests, bestr = sc, r end
  end
  local pos = {}
  for i = 1, #k do pos[i] = (k[i] + bestr) % steps end
  local L = steps * d
  -- syllable 1 sounds on its step, off it by its own residual
  local res1 = xs[1] - (phi + ks[1] * d)
  local tau_v = (bestr * d + res1 - xs[1]) % L
  return { bpm = bb, d = d, bars = bars, steps = steps, L = L, k = k, pos = pos, tau_v = tau_v,
    fit = err, rot = bestr }
end

-- where syllable i is heard in the loop (s), as said
function M.heard(m, syl, i)
  return (m.tau_v + syl[i].on) % m.L
end

return M
