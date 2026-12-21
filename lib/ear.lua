-- the ear: what the engine heard in the last seconds, in frames of 10 ms
-- (the voice band's level, the hiss above 3 kHz, the pitch and whether
-- there is one), the last phrase in them (delimited by silence) and its
-- syllables.
--
-- The syllables are found as de Jong and Wempe (2009) find them: peaks of
-- the voice band's level that stand above the noise and above the dip
-- before them (2 dB), at least 120 ms apart, with a pitch. Each one's
-- onset is where its level comes within 6 dB of its peak (near the
-- vowel's onset, where a syllable is heard to begin); its pitch, the
-- median of the pitch tracker over its nucleus.
--
-- A microphone always has a room under it: its gates stand on that room's
-- floor, however quiet (a phone's microphone has no gain control of its
-- own), and the phrase taken is the last stretch with a voice in it, a
-- door or a breath after it passed over. The demo voice, with nothing
-- under it, keeps the fixed gates it was tuned with.

local E = {}

E.CAP = 1200        -- 12 s of frames
E.DT = 0.01
E.GAP = 0.4         -- a silence this long ends a phrase
E.MAX = 6           -- the longest phrase taken (s)
E.PRE, E.POST = 0.12, 0.18   -- taken before and after it (a first "s", a last breath)
E.LAG = 0.015       -- the levels lag the sound (the smoothing's group delay)
E.VOICED = 5        -- frames with a pitch a stretch from a microphone needs to be a phrase

-- the fixed levels (dB) under which nothing counts, whatever the floor:
-- the voice band's gate, the hiss's, and what the loudest moment must
-- reach. The demo voice's are the ones it was tuned with (between its
-- words, digital silence: no floor to stand on). A microphone's gates
-- stand on its room's floor; these, 24 dB lower, only bound them when the
-- room is very quiet (or a noise suppressor has emptied it).
E.FIXED = {
  demo = { gate = -62, hiss = -58, quiet = -55 },
  mic = { gate = -86, hiss = -82, quiet = -79 },
}

function E.new()
  return { t = {}, e = {}, h = {}, f = {}, c = {}, n = 0, w = 0 }
end

function E.push(r, t, e, h, f, c)
  r.w = r.w % E.CAP + 1
  r.t[r.w], r.e[r.w], r.h[r.w], r.f[r.w], r.c[r.w] = t, e, h, f, c
  if r.n < E.CAP then r.n = r.n + 1 end
end

-- the i-th frame from the oldest
local function at(r, i)
  return (r.w - r.n + i - 1) % E.CAP + 1
end

function E.newest(r) return (r.n > 0) and r.t[r.w] or nil end
function E.oldest(r) return (r.n > 0) and r.t[at(r, 1)] or nil end

-- the frames from t0 to t1 (server time), on a regular 10 ms grid
function E.window(r, t0, t1)
  local w = { t0 = t0, e = {}, h = {}, f = {}, c = {} }
  if r.n == 0 or t1 <= t0 then return w end
  local N = math.floor((t1 - t0) / E.DT) + 1
  local i = 1
  for j = 1, N do
    local tj = t0 + (j - 1) * E.DT
    while i < r.n and r.t[at(r, i + 1)] <= tj do i = i + 1 end
    local k = at(r, i)
    if i < r.n then
      local k2 = at(r, i + 1)
      if math.abs(r.t[k2] - tj) < math.abs(r.t[k] - tj) then k = k2 end
    end
    w.e[j], w.h[j], w.f[j], w.c[j] = r.e[k], r.h[k], r.f[k], r.c[k]
  end
  return w
end

local function db(x) return 20 * math.log(x + 1e-6, 10) end

local function pct(list, p)
  local s = {}
  for i, v in ipairs(list) do s[i] = v end
  table.sort(s)
  if #s == 0 then return -120 end
  return s[util.clamp(math.floor(#s * p + 0.5), 1, #s)]
end

-- the levels in dB (the band smoothed over 50 ms), the noise's floor and
-- the gates a voice must pass (mic: heard from a microphone)
function E.levels(w, mic)
  local n = #w.e
  local L, H = {}, {}
  for j = 1, n do
    local a, s = 0, 0
    for k = -2, 2 do
      local i = j + k
      if i >= 1 and i <= n then
        local wt = 3 - math.abs(k)
        a = a + wt * w.e[i] * w.e[i]
        s = s + wt
      end
    end
    L[j] = 10 * math.log(a / s + 1e-12, 10)
    H[j] = db(w.h[j])
  end
  local fx = mic and E.FIXED.mic or E.FIXED.demo
  local floor, top = pct(L, 0.1), pct(L, 0.97)
  local gate = math.max(floor + 9, top - 30, fx.gate)
  local hgate = math.max(pct(H, 0.1) + 12, fx.hiss)
  return L, H, { floor = floor, top = top, gate = gate, hgate = hgate, quiet = fx.quiet }
end

-- where a voice is: the band (or the hiss) over its gate; the closures of
-- the stops filled in, the clicks left out
function E.activity(L, H, g, from)
  local n = #L
  local act = {}
  for j = 1, n do act[j] = (j >= (from or 1)) and (L[j] > g.gate or H[j] > g.hgate) end
  -- gaps shorter than 120 ms inside a voice
  local j = 1
  while j <= n do
    if not act[j] then
      local k = j
      while k <= n and not act[k] do k = k + 1 end
      if j > 1 and k <= n and (k - j) < 12 then
        for i = j, k - 1 do act[i] = true end
      end
      j = k
    else
      j = j + 1
    end
  end
  -- runs shorter than 80 ms
  j = 1
  while j <= n do
    if act[j] then
      local k = j
      while k <= n and act[k] do k = k + 1 end
      if (k - j) < 8 then for i = j, k - 1 do act[i] = false end end
      j = k
    else
      j = j + 1
    end
  end
  return act
end

-- how many frames of s..e have a pitch, at a voice's level
local function voiced_frames(w, act, s, e)
  local c = 0
  for j = s, e do
    local f = w.f[j] or 0
    if act[j] and (w.c[j] or 0) >= 0.5 and f > 55 and f < 700 then c = c + 1 end
  end
  return c
end

-- the last phrase: { s, e } (frame indices), or nil and why. With
-- opts.voiced (the frames: from a microphone), a stretch without
-- E.VOICED frames with a pitch in it (a door, a breath, a car going by)
-- is passed over for the one before it.
function E.find(L, act, opts)
  opts = opts or {}
  local n = #L
  local gapf = math.floor((opts.gap or E.GAP) / E.DT + 0.5)
  local j = n
  local s, e
  local passed = false
  while true do
    while j >= 1 and not act[j] do j = j - 1 end
    if j < 1 then return nil, passed and "no voice heard" or "nothing heard" end
    e = j
    s = e
    local quiet, k = 0, e
    while k >= 1 do
      if act[k] then s = k; quiet = 0
      else
        quiet = quiet + 1
        if quiet >= gapf then break end
      end
      k = k - 1
    end
    if not opts.voiced or voiced_frames(opts.voiced, act, s, e) >= E.VOICED then break end
    passed = true
    j = s - 1
  end
  local maxf = math.floor((opts.max or E.MAX) / E.DT)
  if e - s + 1 > maxf then
    -- too long: from the quietest moment near the limit
    local lo = e - maxf + 1
    local best, bi = math.huge, lo
    for i = lo, math.min(lo + 80, e) do
      if L[i] < best then best, bi = L[i], i end
    end
    s = bi
  end
  if (e - s + 1) * E.DT < 0.25 then return nil, "too short" end
  return { s = s, e = e, ended = (n - e) >= gapf }
end

local function median(list)
  if #list == 0 then return nil end
  local s = {}
  for i, v in ipairs(list) do s[i] = v end
  table.sort(s)
  local m = #s // 2
  if #s % 2 == 1 then return s[m + 1] end
  return (s[m] + s[m + 1]) / 2
end
E.median = median

-- the syllables of frames s..e: { on, pk, a, b (s from frame 1), hz, w, L }
function E.syllables(w, L, g, s, e)
  local mx = -math.huge
  for j = s, e do if L[j] > mx then mx = L[j] end end
  local thr = math.max(g.gate + 3, mx - 25)
  local peaks = {}
  for j = math.max(s, 2), math.min(e, #L - 1) do
    if L[j] >= thr and L[j] >= L[j - 1] and L[j] > L[j + 1]
      and (j < 3 or L[j] >= L[j - 2]) and (j + 2 > #L or L[j] >= L[j + 2]) then
      peaks[#peaks + 1] = j
    end
  end
  -- closer than 120 ms, or no dip of 2 dB between them: the higher stays
  local kept = {}
  for _, p in ipairs(peaks) do
    local q = kept[#kept]
    if not q then
      kept[1] = p
    else
      local lo = math.huge
      for i = q, p do if L[i] < lo then lo = L[i] end end
      local dip = math.min(L[q], L[p]) - lo
      if (p - q) * E.DT < 0.12 or dip < 2 then
        if L[p] > L[q] then kept[#kept] = p end
      else
        kept[#kept + 1] = p
      end
    end
  end
  -- voiced: some frames with a pitch near the peak; when most peaks have
  -- one, the others are left out (a hiss, a click)
  local voiced, nv = {}, 0
  for i, p in ipairs(kept) do
    local c = 0
    for j = math.max(1, p - 4), math.min(#L, p + 4) do
      if (w.c[j] or 0) >= 0.5 and (w.f[j] or 0) > 55 then c = c + 1 end
    end
    voiced[i] = c >= 2
    if voiced[i] then nv = nv + 1 end
  end
  if nv * 2 >= #kept and nv > 0 then
    local k2 = {}
    for i, p in ipairs(kept) do if voiced[i] then k2[#k2 + 1] = p end end
    kept = k2
  end
  -- the valleys between them bound each nucleus
  local valley = { [0] = s }
  for i = 1, #kept - 1 do
    local lo, li = math.huge, kept[i]
    for j = kept[i], kept[i + 1] do if L[j] < lo then lo, li = L[j], j end end
    valley[i] = li
  end
  valley[#kept] = e
  local syl = {}
  local maxdur = 0
  for i, p in ipairs(kept) do
    local left, right = valley[i - 1], valley[i]
    local lv = L[p] - 6
    local a = p
    while a > left and L[a - 1] >= lv do a = a - 1 end
    local b = p
    while b < right and L[b + 1] >= lv do b = b + 1 end
    local on = a
    if a > left and L[a] > L[a - 1] then on = (a - 1) + (lv - L[a - 1]) / (L[a] - L[a - 1]) end
    local fs = {}
    for j = a, b do
      local f = w.f[j] or 0
      if (w.c[j] or 0) >= 0.5 and f > 55 and f < 700 then fs[#fs + 1] = f end
    end
    local hz = (#fs >= 2) and median(fs) or nil
    -- where it goes at its end (a question rises inside its last syllable,
    -- often as the voice fades: so up to the next valley, while it is
    -- voiced and within 20 dB of the peak)
    local hz_end = hz
    local te = {}
    for j = a, right do
      local f = w.f[j] or 0
      if (w.c[j] or 0) >= 0.5 and f > 55 and f < 700 and L[j] >= L[p] - 20 then te[#te + 1] = f end
    end
    if hz and #te >= 5 then hz_end = median({ te[#te - 2], te[#te - 1], te[#te] }) end
    local dur = (b - a + 1) * E.DT
    if dur > maxdur then maxdur = dur end
    syl[#syl + 1] = { on = (on - 1) * E.DT, pk = (p - 1) * E.DT, a = (a - 1) * E.DT, b = b * E.DT,
      hz = hz, hz_end = hz_end, L = L[p], dur = dur }
  end
  -- octave errors of the tracker: each syllable as heard, an octave down
  -- or up, whichever makes the line smoothest (a voice moves by steps, a
  -- tracker jumps by octaves) -- right even when most of them are wrong,
  -- where folding towards the median is not
  local idx = {}
  for k, x in ipairs(syl) do if x.hz then idx[#idx + 1] = k end end
  if #idx >= 2 then
    -- (a tracker mostly errs upwards, on the second harmonic: an octave
    -- down is the likelier mend)
    local MUL, COST = { 1, 0.5, 2 }, { 0, 0.3, 0.6 }
    local function oct(r) return math.abs(math.log(r) / math.log(2)) end
    local function out(f) return (f < 60 or f > 600) and 2 or 0 end
    local D, B = { {} }, {}
    for st = 1, 3 do D[1][st] = COST[st] + out(syl[idx[1]].hz * MUL[st]) end
    for i = 2, #idx do
      D[i], B[i] = {}, {}
      local h0, h1 = syl[idx[i - 1]].hz, syl[idx[i]].hz
      for st = 1, 3 do
        local f = h1 * MUL[st]
        local best, from = math.huge, 1
        for r = 1, 3 do
          local c = D[i - 1][r] + oct(f / (h0 * MUL[r]))
          if c < best then best, from = c, r end
        end
        D[i][st], B[i][st] = best + COST[st] + out(f), from
      end
    end
    local st = 1
    for r = 2, 3 do if D[#idx][r] < D[#idx][st] then st = r end end
    for i = #idx, 1, -1 do
      local x = syl[idx[i]]
      x.hz, x.hz_end = x.hz * MUL[st], x.hz_end * MUL[st]
      if i > 1 then st = B[i][st] end
    end
  end
  local hs = {}
  for _, x in ipairs(syl) do
    if x.hz then
      hs[#hs + 1] = x.hz
      while x.hz_end > x.hz * 1.85 do x.hz_end = x.hz_end / 2 end
      while x.hz_end < x.hz / 1.85 do x.hz_end = x.hz_end * 2 end
    end
  end
  local med = median(hs)
  -- how much each one stands out: louder, longer
  for _, x in ipairs(syl) do
    local ln = util.clamp((x.L - thr) / math.max(mx - thr, 1), 0, 1)
    local dn = util.clamp(x.dur / math.max(maxdur, 0.01), 0, 1)
    x.w = util.clamp(0.6 * ln + 0.4 * dn, 0.05, 1)
  end
  return syl, med
end

-- the whole of it: the frames of the last 10 s (a window from E.window),
-- `from` the first frame that may belong to the phrase, `mic` whether
-- they come from a microphone.
-- Gives the phrase: its start in the window (s), its length, its
-- syllables (times from its start), its outline for the screen
function E.analyse(w, from, mic)
  if #w.e < 30 then return nil, "nothing heard yet" end
  local L, H, g = E.levels(w, mic)
  if g.top - g.floor < 10 then return nil, "nothing heard yet" end
  if g.top < g.quiet then return nil, "too quiet: say it louder" end
  local act = E.activity(L, H, g, from)
  local ph, why = E.find(L, act, { voiced = mic and w or nil })
  if not ph then return nil, why end
  local syl, med = E.syllables(w, L, g, ph.s, ph.e)
  if #syl == 0 then return nil, "no syllable heard" end
  local pre = math.min(E.PRE, (ph.s - 1) * E.DT)
  local t0 = (ph.s - 1) * E.DT - pre
  local post = math.min(E.POST, (#L - ph.e) * E.DT)
  local dur = (ph.e - ph.s + 1) * E.DT + pre + post
  for _, x in ipairs(syl) do
    x.on, x.pk, x.a, x.b = x.on - t0 - E.LAG, x.pk - t0 - E.LAG, x.a - t0 - E.LAG, x.b - t0 - E.LAG
  end
  -- the outline: level (0-1 over the phrase's range) and pitch, a frame each
  local ol = { e = {}, f = {} }
  local j0 = math.floor(t0 / E.DT + 0.5) + 1
  local nf = math.floor(dur / E.DT + 0.5)
  local mx = -math.huge
  for j = ph.s, ph.e do if L[j] > mx then mx = L[j] end end
  for k = 1, nf do
    local j = j0 + k - 1
    local l = L[j] or -120
    ol.e[k] = util.clamp((l - g.gate) / math.max(mx - g.gate, 1), 0, 1)
    local f = w.f[j] or 0
    ol.f[k] = ((w.c[j] or 0) >= 0.5 and f > 55 and f < 700 and l > g.gate) and f or 0
  end
  return {
    t0 = t0,                -- its start, from the window's start (s)
    dur = dur,
    voiced_end = (ph.e - ph.s + 1) * E.DT + pre,   -- where the voice stops
    syl = syl, median = med, outline = ol, ended = ph.ended,
    gate = g.gate, top = mx,
  }
end

return E
