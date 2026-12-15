-- parole
-- say a phrase: it is repeated
-- until it sings
--
-- the norns finds its rhythm
-- and its melody; an instrument
-- doubles it, chords and a
-- rhythm come under it
--
-- listening:
--   say something, then K3
--   E2 the mic or a demo voice
--   E1 mic gain  E3 instrument
--   K2 back to the last phrase
-- playing:
--   K3 on (next layer)
--   K2 back (from the voice:
--     listening again)
--   E1 voice / band  E2 instrument
--   E3 scale
--   K1+E1 octave  K1+E2 chords
--   K1+E3 drums
--   K1 held: the details
--   K1+K3 a new phrase
--   K1+K2 stop
--
-- grid: the bar's notes, play
--   along on rows 1-7; row 8:
--   stages, new phrase,
--   instruments, chords, stop
--   (64 and 256: see README)

engine.name = "Parole"

local Ear = include("lib/ear")
local Meter = include("lib/meter")
local H = include("lib/harmony")
local Speech = include("lib/speech")
local View = include("lib/view")
local Splash = include("lib/splash")
local splash_t0 = nil      -- the opening plays until splash_t0 + Splash.DUR, or a key

local function splashing()
  return splash_t0 ~= nil and util.time() < splash_t0 + Splash.DUR
end
local function skip_splash()
  if splashing() then splash_t0 = nil; return true end
  return false
end

local g = grid.connect()
-- the grid's keys across and down: 8 x 8, 16 x 8 or 16 x 16
local function grid_size()
  local c, r = g.cols or 0, g.rows or 0
  return c > 0 and math.min(c, 16) or 16, r > 0 and math.min(r, 16) or 8
end
local m_out

local DATA = _path.data .. "parole/"
local RING = 12           -- seconds of the engine's ring
local LOOK = 0.12         -- events are planned this long ahead
local VOICE_RMS = 0.09    -- the voice is brought to this
local BAND = 0.42         -- the band under it (measured: RMS 0.07-0.1 at every stage)
local MIN_STAGE_S = 8     -- a stage lasts at least this long when it moves on by itself
local GM = { [0] = 36, 38, 37, 42, 70 }

-- ------------------------------------------------------------------------
-- state

local mode = "listen"     -- listen, speaking, taking, play
local ear = Ear.new()
local sync = { buf = {}, i = 0, off = nil }
local last_srv, last_ph = nil, nil
local mic_level = 0
local heard_gate = nil    -- (dB) the gate a voice passes, as the ear last set it
local listen_from = nil   -- (server time) what came before is not the next phrase
local trace, cand = {}, nil
for c = 1, 120 do trace[c] = { e = 0 } end
local quiet_since = nil

local phrase = nil        -- the phrase that plays: { slot, a, m, A, by, vis, gain, raise }
local pending = nil       -- a phrase being taken
local cur_slot = 1        -- the phrase buffer in use (the next take goes in the other)

local playing = false
local T_loop0, cur_step = nil, 0
local stage, plan_stage, want = 1, 1, nil
local reps, stage_reps, rep_t = 0, 0, 0
local chord_j = nil
local intro_t0 = nil
local speak_end = nil

local k1, k1_t, k1_used = false, nil, false
local msg, msg_until = nil, 0
local loading = false

local function say(s, dur)
  msg = s
  msg_until = util.time() + (dur or 1.6)
end

local function srv_now()
  if sync.off then return util.time() - sync.off end
  return last_srv or 0
end

-- ------------------------------------------------------------------------
-- the dispatcher: everything waits for its moment on the script's clock

local queue = {}

local function sched(t, f)
  local i = #queue
  while i > 0 and queue[i].t > t do i = i - 1 end
  table.insert(queue, i + 1, { t = t, f = f })
end

local function dispatcher()
  while true do
    local e = queue[1]
    if not e then
      clock.sleep(0.004)
    else
      local w = e.t - util.time()
      if w > 0.0012 then
        clock.sleep(math.min(w - 0.0008, 0.02))
      else
        table.remove(queue, 1)
        local ok, err = pcall(e.f)
        if not ok then print("parole: " .. tostring(err)) end
      end
    end
  end
end

-- ------------------------------------------------------------------------
-- sounding

local function opt_inst() return params:get("inst") end
local function tuned_hz(n) return H.hz(n + ((phrase and phrase.A) and phrase.A.tune or 0)) end

local function midi_note(ch, n, vel, dur)
  if params:get("midi_out") ~= 2 or not m_out then return end
  n = util.clamp(math.floor(n + 0.5), 0, 127)
  local v = util.clamp(math.floor(vel * 110 + 0.5), 1, 127)
  m_out:note_on(n, v, ch)
  sched(util.time() + math.max(0.05, dur), function() m_out:note_off(n, 0, ch) end)
end

local function play_note(n, vel, dur)
  engine.note(opt_inst() - 1, tuned_hz(n), util.clamp(vel, 0, 1.2), dur)
  midi_note(1, n, vel, dur)
end

local function play_event(e, p)
  local now = util.time()
  if e.kind == "voice" then
    engine.voice(p.slot, 0, e.dur, p.gain)
    reps = reps + 1
    stage_reps = stage_reps + 1
    rep_t = now
  elseif e.kind == "syl" then
    local s = p.vis.syl[e.i]
    if s then s.lit = now end
  elseif e.kind == "note" then
    play_note(e.n, e.vel, e.dur)
    local s = p.vis.syl[e.i]
    if s then s.nlit = now end
  elseif e.kind == "chord" then
    local f = {}
    for k = 1, 4 do f[k] = e.notes[k] and tuned_hz(e.notes[k]) or 0 end
    engine.chord(params:get("chords") - 1, f[1], f[2], f[3], f[4], e.vel, e.dur)
    for k = 1, #e.notes do midi_note(2, e.notes[k], e.vel * 0.8, e.dur) end
    chord_j = e.j
  elseif e.kind == "bass" then
    if params:get("bass") == 1 then
      engine.bass(tuned_hz(e.n), e.vel, e.dur)
      midi_note(3, e.n, e.vel, e.dur)
    end
  elseif e.kind == "drum" then
    engine.drum(e.v, util.clamp(e.vel, 0, 1.2))
    local dr = p.vis.drums[e.k]
    if dr then dr.lit = now end
    midi_note(10, GM[e.v], e.vel, 0.05)
  end
end

local function send_mix()
  local bal = params:get("balance")
  local vg = 10 ^ ((-bal / 2 + params:get("voice_db")) / 20)
  local bg = BAND * 10 ^ ((bal / 2) / 20)
  engine.mix(vg, bg)
end

local function db_gain(id)
  local db = params:get(id)
  return (db <= -30) and 0 or 10 ^ (db / 20)
end

local function send_amps()
  engine.amp(0, 1)
  engine.amp(1, db_gain("melody_db"))
  engine.amp(2, db_gain("chords_db"))
  engine.amp(3, db_gain("bass_db"))
  engine.amp(4, db_gain("drums_db"))
end

-- ------------------------------------------------------------------------
-- the ear

local function demo_on() return params:get("listen") == 2 end

local function ring_pos(ts)
  return ((last_ph or 0) - ((last_srv or 0) - ts)) % RING
end

local function on_frames(a)
  local t, ph = a[1], a[2]
  if not (t and ph) then return end
  local o = util.time() - t
  sync.i = sync.i % 40 + 1
  sync.buf[sync.i] = o
  local mn = math.huge
  for _, x in pairs(sync.buf) do if x < mn then mn = x end end
  if sync.off and o < sync.off - 1 then sync.buf = { o }; sync.i = 1; mn = o end
  sync.off = mn
  last_srv, last_ph = t, ph
  for k = 0, 9 do
    local b = 3 + k * 4
    Ear.push(ear, t - (9 - k) * 0.01, a[b] or 0, a[b + 1] or 0, a[b + 2] or 0, a[b + 3] or 0)
  end
  mic_level = a[3 + 36] or 0
end

-- the voice as heard, for the screen: the last 6 s in 120 columns; and the
-- phrase K3 would take
local function update_trace()
  local t1 = Ear.newest(ear)
  if not t1 then return end
  local t0 = math.max(t1 - 10, Ear.oldest(ear))
  local w = Ear.window(ear, t0, t1)
  local n = #w.e
  if n < 10 then return end
  local mic = not demo_on()
  local L, Hh, gt = Ear.levels(w, mic)
  heard_gate = gt.gate
  local from = listen_from and math.max(1, math.floor((listen_from - t0) / Ear.DT) + 1) or 1
  local ph = nil
  if gt.top > gt.quiet and gt.top - gt.floor >= 10 then
    ph = Ear.find(L, Ear.activity(L, Hh, gt, from), { voiced = mic and w or nil })
  end
  local j0 = n - 600 + 1
  local span = math.max(gt.top - gt.gate + 6, 6)
  for c = 1, 120 do
    local e, p = 0, nil
    for k = 0, 4 do
      local j = j0 + (c - 1) * 5 + k
      if j >= 1 then
        local x = util.clamp((L[j] - gt.gate + 6) / span, 0, 1)
        if x > e then e = x end
        local f = w.f[j] or 0
        if (w.c[j] or 0) >= 0.5 and L[j] > gt.gate and f > 55 and f < 700 then p = H.midi(f) end
      end
    end
    trace[c].e, trace[c].p = e, p
  end
  cand = nil
  if ph then
    local a = math.floor((ph.s - j0) / 5) + 1
    local b = math.floor((ph.e - j0) / 5) + 1
    if b >= 1 then cand = { math.max(1, a), math.min(120, b) } end
  end
end

-- ------------------------------------------------------------------------
-- the phrase: taken, measured, analysed, arranged

-- the voice's gain: from the phrase's level as measured in its buffer
-- (already raised if it came from the microphone); until that is back,
-- from the band's level as the ear heard it, times what the engine raised
-- the phrase by (p.raise)
local function phrase_gain(p)
  if p.level then
    local pk, rms = p.level[1], p.level[2]
    return util.clamp(math.min(VOICE_RMS / math.max(rms, 1e-5), 1.1 / math.max(pk, 1e-4)), 0.2, 40)
  end
  local band = 10 ^ ((p.a.top or -30) / 20) * (p.raise or 1)
  return util.clamp(VOICE_RMS / math.max(band * 0.8, 1e-5), 0.2, 40)
end

local function opts()
  local sc = H.SCALES[params:get("scale")].id
  local key = params:get("key")
  return {
    inst = params:get("inst"), octave = params:get("octave"), spoken = params:get("timing") == 1,
    range = params:get("range") / 100, scale = sc, key = (key > 1) and (key - 2) or nil,
    follow = params:get("tuning") == 1, sevenths = params:get("colour") == 1,
    chord = params:get("chords"), drums = params:get("drums"),
  }
end

local function median(t)
  local s = {}
  for i, v in ipairs(t) do s[i] = v end
  table.sort(s)
  if #s == 0 then return 0 end
  return s[math.floor((#s + 1) / 2)]
end

-- what the screen keeps of a phrase: its outline over the loop, its
-- syllables, chords and drums placed
local function build_vis(p)
  local a, m, A = p.a, p.m, p.A
  local W = 120
  -- the picture starts on the step before the first syllable: a phrase
  -- that begins before the bar (a pickup) reads from the left, the bar line
  -- after it
  local first = Meter.heard(m, a.syl, 1)
  local off = (math.floor((first - 0.08) / m.d) * m.d) % m.L
  local vis = { L = m.L, off = off, bars = m.bars, cols = {}, syl = {}, chords = {}, drums = {} }
  local old = p.vis
  for c = 1, W do
    local tau = off + (c - 0.5) / W * m.L
    local bt = (tau - m.tau_v) % m.L
    local col = { e = 0 }
    if bt < a.dur then
      local k = math.floor(bt / Ear.DT) + 1
      col.e = a.outline.e[k] or 0
      local f = a.outline.f[k] or 0
      if f > 0 then col.p = H.midi(f) end
    end
    vis.cols[c] = col
  end
  local raws, steps = {}, {}
  for i, nt in ipairs(A.notes) do
    local s = a.syl[i]
    local raw = nt.speech
    raws[#raws + 1] = raw
    steps[#steps + 1] = nt.step
    -- from the picture's start; the note near its syllable, never wrapped
    local heard = Meter.heard(m, a.syl, i)
    local hx = (heard - off) % m.L
    local dn = ((nt.tau - heard + m.L / 2) % m.L) - m.L / 2
    vis.syl[i] = {
      x = 4 + hx / m.L * W,
      xn = 4 + (hx + dn) / m.L * W,
      raw = raw, step = nt.step, w = s.w,
      lit = old and old.syl[i] and old.syl[i].lit, nlit = old and old.syl[i] and old.syl[i].nlit,
    }
  end
  vis.raw_c = median(raws)
  -- the tracker's octave slips, folded back near the voice
  for _, col in ipairs(vis.cols) do
    if col.p then
      while col.p > vis.raw_c + 9 do col.p = col.p - 12 end
      while col.p < vis.raw_c - 12 do col.p = col.p + 12 end
    end
  end
  vis.step_c = math.floor(median(steps) + 0.5)
  local lo = 999
  for _, c in ipairs(A.chords) do for _, n in ipairs(c.notes) do if n < lo then lo = n end end end
  vis.chord_lo = lo - 1
  for j, c in ipairs(A.chords) do
    vis.chords[j] = { tau = c.tau, dur = c.dur, notes = c.notes, name = c.name, short = H.NOTES[c.root + 1] }
  end
  for k, dr in ipairs(A.drums) do vis.drums[k] = { tau = dr.tau, v = dr.v, vel = dr.vel } end
  return vis
end

local function rearrange()
  if not phrase then return end
  phrase.A = H.arrange(phrase.a, phrase.m, opts())
  phrase.by = H.events(phrase.a, phrase.m, phrase.A)
  phrase.vis = build_vis(phrase)
end

local function need_reps()
  if not phrase then return 4 end
  return math.max(params:get("reps"), math.ceil(MIN_STAGE_S / phrase.m.L - 1e-9))
end

local function start_phrase(p)
  phrase = p
  cur_slot = p.slot
  pending = nil
  View.reset()
  rearrange()
  queue = {}
  local m = p.m
  local s0 = math.floor(m.tau_v / m.d)
  local T = util.time() + 0.6
  T_loop0 = T - s0 * m.d
  cur_step = s0
  stage, plan_stage, want = 1, 1, nil
  reps, stage_reps, rep_t = 0, 0, 0
  chord_j = nil
  intro_t0 = util.time()
  playing = true
  mode = "play"
  local ns = #p.a.syl
  say(ns .. ((ns == 1) and " syllable, " or " syllables, ") .. math.floor(m.bpm + 0.5) .. " bpm", 1.8)
end

local function maybe_ready()
  local p = pending
  if not (p and p.m and p.took) then return end
  p.gain = phrase_gain(p)
  start_phrase(p)
end

local function take_phrase()
  if pending then return end
  local t1 = Ear.newest(ear)
  if not t1 or ear.n < 30 then say("nothing heard yet", 1.5); return end
  local p = { t = util.time() }
  pending = p
  mode = "taking"
  clock.run(function()
    -- still talking: wait for the phrase's end (a little silence), 3 s at most
    local a, why, t0
    local waited = 0
    while true do
      t1 = Ear.newest(ear)
      t0 = math.max(t1 - 10, Ear.oldest(ear))
      local w = Ear.window(ear, t0, t1)
      clock.sleep(0.001)
      local from = listen_from and math.max(1, math.floor((listen_from - t0) / Ear.DT) + 1) or 1
      a, why = Ear.analyse(w, from, not demo_on())
      if pending ~= p then return end
      if not a or a.ended or waited >= 3 then break end
      p.wait = true
      p.t = util.time()
      clock.sleep(0.1)
      waited = waited + 0.1
      if pending ~= p then return end
    end
    p.wait = nil
    if not a then
      pending = nil
      mode = "listen"
      say(why, 2)
      return
    end
    p.slot = 1 - cur_slot
    p.a = a
    engine.take(p.slot, ring_pos(t0 + a.t0), a.dur)
    clock.sleep(0.001)
    local m = Meter.fit(a.syl, a.voiced_end, function() clock.sleep(0.001) end)
    if pending ~= p then return end
    p.m = m
    maybe_ready()
  end)
end

local function on_took(a)
  local slot = math.floor(a[1] or -1)
  if pending and pending.slot == slot then
    -- a take: what the engine raised it by (a phrase from the microphone);
    -- a recalled one (-1) keeps the raise it was kept with
    if (a[2] or 0) >= 0 then pending.raise = a[3] or 1 end
    pending.took = true
    engine.meas(slot, pending.a.dur)
    maybe_ready()
  elseif phrase and phrase.slot == slot then
    engine.meas(slot, phrase.a.dur)
  end
end

local function on_level(a)
  local slot = math.floor(a[1] or -1)
  local lvl = { a[2] or 0, a[3] or 0 }
  if lvl[2] <= 0 then return end
  for _, p in ipairs({ pending or false, phrase or false }) do
    if p and p.slot == slot then
      p.level = lvl
      p.gain = phrase_gain(p)
    end
  end
end

local function osc_in(path, args)
  if path == "/parole/f" then on_frames(args)
  elseif path == "/parole/took" then on_took(args)
  elseif path == "/parole/level" then on_level(args) end
end

-- ------------------------------------------------------------------------
-- the demo voice

local function update_mic()
  engine.mic(demo_on() and 0 or 1)
end

local function speak(i)
  local ev, dur = Speech.compile(i)
  local t0 = util.time() + 0.08
  mode = "speaking"
  listen_from = srv_now() - 0.05
  engine.speaker(1, params:get("demo_level"))
  for _, e in ipairs(ev) do
    sched(t0 + e[1], function()
      engine.say(e[2], e[3], e[4], e[5], e[6], e[7], e[8], e[9], e[10], e[11])
    end)
  end
  speak_end = t0 + dur
  sched(t0 + dur + 0.05, function() engine.speaker(0, 0) end)
  sched(t0 + dur + 0.7, function()
    if mode == "speaking" then take_phrase() end
  end)
end

-- ------------------------------------------------------------------------
-- the conductor: plans each step a little ahead

local function stage_ok(e, s)
  return e.stage <= s and (not e.upto or s <= e.upto)
end

local function set_stage(s, T)
  if s == plan_stage then return end
  plan_stage = s
  stage_reps = 0
  sched(T, function() stage = s end)
end

local function begin_bar(step, T)
  if step == 0 and params:get("auto") == 1 and plan_stage < 4 and stage_reps >= need_reps() and not want then
    set_stage(plan_stage + 1, T)
  end
  if want then
    set_stage(want, T)
    want = nil
  end
end

local function conductor()
  while true do
    if playing and phrase and T_loop0 then
      local now = util.time()
      local p = phrase
      local m = p.m
      local T = T_loop0 + cur_step * m.d
      while T < now + LOOK do
        if cur_step % 16 == 0 then begin_bar(cur_step, T) end
        if T > now - 0.03 then
          local base = T_loop0
          for _, e in ipairs(p.by[cur_step] or {}) do
            if stage_ok(e, plan_stage) then
              sched(base + e.tau, function() play_event(e, p) end)
            end
          end
        end
        cur_step = cur_step + 1
        if cur_step >= m.steps then
          cur_step = 0
          T_loop0 = T_loop0 + m.L
        end
        T = T_loop0 + cur_step * m.d
      end
    end
    clock.sleep(0.01)
  end
end

local function stop(hush)
  playing = false
  queue = {}
  if hush then engine.hush() end
  engine.speaker(0, 0)
end

-- back to listening: what is heard from now on may be the next phrase
local function listen_again()
  stop(true)
  pending = nil
  mode = "listen"
  listen_from = srv_now() + (demo_on() and 0 or 0.4)
  cand = nil
end

local function go_stage(d)
  if not playing then return end
  local base = want or plan_stage
  local s = base + d
  if s < 1 then
    listen_again()
    say("listening", 1)
    return
  end
  if s > 4 then say("all in", 1); return end
  want = s
end

-- ------------------------------------------------------------------------
-- phrases kept: only on request, under data/parole/

local function ser(v, ind)
  ind = ind or ""
  local t = type(v)
  if t == "number" then return string.format("%.6g", v) end
  if t == "boolean" then return tostring(v) end
  if t == "string" then return string.format("%q", v) end
  if t ~= "table" then return "nil" end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local out = { "{" }
  for _, k in ipairs(keys) do
    local ks = (type(k) == "string" and k:match("^[%a_][%w_]*$")) and k or ("[" .. ser(k) .. "]")
    out[#out + 1] = ind .. "  " .. ks .. " = " .. ser(v[k], ind .. "  ") .. ","
  end
  out[#out + 1] = ind .. "}"
  return table.concat(out, "\n")
end

local function save_phrase(n)
  if not phrase then say("nothing to keep yet", 1.5); return end
  util.make_dir(DATA)
  local a, m = phrase.a, phrase.m
  local keep = {
    version = 1, gain = phrase.gain, raise = phrase.raise or 1,
    a = { t0 = a.t0, dur = a.dur, voiced_end = a.voiced_end, syl = a.syl, median = a.median, outline = a.outline,
      top = a.top, gate = a.gate },
    m = m,
  }
  engine.keep(phrase.slot, DATA .. "phrase" .. n .. ".wav", a.dur)
  local f = io.open(DATA .. "phrase" .. n .. ".lua", "w")
  if f then
    f:write("return " .. ser(keep) .. "\n")
    f:close()
    say("kept as phrase " .. n, 1.5)
  end
end

local function load_phrase(n)
  local path = DATA .. "phrase" .. n .. ".lua"
  local f = io.open(path, "r")
  if not f then say("phrase " .. n .. " is empty", 1.5); return end
  local src = f:read("*a")
  f:close()
  local ok, k = pcall(function() return load(src, "phrase", "t", {})() end)
  if not (ok and type(k) == "table" and k.version == 1 and type(k.a) == "table" and type(k.m) == "table"
    and type(k.a.syl) == "table" and #k.a.syl > 0 and tonumber(k.m.L)) then
    say("phrase " .. n .. ": unreadable", 1.5)
    return
  end
  if not util.file_exists(DATA .. "phrase" .. n .. ".wav") then say("phrase " .. n .. ": no sound", 1.5); return end
  stop(true)
  local p = { t = util.time(), slot = 1 - cur_slot, a = k.a, m = k.m, gain = tonumber(k.gain) or 1,
    raise = tonumber(k.raise) or 1 }
  p.a.outline = p.a.outline or { e = {}, f = {} }
  pending = p
  mode = "taking"
  engine.recall(p.slot, DATA .. "phrase" .. n .. ".wav")
  say("phrase " .. n, 1)
end

-- ------------------------------------------------------------------------
-- the screen

-- the microphone's level now, over the gate a voice passes (dB): the gate
-- stands on the room's floor, so a quiet microphone shows a voice as a
-- loud one does
local function mic_over()
  if not heard_gate then return -120 end
  return 20 * math.log(mic_level + 1e-9, 10) - heard_gate
end

local function listen_view(now)
  -- (the dot by the title: from 6 dB under the gate to 30 dB over it)
  local d = { cols = trace, cand = cand, level = util.clamp((mic_over() + 6) / 36, 0, 1), demo = demo_on(),
    taking = mode == "taking", speaking = mode == "speaking", back = phrase ~= nil and mode == "listen" }
  if demo_on() then
    local i = params:get("demo")
    d.title = "demo voice " .. i .. "/" .. #Speech.PHRASES
    d.quote = '"' .. Speech.PHRASES[i].text .. '"'
    if mode == "speaking" then d.hint = "listening..."
    elseif mode == "taking" then d.hint = "finding its melody..."
    else d.hint = "K3: hear it, then it sings" end
  else
    d.title = "listening"
    if mode == "taking" then d.hint = (pending and pending.wait) and "waiting for the end..." or "finding its melody..."
    elseif cand then d.hint = "K3: take it"
    elseif quiet_since and now - quiet_since > 12 then d.hint = "silence? E2: a demo voice"
    else d.hint = "say a phrase, then K3" end
  end
  return d
end

local HINT = { nil, "K3: + chords", "K3: + rhythm", nil }

local function play_view(now)
  local v = phrase.vis
  v.stage = stage
  v.want = want or ((plan_stage ~= stage) and plan_stage or nil)
  v.reps, v.rep_t = reps, rep_t
  v.inst = H.INST[params:get("inst")].name
  local m = phrase.m
  v.tau = T_loop0 and ((now - T_loop0) % m.L) or nil
  v.chord_j = chord_j
  if intro_t0 and now - intro_t0 < 0.6 then v.intro = (now - intro_t0) / 0.6 else v.intro = nil end
  if params:get("auto") == 1 and stage < 4 then
    v.progress = stage_reps / need_reps()
  else
    v.progress = nil
  end
  if stage == 1 then v.hint = "K3: + " .. v.inst else v.hint = HINT[stage] end
  return v
end

local function details()
  local m, A = phrase.m, phrase.A
  local cents = math.floor(A.tune * 100 + 0.5)
  return { lines = {
    string.format("%d bpm, %d bar%s", math.floor(m.bpm + 0.5), m.bars, (m.bars > 1) and "s" or ""),
    H.NOTES[A.root + 1] .. " " .. A.mode .. ((cents ~= 0) and string.format(", tuned %+dc", cents) or ""),
    H.INST[params:get("inst")].name .. string.format(", octave %+d", params:get("octave")),
    "chords: " .. H.CHORDS[params:get("chords")] .. ((params:get("colour") == 1) and ", 7ths" or ""),
    "drums: " .. H.DRUMS[params:get("drums")],
  } }
end

function redraw()
  if splashing() then
    Splash.draw(util.time() - splash_t0)
    return
  end
  local now = util.time()
  if msg and now > msg_until then msg = nil end
  local d = { msg = msg }
  if mode == "play" and phrase then d.play = play_view(now) else d.listen = listen_view(now) end
  if k1 and not k1_used and k1_t and now - k1_t > 0.35 and mode == "play" and phrase then d.details = details() end
  View.draw(d, now)
end

-- ------------------------------------------------------------------------
-- the grid

local function step_note(step)
  local A = phrase and phrase.A
  local root = A and A.root or 0
  local parent = A and A.parent or { 0, 2, 4, 5, 7, 9, 11 }
  local o = math.floor(step / 7)
  return root + 12 * o + parent[step % 7 + 1]
end

local function grid_rows_center()
  if phrase and phrase.vis then return phrase.vis.step_c end
  return 35   -- C5's neighbourhood in C
end

-- by the number of keys: the melody's rows and its middle one, where the
-- layers, a phrase, the instruments, the chords' sounds and stop are. On 64
-- keys, half a bar at a time.
local LAYOUT = {
  [64] = { high = 6, mid = 3, stage = { 1, 8 }, take = { 6, 8 }, stop = { 8, 8 },
    inst = { 1, 7 }, chords = { 6, 7 } },
  [128] = { high = 7, mid = 4, stage = { 1, 8 }, take = { 6, 8 }, inst = { 9, 8 },
    chords = { 13, 8 }, stop = { 16, 8 } },
  [256] = { high = 15, mid = 8, stage = { 1, 16 }, take = { 6, 16 }, inst = { 9, 16 },
    chords = { 13, 16 }, stop = { 16, 16 } },
}

local function grid_layout()
  local cols, rows = grid_size()
  return LAYOUT[cols < 16 and 64 or (rows > 8 and 256 or 128)]
end

local function grid_redraw()
  if not g then return end
  g:all(0)
  local now = util.time()
  local cols, rows = grid_size()
  local L = grid_layout()
  local function led(k, dx, l) g:led(L[k][1] + dx, L[k][2], l) end
  if splashing() then
    local t = now - splash_t0
    -- the wave passing, then notes falling into place; drawn on sixteen by
    -- eight, whatever the grid's size
    local h8 = rows // 8
    local hx = (t - 0.05) / 1.0 * 16
    for x = 1, cols do
      local gx = (x - 0.5) * 16 / cols + 0.5
      if t < 1.5 and gx <= hx then
        local h = math.floor((3 + 3 * math.abs(math.sin(gx * 1.3))) * h8 + 0.5)
        for y = rows - h + 1, rows do g:led(x, y, math.max(1, math.floor(8 * util.clamp(1 - (t - 1.05) / 0.45, 0, 1) + 0.5))) end
      end
    end
    if t > 1.3 then
      for i = 1, 6 do
        local x = 1 + math.floor((i - 1) * 2.8 * cols / 16 + 0.5)
        local y = ({ 3, 2, 4, 1, 3, 5 })[i]
        for k = 1, h8 do g:led(x, (y - 1) * h8 + k, (t > 1.85 + (i - 1) * 0.15) and 15 or 6) end
      end
    end
    g:refresh()
    return
  end
  if mode == "play" and phrase then
    local m = phrase.m
    local tau = T_loop0 and ((now - T_loop0) % m.L) or 0
    local cs = math.floor(tau / m.d)
    local part = cs // cols
    local c = grid_rows_center()
    g:led(cs % cols + 1, rows, 2)
    for i, nt in ipairs(phrase.A.notes) do
      local p = m.pos[i]
      if p // cols == part then
        local y = util.clamp(L.mid - (nt.step - c), 1, L.high)
        local s = phrase.vis.syl[i]
        local age = (stage >= 2) and (s.nlit and now - s.nlit or 9) or (s.lit and now - s.lit or 9)
        g:led(p % cols + 1, y, (age < 0.2) and 15 or ((stage >= 2) and 8 or 4))
      end
    end
    for s = 1, 4 do led("stage", s - 1, (s == stage) and 15 or ((s < stage) and 6 or 2)) end
    led("take", 0, 4)
    for i = 1, 4 do led("inst", i - 1, (i == params:get("inst")) and 12 or 3) end
    for i = 1, 3 do led("chords", i - 1, (i == params:get("chords")) and 12 or 3) end
    led("stop", 0, 10)
  else
    -- the voice as heard, scrolling
    local w = 112 // cols
    for x = 1, cols do
      local e = 0
      for c = (x - 1) * w + 1, math.min(120, x * w + 8) do e = math.max(e, trace[c] and trace[c].e or 0) end
      local inside = cand and (x * 120 / cols >= cand[1] and (x - 1) * 120 / cols <= cand[2])
      local h = math.floor(e * L.high + 0.5)
      for y = L.high + 1 - h, L.high do if y >= 1 then g:led(x, y, inside and 12 or 5) end end
    end
    led("take", 0, (mode == "listen") and 10 or 4)
  end
  g:refresh()
end

local function grid_key(x, y, z)
  if z == 1 and skip_splash() then return end
  if z ~= 1 then return end
  local L = grid_layout()
  if y <= L.high then
    -- play along: the scale's notes, the melody's middle on its row
    local step = grid_rows_center() + (L.mid - y) + 7 * ((x > grid_size() // 2) and 1 or 0)
    local n = step_note(step)
    play_note(n, 0.75, 0.5)
    return
  end
  -- the nth key of a group of n
  local function nth(k, n)
    local i = x - L[k][1] + 1
    if y == L[k][2] and i >= 1 and i <= (n or 1) then return i end
  end
  if nth("stage", 4) then
    if mode == "play" then want = nth("stage", 4) end
  elseif nth("take") then
    if mode == "play" then listen_again()
    elseif mode == "listen" then
      if demo_on() then speak(params:get("demo")) else take_phrase() end
    end
  elseif nth("inst", 4) then
    local i = nth("inst", 4)
    params:set("inst", i)
    say(H.INST[i].name, 0.8)
  elseif nth("chords", 3) then
    local i = nth("chords", 3)
    params:set("chords", i)
    say("chords: " .. H.CHORDS[i], 0.8)
  elseif nth("stop") then
    if mode == "play" then listen_again() elseif phrase and mode == "listen" then start_phrase(phrase) end
  end
end

-- ------------------------------------------------------------------------
-- keys and encoders

function key(n, z)
  if z == 1 and n > 1 and skip_splash() then return end
  if n == 1 then
    k1 = (z == 1)
    if k1 then k1_t, k1_used = util.time(), false end
    return
  end
  if z ~= 1 then return end
  if k1 then k1_used = true end
  if n == 2 then
    if k1 then
      listen_again()
      say("stopped", 1)
    elseif mode == "play" then
      go_stage(-1)
    elseif mode == "listen" and phrase then
      start_phrase(phrase)
    end
    return
  end
  -- K3
  if mode == "play" then
    if k1 then listen_again(); say("say the next one", 1.5) else go_stage(1) end
  elseif mode == "listen" then
    if demo_on() then speak(params:get("demo")) else take_phrase() end
  end
end

local function source_delta(d)
  local i = demo_on() and params:get("demo") or 0
  i = util.clamp(i + d, 0, #Speech.PHRASES)
  if i == 0 then params:set("listen", 1)
  else
    params:set("demo", i)
    params:set("listen", 2)
  end
end

function enc(n, d)
  if skip_splash() then return end
  if k1 then k1_used = true end
  if mode ~= "play" then
    if n == 1 then
      params:delta("micgain", d)
      say(string.format("mic gain x%.2f", params:get("micgain")), 0.8)
    elseif n == 2 then
      if mode == "listen" then source_delta(d) end
    else
      params:delta("inst", d)
      say(H.INST[params:get("inst")].name, 0.8)
    end
    return
  end
  if k1 then
    if n == 1 then
      params:delta("octave", d)
      say(string.format("octave %+d", params:get("octave")), 0.8)
    elseif n == 2 then
      params:delta("chords", d)
      say("chords: " .. H.CHORDS[params:get("chords")], 0.8)
    else
      params:delta("drums", d)
      say("drums: " .. H.DRUMS[params:get("drums")], 0.8)
    end
  else
    if n == 1 then
      params:delta("balance", d)
      local b = params:get("balance")
      say((b == 0) and "voice = band" or ((b < 0) and string.format("voice +%d dB", -b) or string.format("band +%d dB", b)), 0.8)
    elseif n == 2 then
      params:delta("inst", d)
      say(H.INST[params:get("inst")].name, 0.8)
    else
      params:delta("scale", d)
      local A = phrase and phrase.A
      local s = H.SCALES[params:get("scale")].name
      if A then s = s .. ": " .. H.NOTES[A.root + 1] .. " " .. A.mode end
      say(s, 1)
    end
  end
end

-- ------------------------------------------------------------------------
-- parameters

local function add_params()
  local inst_names, scale_names, demo_names = {}, {}, {}
  for i, x in ipairs(H.INST) do inst_names[i] = x.name end
  for i, x in ipairs(H.SCALES) do scale_names[i] = x.name end
  for i, x in ipairs(Speech.PHRASES) do demo_names[i] = x.text end
  local keys = { "from the voice" }
  for i, k in ipairs(H.NOTES) do keys[i + 1] = k end
  local function re() if not loading then rearrange() end end

  params:add_separator("parole", "parole")
  params:add_option("listen", "listen to", { "the microphone", "the demo voice" }, 1)
  params:set_action("listen", function() update_mic() end)
  params:add_option("demo", "demo phrase", demo_names, 1)
  params:add_control("micgain", "mic gain", controlspec.new(0.25, 8, "exp", 0, 1, "x"))
  params:set_action("micgain", function(v) engine.micgain(v) end)
  params:add_option("auto", "stages", { "move on by themselves", "by hand" }, 1)
  params:add_number("reps", "repetitions a stage", 2, 16, 4)

  params:add_separator("parole_music", "the music")
  params:add_option("inst", "instrument", inst_names, 1)
  params:set_action("inst", re)
  params:add_number("octave", "melody octave", -2, 2, 0)
  params:set_action("octave", re)
  params:add_option("timing", "melody timing", { "as said", "on the grid" }, 1)
  params:set_action("timing", re)
  params:add_control("range", "melody range", controlspec.new(50, 250, "lin", 5, 100, "%"))
  params:set_action("range", re)
  params:add_option("scale", "scale", scale_names, 1)
  params:set_action("scale", re)
  params:add_option("key", "key", keys, 1)
  params:set_action("key", re)
  params:add_option("tuning", "tuning", { "follow the voice", "A 440" }, 1)
  params:set_action("tuning", re)
  params:add_option("chords", "chords", H.CHORDS, 1)
  params:add_option("colour", "chord colour", { "sevenths", "triads" }, 1)
  params:set_action("colour", re)
  params:add_option("bass", "bass", { "on", "off" }, 1)
  params:add_option("drums", "drums", H.DRUMS, 1)
  params:set_action("drums", re)

  params:add_separator("parole_mix", "mix")
  params:add_control("balance", "voice <> band", controlspec.new(-12, 12, "lin", 1, 0, "dB"))
  params:set_action("balance", function() send_mix() end)
  params:add_control("voice_db", "voice", controlspec.new(-30, 6, "lin", 0.5, 0, "dB"))
  params:set_action("voice_db", function() send_mix() end)
  for _, x in ipairs({ { "melody_db", "melody", -3 }, { "chords_db", "chords", -2 }, { "bass_db", "bass", 0 }, { "drums_db", "drums", -2 } }) do
    params:add_control(x[1], x[2], controlspec.new(-30, 6, "lin", 0.5, x[3], "dB"))
    params:set_action(x[1], function() send_amps() end)
  end
  params:add_control("duck", "the band under the voice", controlspec.new(0, 100, "lin", 1, 35, "%"))
  params:set_action("duck", function(v) engine.fx("duck", v / 100) end)
  params:add_control("space", "reverb", controlspec.new(0, 1, "lin", 0.01, 0.3))
  params:set_action("space", function(v) engine.space(v) end)
  params:add_control("voice_verb", "reverb on the voice", controlspec.new(0, 1, "lin", 0.01, 0.1))
  params:set_action("voice_verb", function(v) engine.send(0, v) end)
  params:add_control("room", "reverb size", controlspec.new(0, 100, "lin", 1, 60, "%"))
  params:set_action("room", function(v) engine.fx("room", v / 100) end)
  params:add_control("comp", "compression", controlspec.new(0, 100, "lin", 1, 30, "%"))
  params:set_action("comp", function(v) engine.fx("comp", v / 100) end)
  params:add_control("bass_eq", "bass (eq)", controlspec.new(-12, 12, "lin", 0.5, 0, "dB"))
  params:set_action("bass_eq", function(v) engine.fx("bass", v) end)
  params:add_control("treble", "treble", controlspec.new(-12, 12, "lin", 0.5, 0, "dB"))
  params:set_action("treble", function(v) engine.fx("treble", v) end)
  params:add_control("demo_level", "demo voice in the room", controlspec.new(0, 1.5, "lin", 0.01, 0.6))
  params:add_control("level", "level", controlspec.new(0, 1.5, "lin", 0.01, 1))
  params:set_action("level", function(v) engine.level(v) end)

  params:add_separator("parole_keep", "phrases")
  params:add_number("slot", "phrase", 1, 8, 1)
  params:add_trigger("keep", "keep this phrase")
  params:set_action("keep", function() save_phrase(params:get("slot")) end)
  params:add_trigger("load", "load the phrase")
  params:set_action("load", function() load_phrase(params:get("slot")) end)

  params:add_separator("parole_midi", "midi")
  params:add_option("midi_out", "midi out", { "off", "on (1 melody 2 chords 3 bass 10 drums)" }, 1)
  params:add_number("midi_dev", "out device", 1, 16, 1)
  params:set_action("midi_dev", function(v) m_out = midi.connect(v) end)
end

-- ------------------------------------------------------------------------

function init()
  splash_t0 = util.time()
  add_params()
  loading = true
  if util.file_exists(DATA .. "params.pset") then params:read(DATA .. "params.pset") end
  params:bang()
  loading = false
  send_mix()
  send_amps()
  update_mic()
  g.key = grid_key
  osc.event = osc_in
  clock.run(conductor)
  clock.run(dispatcher)
  clock.run(function()
    local n = 0
    while true do
      clock.sleep(1 / 30)
      n = n + 1
      local ok, err = pcall(function()
        if mode ~= "play" and n % 3 == 0 then update_trace() end
        redraw()
        grid_redraw()
        local now = util.time()
        -- a take that never came back
        if pending and now - pending.t > 4 then
          pending = nil
          if mode == "taking" then mode = "listen" end
          say("the phrase did not come: K3 again", 2)
        end
        -- silence for a while: the hint says where the demo is
        if mode == "listen" and not demo_on() then
          if mic_over() > 0 or cand then quiet_since = nil
          elseif not quiet_since then quiet_since = now end
        else
          quiet_since = nil
        end
      end)
      if not ok then print("parole: " .. tostring(err)) end
    end
  end)
end

function cleanup()
  util.make_dir(DATA)
  params:write(DATA .. "params.pset")
  osc.event = nil
end
